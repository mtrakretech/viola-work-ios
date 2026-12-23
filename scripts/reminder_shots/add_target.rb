# Adds the screenshot test to the generated project (after patch_ios.rb).
require 'xcodeproj'
require 'fileutils'
FileUtils.mkdir_p('ios/App/ReminderShots')
FileUtils.cp('scripts/reminder_shots/ReminderShots.swift', 'ios/App/ReminderShots')
project = Xcodeproj::Project.open('ios/App/App.xcodeproj')
app = project.targets.find { |t| t.name == 'App' }
test = project.new_target(:ui_test_bundle, 'ReminderShots', :ios, '17.2', nil, :swift)
test.add_file_references([project.main_group.new_group('ReminderShots', 'ReminderShots').new_file('ReminderShots.swift')])
test.add_dependency(app)
test.build_configurations.each do |c|
  c.build_settings.merge!('TEST_TARGET_NAME' => 'App', 'PRODUCT_BUNDLE_IDENTIFIER' => 'com.violakrd.workspace.shots', 'GENERATE_INFOPLIST_FILE' => 'YES', 'SWIFT_VERSION' => '5.0', 'PRODUCT_NAME' => '$(TARGET_NAME)')
end
project.save
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(app)
scheme.add_test_target(test)
scheme.set_launch_target(app)
scheme.save_as('ios/App/App.xcodeproj', 'ReminderShots')
