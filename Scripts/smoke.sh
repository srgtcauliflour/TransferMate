#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/sources.sh
device=$(xcrun simctl list devices available -j | python3 -c '
import sys,json
items=json.load(sys.stdin)["devices"]
print(next(d["udid"] for k in sorted(items,reverse=True) if ".iOS-" in k for d in items[k] if d["name"].startswith("iPhone")))')
xcrun simctl boot "$device" || xcrun simctl list devices | grep "$device.*Booted"
trap 'xcrun simctl shutdown "$device" || true' EXIT
app="$PWD/build/Simulator.app"
mkdir -p "$app"
python3 Scripts/dependencies.py bundle "$app/Glyph.js"
cp App/Info.plist "$app/Info.plist"
# Publish the simulator-only fixture directory to the local Files provider.
# These settings are never copied into the IPA or the UI-test subject.
plutil -replace CFBundleDisplayName -string TMFixtures "$app/Info.plist"
plutil -replace LSSupportsOpeningDocumentsInPlace -bool true "$app/Info.plist"
plutil -insert UIFileSharingEnabled -bool true "$app/Info.plist"
plutil -replace CFBundleSupportedPlatforms.0 -string iPhoneSimulator "$app/Info.plist"
cp -R build/Payload/TransferMate.app/Launch.storyboardc "$app/"
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun --sdk iphonesimulator clang -isysroot "$sdk" -target "$(uname -m)-apple-ios15.0-simulator" \
  -fobjc-arc -fmodules -O1 -Wno-deprecated-declarations -ICodec \
  Tests/Simulator.m "${ios[@]}" "${codec[@]}" -framework AVFoundation -framework UIKit -framework Foundation \
  -framework CoreImage -framework QuartzCore -lcompression -o "$app/TransferMate"
codesign -s - -f "$app"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
bundle=com.srgtcauliflour.TransferMate
data=$(xcrun simctl get_app_container "$device" "$bundle" data)
rm -f "$data/Documents/smoke.txt" "$data/Documents/hello.txt"
xcrun simctl launch "$device" "$bundle"
for i in {1..150}; do
    if test -f "$data/Documents/smoke.txt"; then
        cat "$data/Documents/smoke.txt"
        grep -qx PASS "$data/Documents/smoke.txt"
        test -s "$data/Documents/hello.txt"
        printf '%s' "$device" > build/simulator-id
        # Keep Files and its local fixture provider warm for the UI test.
        if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then trap - EXIT; fi
        exit 0
    fi
    sleep 1
done
echo "No simulator result"
exit 1
