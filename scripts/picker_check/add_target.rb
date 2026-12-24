# Adds the photo library test to the generated project (after patch_ios.rb). Used only by launch-check.yml.
require 'xcodeproj'
require 'fileutils'
FileUtils.mkdir_p('ios/App/PickerCheck')
FileUtils.cp('scripts/picker_check/PickerCheck.swift', 'ios/App/PickerCheck')
FileUtils.cp('scripts/picker_check/PickerCheckHook.swift', 'ios/App/App')
controller = 'ios/App/App/MainViewController.swift'
code = File.read(controller)
abort 'hook place not found' unless code.sub!("        showSplash()\n", "        showSplash()\n        PickerCheckHook.start(webView)\n")
File.write(controller, code)
project = Xcodeproj::Project.open('ios/App/App.xcodeproj')
app = project.targets.find { |t| t.name == 'App' }
app.add_file_references([project.main_group['App'].new_file('PickerCheckHook.swift')])
test = project.new_target(:ui_test_bundle, 'PickerCheck', :ios, '17.2', nil, :swift)
test.add_file_references([project.main_group.new_group('PickerCheck', 'PickerCheck').new_file('PickerCheck.swift')])
test.add_dependency(app)
test.build_configurations.each do |c|
  c.build_settings.merge!('TEST_TARGET_NAME' => 'App', 'PRODUCT_BUNDLE_IDENTIFIER' => 'com.violakrd.workspace.pickercheck', 'GENERATE_INFOPLIST_FILE' => 'YES', 'SWIFT_VERSION' => '5.0', 'PRODUCT_NAME' => '$(TARGET_NAME)')
end
project.save
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(app)
scheme.add_test_target(test)
scheme.set_launch_target(app)
scheme.save_as('ios/App/App.xcodeproj', 'PickerCheck')
