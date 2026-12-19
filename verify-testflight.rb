require 'base64'
require 'json'
require 'net/http'
require 'openssl'
require 'uri'

APP = '6842790304'
BUILD = ENV.fetch('PROJECT_BUILD_NUMBER')
RELEASE_VERSION = ENV.fetch('MOVIT_IOS_VERSION')
abort('Invalid marketing version') unless RELEASE_VERSION.match?(/\A[0-9]+\.[0-9]+(?:\.[0-9]+)?\z/)
abort('Unexpected build number') unless BUILD.match?(/\A[0-9]+\z/) && BUILD.to_i.positive?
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
    abort("#{method} #{path}: #{response.code} #{details.map { |e| [e['code'], e['detail']] }.inspect}")
  end
  response.body.to_s.empty? ? nil : JSON.parse(response.body)['data']
end

def find_build(number)
  apple('builds', query: {'filter[app]' => APP, 'filter[version]' => number, 'limit' => '2'}).then { |rows| rows.one? ? rows.first : nil }
end

# Read-only cross-check of the token packs for this app. Never log API bodies
# or signing data. An unavailable catalogue must not block internal testing.
def check_token_catalog
  get = lambda do |path|
    uri = URI('https://api.appstoreconnect.apple.com/' + path)
    request = Net::HTTP::Get.new(uri, 'Authorization' => 'Bearer ' + apple_token)
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) { |http| http.request(request) }
    unless res.is_a?(Net::HTTPSuccess)
      puts "Store catalogue HTTP #{res.code}"
      next nil
    end
    JSON.parse(res.body)
  end
  products = get.call("v1/apps/#{APP}/inAppPurchasesV2?limit=200")&.fetch('data')
  return unless products
  [100,300,600,1500,3500,7500].each do |size|
    item = products.find { |row| row.dig('attributes','productId') == "com.motionlab.mobile.tokens.#{size}" }
    unless item
      puts "Token pack #{size}: missing"
      next
    end
    details = item.fetch('attributes')
    availability = get.call("v2/inAppPurchases/#{item.fetch('id')}/inAppPurchaseAvailability")&.dig('data','id')
    territories = availability && get.call("v1/inAppPurchaseAvailabilities/#{availability}/relationships/availableTerritories?limit=200")&.dig('data')
    korea = territories ? territories.any? { |t| t['id'] == 'KOR' } : 'unknown'
    puts "Token pack #{size}: #{details['state']} type=#{details['inAppPurchaseType']} KOR=#{korea}"
  end
rescue StandardError => e
  puts "Store catalogue check unavailable (#{e.class})"
end

$stdout.sync = true
check_token_catalog
build = nil
40.times do
  build = find_build(BUILD)
  state = build&.dig('attributes', 'processingState')
  puts "Apple processing: #{state || 'awaiting receipt'}"
  break if state == 'VALID'
  abort("Build rejected: #{state}") if %w[INVALID FAILED].include?(state)
  sleep 15
end
abort('Processing still pending') unless build&.dig('attributes', 'processingState') == 'VALID'
id = build.fetch('id')
release = apple("builds/#{id}/preReleaseVersion").fetch('attributes')
abort('Unexpected platform or release') unless release['platform'] == 'IOS' && release['version'] == RELEASE_VERSION
abort('Expired build') if build.dig('attributes', 'expired')
detail = -> { apple("builds/#{id}/buildBetaDetail").fetch('attributes')['internalBuildState'] }
state = detail.call
puts "MOViT #{RELEASE_VERSION} (#{BUILD}); internal state: #{state}"
groups = apple("apps/#{APP}/betaGroups", query: {'limit'=>'200'}).select { |g| g.dig('attributes', 'isInternalGroup') }
groups.select! { |g| g.dig('attributes','name') == 'MOViT 내부 결제 테스트' }
abort('Expected MOViT internal group missing') unless groups.one?
assigned = lambda do
  groups.filter_map do |group|
    next group['id'] if group.dig('attributes','hasAccessToAllBuilds') == true
    rows = apple("betaGroups/#{group['id']}/builds", query: {'limit'=>'200', 'fields[builds]'=>'version'})
    group['id'] if rows.any? { |row| row['id'] == id }
  end
end
attached = assigned.call
occupied = groups.map do |g|
  count = apple("betaGroups/#{g['id']}/betaTesters", query: {'limit'=>'200','fields[betaTesters]'=>'firstName'}).length
  puts "Internal group: #{g.dig('attributes','name')}; existing testers: #{count}; assigned: #{attached.include?(g['id'])}"
  [g, count]
end.select { |_, count| count > 0 }
unless occupied.any? { |g, _| attached.include?(g['id']) }
  if occupied.one? || groups.one?
    group = occupied.one? ? occupied.first.first : groups.first
    unless attached.include?(group['id'])
    apple("betaGroups/#{group['id']}/relationships/builds", method: :post, body: {data: [{type: 'builds', id: id}]})
    puts "Assigned to existing internal group: #{group.dig('attributes','name')}"
    end
  end
end
12.times do
  state = detail.call
  attached = assigned.call
  eligible = occupied.filter_map { |g, count| count if attached.include?(g['id']) }
  puts "Internal test state: #{state}; assigned groups: #{attached.length}; assigned populated groups: #{eligible.length}"
  exit 0 if state == 'IN_BETA_TESTING' && !eligible.empty?
  break if occupied.empty? || (eligible.empty? && occupied.length > 1)
  sleep 10
end
abort('Valid Apple build; installation access has not been established for an existing internal tester.')
