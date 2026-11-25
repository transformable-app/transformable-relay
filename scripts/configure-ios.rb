# Run with Ruby and the xcodeproj gem (also included with CocoaPods).
require 'xcodeproj'
require 'pathname'
root = File.expand_path('..', __dir__)
development_team = ENV.fetch('DEVELOPMENT_TEAM', 'XDK83ES9TQ')
project = Xcodeproj::Project.open("#{root}/ios/Relay.xcodeproj")
app = project.targets.find { |t| t.name == 'Relay' }
extension = project.targets.find { |t| t.name == 'RelayBroadcast' } || project.new_target(:app_extension, 'RelayBroadcast', :ios, '17.0')
shared = Dir["#{root}/ios/Shared/*.swift"]
{
  app => Dir["#{root}/ios/Relay/*.{swift,m}"] + shared,
  extension => Dir["#{root}/ios/RelayBroadcast/*.swift"] + shared
}.each do |target, paths|
  attributes = project.root_object.attributes['TargetAttributes'] ||= {}
  target_attributes = attributes[target.uuid] ||= {}
  target_attributes['DevelopmentTeam'] = development_team
  target_attributes['ProvisioningStyle'] = 'Automatic'
  capabilities = target_attributes['SystemCapabilities'] ||= {}
  capabilities['com.apple.ApplicationGroups.iOS'] = {'enabled' => 1}
  paths.each do |path|
    relative = Pathname.new(path).relative_path_from(Pathname.new("#{root}/ios")).to_s
    ref = project.files.find { |f| f.real_path.to_s == path } || project.main_group.new_file(relative)
    target.source_build_phase.add_file_reference(ref, true)
  end
  target.build_configurations.each do |config|
    config.build_settings.merge!({
      'IPHONEOS_DEPLOYMENT_TARGET' => '17.0', 'SWIFT_VERSION' => '5.0',
      'RELAY_APP_GROUP' => 'group.com.transformable.relay',
      'CODE_SIGN_STYLE' => 'Automatic', 'DEVELOPMENT_TEAM' => development_team,
      'CODE_SIGN_ENTITLEMENTS' => "#{target == app ? 'Relay' : 'RelayBroadcast'}/Relay.entitlements",
      'INFOPLIST_FILE' => "#{target == app ? 'Relay' : 'RelayBroadcast'}/Info.plist",
      'PRODUCT_BUNDLE_IDENTIFIER' => target == app ? 'com.transformable.relay' : 'com.transformable.relay.Broadcast',
      'MARKETING_VERSION' => '0.1.0', 'CURRENT_PROJECT_VERSION' => '1', 'PRODUCT_NAME' => '$(TARGET_NAME)',
      'ENABLE_USER_SCRIPT_SANDBOXING' => 'NO', 'CLANG_ENABLE_MODULES' => 'YES'
    })
    if target == extension
      config.build_settings.merge!({'APPLICATION_EXTENSION_API_ONLY' => 'YES', 'SKIP_INSTALL' => 'YES',
        'TARGETED_DEVICE_FAMILY' => '1,2', 'LD_RUNPATH_SEARCH_PATHS' => ['$(inherited)', '@executable_path/Frameworks', '@executable_path/../../Frameworks']})
    end
  end
end
unless app.dependencies.any? { |dependency| dependency.target == extension }
  app.add_dependency(extension)
end
embed = app.copy_files_build_phases.find { |phase| phase.name == 'Embed App Extensions' } || app.new_copy_files_build_phase('Embed App Extensions')
embed.dst_subfolder_spec = '13'
embed.add_file_reference(extension.product_reference, true).settings = {'ATTRIBUTES' => ['RemoveHeadersOnCopy']}
# Keep embedding before RN's script, so an extension target does not inherit React Native pods.
project.save
