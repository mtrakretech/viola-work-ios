# Adds native files to the generated Capacitor Xcode project.
require 'xcodeproj'
require 'fileutils'

app_dir = 'ios/App/App'
FileUtils.cp('native/MainViewController.swift', app_dir)
FileUtils.cp('native/ViolaMediaPlugin.swift', app_dir)
FileUtils.cp('native/ViolaReminders.swift', app_dir)
FileUtils.cp('native/ViolaStories.swift', app_dir)
FileUtils.cp('native/ReminderActivity/ViolaReminderAttributes.swift', app_dir)
FileUtils.cp('native/App.entitlements', app_dir)
FileUtils.cp('native/m4.wav', app_dir)   # custom notification sound (push "sound": "m4.wav")

# Compile bridge.js into the binary so it can never be missing from the bundle.
js = File.read('native/bridge.js')
abort 'bridge.js contains a raw-string terminator' if js.include?('"""#')
File.write("#{app_dir}/BridgeScript.swift", "// Generated from native/bridge.js\nlet violaBridgeJS = #\"\"\"\n#{js}\n\"\"\"#\n")

sources = %w[MainViewController.swift BridgeScript.swift ViolaMediaPlugin.swift ViolaReminders.swift ViolaStories.swift ViolaReminderAttributes.swift]
project = Xcodeproj::Project.open('ios/App/App.xcodeproj')
target = project.targets.find { |t| t.name == 'App' }
group = project.main_group['App']

snd = group.files.find { |f| f.path == 'm4.wav' } || group.new_file('m4.wav')
target.add_resources([snd]) unless target.resources_build_phase.files_references.include?(snd)

sources.each do |name|
  ref = group.files.find { |f| f.path == name } || group.new_file(name)
  target.add_file_references([ref]) unless target.source_build_phase.files_references.include?(ref)
end

group.files.find { |f| f.path == 'App.entitlements' } || group.new_file('App.entitlements')
target.build_configurations.each do |c|
  c.build_settings['CODE_SIGN_ENTITLEMENTS'] = 'App/App.entitlements'
end

# Reminders in the Dynamic Island and on the Lock Screen: a widget extension inside the app.
if project.targets.none? { |t| t.name == 'ReminderActivity' }
  FileUtils.cp_r('native/ReminderActivity', 'ios/App/ReminderActivity')
  ext = project.new_target(:app_extension, 'ReminderActivity', :ios, '16.2', nil, :swift)
  folder = project.main_group.new_group('ReminderActivity', 'ReminderActivity')
  ext.add_file_references(%w[ReminderActivityWidget.swift ViolaReminderAttributes.swift].map { |name| folder.new_file(name) })
  ext.build_configurations.each do |c|
    app = target.build_configurations.find { |a| a.name == c.name }.build_settings
    c.build_settings.merge!(
      'PRODUCT_BUNDLE_IDENTIFIER' => 'com.violakrd.workspace.reminders', 'PRODUCT_NAME' => '$(TARGET_NAME)',
      'INFOPLIST_FILE' => 'ReminderActivity/Info.plist', 'GENERATE_INFOPLIST_FILE' => 'NO',
      'IPHONEOS_DEPLOYMENT_TARGET' => '16.2', 'TARGETED_DEVICE_FAMILY' => '1,2', 'SWIFT_VERSION' => '5.0',
      'SKIP_INSTALL' => 'YES', 'APPLICATION_EXTENSION_API_ONLY' => 'YES',
      # Apple refuses an extension whose version differs from its app.
      'CURRENT_PROJECT_VERSION' => app['CURRENT_PROJECT_VERSION'], 'MARKETING_VERSION' => app['MARKETING_VERSION'],
      'LD_RUNPATH_SEARCH_PATHS' => ['$(inherited)', '@executable_path/Frameworks', '@executable_path/../../Frameworks'])
  end
  target.add_dependency(ext)
  embed = target.new_copy_files_build_phase('Embed Foundation Extensions')
  embed.symbol_dst_subfolder_spec = :plug_ins
  embed.add_file_reference(ext.product_reference).settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
end
project.save

plist = "#{app_dir}/Info.plist"
info = Xcodeproj::Plist.read_from_path(plist)
info['NSSupportsLiveActivities'] = true
info['CADisableMinimumFrameDurationOnPhone'] = true   # above 60 Hz on 120 Hz screens, see allowFullRefreshRate in MainViewController.swift
info['CFBundleURLTypes'] = [{ 'CFBundleURLName' => 'com.violakrd.workspace', 'CFBundleURLSchemes' => ['viola'] }]   # a tap on a reminder
Xcodeproj::Plist.write_to_path(info, plist)

# iOS also launches the app in the background to hand over a reminder's token: listen from the first moment.
delegate = "#{app_dir}/AppDelegate.swift"
code = File.read(delegate)
unless code.include?('ViolaReminders.watch()')
  code.sub!(/(didFinishLaunchingWithOptions[^{]*\{\n)/, "\\1        ViolaReminders.watch()\n        #if DEBUG\n        ViolaReminders.demo()\n        #endif\n")
  File.write(delegate, code)
end
abort 'APPDELEGATE NOT PATCHED' unless code.include?('ViolaReminders.watch()')

sb = "#{app_dir}/Base.lproj/Main.storyboard"
s = File.read(sb)
s.gsub!(/customClass="CAPBridgeViewController"\s+customModule="Capacitor"/,
        'customClass="MainViewController" customModule="App" customModuleProvider="target"')
File.write(sb, s)
abort 'STORYBOARD NOT PATCHED' unless s.include?('customClass="MainViewController"')
srcs = target.source_build_phase.files_references.map(&:path)
abort "sources missing: #{srcs}" unless (sources - srcs).empty?
abort 'm4.wav not in Copy Bundle Resources' unless target.resources_build_phase.files_references.map(&:path).include?('m4.wav')
puts "patched OK: storyboard + #{srcs.grep(/Main|Bridge|Viola/).join(', ')}"
