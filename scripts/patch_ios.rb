# Adds native files to the generated Capacitor Xcode project.
require 'xcodeproj'
require 'fileutils'

app_dir = 'ios/App/App'
FileUtils.cp('native/MainViewController.swift', app_dir)
FileUtils.cp('native/App.entitlements', app_dir)

# Compile bridge.js into the binary so it can never be missing from the bundle.
js = File.read('native/bridge.js')
abort 'bridge.js contains a raw-string terminator' if js.include?('"""#')
File.write("#{app_dir}/BridgeScript.swift", "// Generated from native/bridge.js\nlet violaBridgeJS = #\"\"\"\n#{js}\n\"\"\"#\n")

project = Xcodeproj::Project.open('ios/App/App.xcodeproj')
target = project.targets.find { |t| t.name == 'App' }
group = project.main_group['App']

%w[MainViewController.swift BridgeScript.swift].each do |name|
  ref = group.files.find { |f| f.path == name } || group.new_file(name)
  target.add_file_references([ref]) unless target.source_build_phase.files_references.include?(ref)
end

group.files.find { |f| f.path == 'App.entitlements' } || group.new_file('App.entitlements')
target.build_configurations.each do |c|
  c.build_settings['CODE_SIGN_ENTITLEMENTS'] = 'App/App.entitlements'
end
project.save

sb = "#{app_dir}/Base.lproj/Main.storyboard"
s = File.read(sb)
s.gsub!(/customClass="CAPBridgeViewController"\s+customModule="Capacitor"/,
        'customClass="MainViewController" customModule="App" customModuleProvider="target"')
File.write(sb, s)
abort 'STORYBOARD NOT PATCHED' unless s.include?('customClass="MainViewController"')
srcs = target.source_build_phase.files_references.map(&:path)
abort "sources missing: #{srcs}" unless (%w[MainViewController.swift BridgeScript.swift] - srcs).empty?
puts "patched OK: storyboard + #{srcs.grep(/Main|Bridge/).join(', ')}"
