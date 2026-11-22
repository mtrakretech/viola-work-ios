# Adds native files to the generated Capacitor Xcode project.
require 'xcodeproj'
require 'fileutils'

app_dir = 'ios/App/App'
FileUtils.cp('native/MainViewController.swift', app_dir)
FileUtils.cp('native/bridge.js', app_dir)
FileUtils.cp('native/App.entitlements', app_dir)

project = Xcodeproj::Project.open('ios/App/App.xcodeproj')
target = project.targets.find { |t| t.name == 'App' }
group = project.main_group['App']

swift = group.files.find { |f| f.path == 'MainViewController.swift' } || group.new_file('MainViewController.swift')
target.add_file_references([swift]) unless target.source_build_phase.files_references.include?(swift)

js = group.files.find { |f| f.path == 'bridge.js' } || group.new_file('bridge.js')
target.add_resources([js]) unless target.resources_build_phase.files_references.include?(js)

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
puts "patched: #{s.include?('MainViewController') ? 'storyboard OK' : 'STORYBOARD NOT PATCHED'}"
