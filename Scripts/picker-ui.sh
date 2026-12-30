#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
device=$(cat build/simulator-id)
trap 'xcrun simctl shutdown "$device" || true' EXIT
cp App/Info.plist build/Picker-Info.plist
plutil -replace CFBundleIdentifier -string '$(PRODUCT_BUNDLE_IDENTIFIER)' build/Picker-Info.plist
plutil -replace CFBundleExecutable -string '$(EXECUTABLE_NAME)' build/Picker-Info.plist
plutil -remove CFBundleSupportedPlatforms build/Picker-Info.plist
plutil -remove UIRequiredDeviceCapabilities build/Picker-Info.plist
plutil -remove MinimumOSVersion build/Picker-Info.plist
if ! ruby -rxcodeproj -e 'exit 0'; then
    gem install xcodeproj -v 1.27.0 --no-document
fi
ruby Scripts/picker-ui.rb
diagnose() {
    xcrun simctl spawn "$device" log show --last 5m --style compact \
        --predicate '(process == "PickerHost" OR process == "DocumentManager" OR process == "fileproviderd") AND (messageType == error OR messageType == fault)' | tail -80 || true
}
trap diagnose ERR
xcodebuild -project build/Picker.xcodeproj -scheme Picker -destination "platform=iOS Simulator,id=$device" \
    -derivedDataPath build/DerivedData -parallel-testing-enabled NO \
    -only-testing:PickerUITests/PickerUITests/testTapLocalFile test
