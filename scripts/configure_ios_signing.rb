# Configure only Runner; signing settings must not be forced onto Pods targets.
require 'xcodeproj'

project = Xcodeproj::Project.open('ios/Runner.xcodeproj')
runner = project.targets.find { |target| target.name == 'Runner' }
abort 'Runner target missing' unless runner
team = ENV.fetch('APPLE_TEAM_ID')
bundle = ENV.fetch('APPLE_BUNDLE_ID')
profile = ENV.fetch('SCOTTY_PROFILE_NAME')

runner.build_configurations.each do |config|
  settings = config.build_settings
  settings['PRODUCT_BUNDLE_IDENTIFIER'] = bundle
  settings['DEVELOPMENT_TEAM'] = team
  settings['TARGETED_DEVICE_FAMILY'] = '1,2'
  if config.name == 'Release'
    settings['CODE_SIGN_STYLE'] = 'Manual'
    settings['CODE_SIGN_IDENTITY'] = 'Apple Distribution'
    settings['CODE_SIGN_IDENTITY[sdk=iphoneos*]'] = 'Apple Distribution'
    settings['PROVISIONING_PROFILE_SPECIFIER'] = profile
  end
end
attrs = project.root_object.attributes
attrs['TargetAttributes'] ||= {}
attrs['TargetAttributes'][runner.uuid] ||= {}
attrs['TargetAttributes'][runner.uuid]['DevelopmentTeam'] = team
attrs['TargetAttributes'][runner.uuid]['ProvisioningStyle'] = 'Manual'
project.save
