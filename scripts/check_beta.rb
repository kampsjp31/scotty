# Read only. Runs on the existing signing runner, with its temporary API key.
require 'openssl'
require 'net/http'
require 'json'
require 'base64'
def encoded(v)
  Base64.urlsafe_encode64(v, padding: false)
end
def get(path, params)
  now = Time.now.to_i
  header = {alg: 'ES256', kid: ENV.fetch('ASC_API_KEY_ID'), typ: 'JWT'}
  payload = {iss: ENV.fetch('ASC_API_ISSUER_ID'), iat: now, exp: now+300, aud: 'appstoreconnect-v1'}
  input = [header,payload].map { |item| encoded(JSON.generate(item)) }.join('.')
  key = OpenSSL::PKey.read(File.binread(ARGV.fetch(0)))
  signature = OpenSSL::ASN1.decode(key.sign('SHA256',input)).value.map { |v| v.value.to_s(2).rjust(32,"\0") }.join
  uri = URI("https://api.appstoreconnect.apple.com/v1/#{path}")
  uri.query = URI.encode_www_form(params)
  response = Net::HTTP.start(uri.host,443,use_ssl:true,open_timeout:8,read_timeout:12) do |client|
    client.get(uri.request_uri, 'Authorization'=>"Bearer #{input}.#{encoded(signature)}")
  end
  abort "Processing check HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)
  JSON.parse(response.body)
end
begin
  app = get('apps',{'filter[bundleId]'=>ENV.fetch('APPLE_BUNDLE_ID')}).fetch('data').first.fetch('id')
  number = ENV.fetch('APPLE_BUILD_NUMBER')
  15.times do |i|
    sleep 20 unless i.zero?
    result = get('builds',{'filter[app]'=>app,'filter[version]'=>number,'include'=>'buildBetaDetail,preReleaseVersion','limit'=>5})
    build = result.fetch('data').first
    next unless build
    items = result.fetch('included',[])
    version = items.find { |d| d['type']=='preReleaseVersions' }
    next unless version && version.dig('attributes','version')=='0.6.4'
    beta = items.find { |d| d['type']=='buildBetaDetails' }
    state = build.dig('attributes','processingState')
    puts "Apple 0.6.4 (#{number}) processing=#{state} external=#{beta&.dig('attributes','externalBuildState')} internal=#{beta&.dig('attributes','internalBuildState')}"
    exit 0 if state=='VALID'
    abort 'Apple rejected this build' if %w[FAILED INVALID].include?(state)
  end
  puts 'Apple processing still unconfirmed'
rescue StandardError => e
  warn "Apple processing check unavailable (#{e.class})"
end
