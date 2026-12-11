require 'base64'
require 'json'
require 'net/http'
require 'openssl'
require 'uri'

APP = '6842790304'
BUILD = '45'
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

known_tester_hash = '3fa3c51a665a394a159f281705e168683791e7eff0e6593bb9e2b1fc376c60fd'
build = find_build(BUILD)
abort('Build 45 not found') unless build
attrs = build.fetch('attributes')
puts JSON.generate(build: BUILD, processing: attrs['processingState'], expired: attrs['expired'], min_ios: attrs['minOsVersion'], audience: attrs['buildAudienceType'])
puts JSON.generate(beta: apple("builds/#{build['id']}/buildBetaDetail").fetch('attributes').slice('internalBuildState', 'externalBuildState', 'autoNotifyEnabled'))
groups = apple("apps/#{APP}/betaGroups", query: {'limit'=>'200'})
puts JSON.generate(internal_groups: groups.count { |group| group.dig('attributes', 'isInternalGroup') }, external_groups: groups.count { |group| !group.dig('attributes', 'isInternalGroup') })
group=groups.find { |g| g.dig('attributes','isInternalGroup') && g.dig('attributes','name')=='MOViT 내부 결제 테스트' }
abort('Known internal group is missing') unless group
id=group.fetch('id')
versions=apple("betaGroups/#{id}/builds", query:{'limit'=>'200','fields[builds]'=>'version,expired,processingState'}).map { |b| b.dig('attributes','version') }
testers=apple("betaGroups/#{id}/betaTesters",query:{'limit'=>'200'})
matched=testers.find { |t| Digest::SHA256.hexdigest(t.dig('attributes','email').to_s.strip.downcase) == known_tester_hash }
puts JSON.generate(build_45_assigned: versions.include?(BUILD) || group.dig('attributes','hasAccessToAllBuilds'), listed_builds: versions.last(15), tester_count: testers.length, confirmed_account_in_group: !!matched, invitation_state: matched&.dig('attributes','state'))
