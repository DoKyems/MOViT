require 'base64'
require 'json'
require 'net/http'
require 'openssl'
require 'uri'

APP = '6842790304'
BUILD = '27'
BASE = 'https://api.appstoreconnect.apple.com/v1/'

def encoded(value)
  Base64.urlsafe_encode64(value, padding: false)
end

def apple_token
  setting = lambda do |name|
    value = ENV.fetch(name).strip
    value = ENV.fetch(value.delete_prefix('@env:')).strip if value.start_with?('@env:')
    value = File.binread(File.expand_path(value.delete_prefix('@file:'))).strip if value.start_with?('@file:')
    value
  end
  key_id = setting.call('APP_STORE_CONNECT_KEY_IDENTIFIER')
  issuer = setting.call('APP_STORE_CONNECT_ISSUER_ID')
  value = setting.call('APP_STORE_CONNECT_PRIVATE_KEY')
  value = File.binread(value) if value.start_with?('/') && value.bytesize < 512 && File.file?(value)
  candidates = [value, value.gsub('\\n', "\n"), Base64.decode64(value)]
  if key_id.match?(/\A[A-Z0-9]+\z/)
    ['private_keys','~/private_keys','~/.private_keys','~/.appstoreconnect/private_keys'].each do |directory|
      path = File.expand_path("AuthKey_#{key_id}.p8", directory.start_with?('~') ? File.expand_path(directory) : directory)
      candidates << File.binread(path) if File.file?(path)
    end
  end
  key = candidates.lazy.map { |candidate| OpenSSL::PKey.read(candidate) rescue nil }.find { |candidate| candidate.is_a?(OpenSSL::PKey::EC) }
  abort('The CI integration did not supply a usable signing key to this verification step.') unless key
  header = {alg: 'ES256', kid: key_id, typ: 'JWT'}
  claims = {iss: issuer, iat: Time.now.to_i - 5, exp: Time.now.to_i + 600, aud: 'appstoreconnect-v1'}
  payload = [header, claims].map { |part| encoded(JSON.generate(part)) }.join('.')
  asn = OpenSSL::ASN1.decode(key.sign('SHA256', payload))
  signature = asn.value.map { |integer| integer.value.to_i.to_s(16).rjust(64, '0') }.join
  payload + '.' + encoded([signature].pack('H*'))
end

def apple(path, query: {}, body: nil, method: :get)
  uri = URI(BASE + path)
  uri.query = URI.encode_www_form(query) unless query.empty?
  kind = {get: Net::HTTP::Get, post: Net::HTTP::Post, patch: Net::HTTP::Patch}.fetch(method)
  request = kind.new(uri, 'Authorization' => 'Bearer ' + apple_token, 'Content-Type' => 'application/json')
  request.body = JSON.generate(body) if body
  response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 25) { |connection| connection.request(request) }
  if !response.is_a?(Net::HTTPSuccess)
    details = (JSON.parse(response.body)['errors'] rescue []) || []
    abort("#{method} #{path}: #{response.code} #{details.map { |e| [e['code'], e.dig('source','pointer')] }.inspect}")
  end
  response.body.to_s.empty? ? nil : JSON.parse(response.body)['data']
end

def find_build(number)
  apple('builds', query: {'filter[app]' => APP, 'filter[version]' => number, 'limit' => '2'}).then { |rows| rows.one? ? rows.first : nil }
end


require 'digest'
TARGET = '3fa3c51a665a394a159f281705e168683791e7eff0e6593bb9e2b1fc376c60fd'

$stdout.sync = true
def requested?(email)
  Digest::SHA256.hexdigest(email.to_s.downcase.strip) == TARGET
end
build = find_build(BUILD)
abort('A valid build 27 is required') unless build&.dig('attributes','processingState') == 'VALID' && !build.dig('attributes','expired')
groups = apple("apps/#{APP}/betaGroups",query:{'limit'=>'200'}).select do |g|
  g.dig('attributes','isInternalGroup') && g.dig('attributes','name') == 'MOViT 내부 결제 테스트'
end
abort('The named internal group is missing or ambiguous') unless groups.one?
id = groups.first.fetch('id')
builds = apple("betaGroups/#{id}/builds", query: {'limit'=>'200','fields[builds]'=>'version'})
abort('The build is not assigned to the requested internal group') unless builds.any? { |b| b['id']==build['id'] }
member = -> { apple("betaGroups/#{id}/betaTesters",query:{'limit'=>'200'}).find { |t| requested?(t.dig('attributes','email')) } }
if !member.call
  users = apple('users', query: {'limit'=>'200','fields[users]'=>'username,firstName,lastName,roles'})
  matched = users.select { |u| requested?(u.dig('attributes','username')) }
  abort('The requested address does not match an App Store Connect team member.') unless matched.one?
  account = matched.first.fetch('attributes')
  testers = apple('betaTesters',query:{'filter[email]'=>account.fetch('username'),'limit'=>'2'}).select { |t| requested?(t.dig('attributes','email')) }
  abort('Ambiguous Apple beta tester records') if testers.size > 1
  if testers.one?
    apple("betaGroups/#{id}/relationships/betaTesters",method: :post,body:{data:[{type:'betaTesters',id:testers.first.fetch('id')}]})
  else
    attrs = {'email'=>account.fetch('username'), 'firstName'=>account['firstName'], 'lastName'=>account['lastName']}.compact
    apple('betaTesters',method: :post,body:{data:{type:'betaTesters',attributes:attrs,relationships:{betaGroups:{data:[{type:'betaGroups',id:id}]}}}})
  end
  puts 'Apple accepted the internal group invitation.'
else
  puts 'Already a verified member of the requested group.'
end
6.times do
  tester = member.call
  if tester
    puts "Confirmed account matches and has group membership; tester state=#{tester.dig('attributes','state') || 'not supplied'}"
    puts "Build #{BUILD} is assigned; internal state=#{apple("builds/#{build['id']}/buildBetaDetail").dig('attributes','internalBuildState')}"
    exit 0
  end
  sleep 5
end
abort('Apple accepted the request but membership is not independently visible yet.')
