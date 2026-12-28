# Generate an isolated XCUITest host. Compile the same sources as the IPA,
# with a distinct bundle ID so the smoke app can provide a real Files fixture.
require 'xcodeproj'
root = File.expand_path('..',__dir__)
project = Xcodeproj::Project.new(File.join(root,'build/Picker.xcodeproj'))
app = project.new_target(:application, 'PickerHost', :ios, '15.0')
test = project.new_target(:ui_test_bundle, 'PickerUITests', :ios, '15.0')
test.add_dependency(app)
project.root_object.attributes['TargetAttributes'] = {test.uuid => {'TestTargetID'=>app.uuid}}
def source(project,target,file)
  target.source_build_phase.add_file_reference(project.main_group.new_file(file))
end
Dir.glob('{App/*.m,Codec/*.c,Vendor/CauliCore/src/*.c,Vendor/CauliCore/adapters/transfermate.c}',base:root).each do |file|
  source(project, app, "../#{file}")
end
app.resources_build_phase.add_file_reference(project.main_group.new_file('Glyph.js'))
app.resources_build_phase.add_file_reference(project.main_group.new_file('../App/Launch.storyboard'))
source(project,test,'../Tests/PickerUITests.swift')
[app,test].each do |target|
  target.build_configurations.each do |config|
    cfg = config.build_settings
    cfg['PRODUCT_BUNDLE_IDENTIFIER'] = "com.srgtcauliflour.#{target.name}"
    cfg['TARGETED_DEVICE_FAMILY'] = '1'
    cfg['SWIFT_VERSION'] = '5.0'
    cfg['CLANG_ENABLE_OBJC_ARC'] = 'YES'
    cfg['CLANG_ENABLE_MODULES'] = 'YES'
    if target == app
      cfg['INFOPLIST_FILE'] = 'Picker-Info.plist'
      cfg['HEADER_SEARCH_PATHS'] = %w[../Codec ../Vendor/CauliCore/src ../Vendor/CauliCore/adapters]
      cfg['OTHER_LDFLAGS'] = %w[-lz -lcompression -framework UIKit -framework CoreImage -framework AVFoundation -framework CoreVideo -framework CoreMedia -framework QuartzCore -framework UniformTypeIdentifiers -framework JavaScriptCore]
    else
      cfg['GENERATE_INFOPLIST_FILE'] = 'YES'
      cfg['TEST_TARGET_NAME'] = 'PickerHost'
    end
  end
end
project.save
scheme = Xcodeproj::XCScheme.new
scheme.configure_with_targets(app,test)
scheme.save_as(project.path,'Picker',true)
