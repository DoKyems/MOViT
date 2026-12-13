require 'base64'
require 'json'
require 'net/http'
require 'openssl'
require 'uri'

APP = '6842790304'
BUILD = '57'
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

$stdout.sync = true
def read_apple(path, params={})
  uri = URI('https://api.appstoreconnect.apple.com/' + path)
  uri.query = URI.encode_www_form(params) unless params.empty?
  req = Net::HTTP::Get.new(uri, 'Authorization' => 'Bearer ' + apple_token)
  res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 12) { |h| h.request(req) }
  unless res.is_a?(Net::HTTPSuccess)
    puts "Check #{path.split('/').last}: HTTP #{res.code}"
    return {}
  end
  JSON.parse(res.body)
end
products = read_apple("v1/apps/#{APP}/inAppPurchasesV2",'limit'=>200).fetch('data')
expected = {100=>1100,300=>2900,600=>4900,1500=>10900,3500=>23900,7500=>49900}
expected.each do |size,krw|
  item = products.find { |row| row.dig('attributes','productId') == "com.motionlab.mobile.tokens.#{size}" }
  next unless item
  begin
    base = "v2/inAppPurchases/#{item.fetch('id')}"
    product = read_apple(base,'include'=>'inAppPurchaseLocalizations,appStoreReviewScreenshot,iapPriceSchedule')
    resources = product['included'] || []
    locales = resources.select { |row| row['type']=='inAppPurchaseLocalizations' }
    if locales.empty?
      locales = read_apple(base+'/inAppPurchaseLocalizations')['data'] || []
    end
    korean = locales.any? { |row|
      a = row['attributes']
      a['locale'].start_with?('ko') && !a['name'].to_s.strip.empty? && !a['description'].to_s.strip.empty?
    }
    screen = resources.find { |r| r['type']=='inAppPurchaseAppStoreReviewScreenshots' }
    screen ||= read_apple(base+'/appStoreReviewScreenshot')['data']
    capture = screen ? (screen.dig('attributes','assetDeliveryState','state') || 'present') : 'absent'
    sched = resources.find { |r| r['type']=='inAppPurchasePriceSchedules' }
    sched ||= read_apple(base+'/iapPriceSchedule')['data']
    price=nil
    if sched
      ['manualPrices','automaticPrices'].each do |kind|
        list = read_apple("v1/inAppPurchasePriceSchedules/#{sched.fetch('id')}/#{kind}",'filter[territory]'=>'KOR','include'=>'inAppPurchasePricePoint')
        now=Time.now.utc.strftime('%Y-%m-%d')
        current = (list['data']||[]).find { |r|
          a = r['attributes']||{}
          (!a['startDate'] || a['startDate']<=now) && (!a['endDate'] || a['endDate']>now)
        }
        next unless current
        point=current.dig('relationships','inAppPurchasePricePoint','data','id')
        price=(list['included']||[]).find { |p| p['id']==point }&.dig('attributes','customerPrice')
        break if price
      end
    end
    puts "Product #{size} KRW=#{price || 'unknown'} matching=#{price && price.to_f==krw} localized=#{korean} locales=#{locales.length} screenshot=#{capture} state=#{item.dig('attributes','state')}"
  rescue StandardError => e
    puts "Product #{size} unavailable: #{e.class}"
  end
end
