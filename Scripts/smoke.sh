#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/sources.sh
device=$(xcrun simctl list devices available -j | python3 -c '
import sys,json
items=json.load(sys.stdin)["devices"]
print(next(d["udid"] for k in sorted(items,reverse=True) if "iOS-18" in k or "iOS-17" in k for d in items[k] if d["name"].startswith("iPhone")))')
xcrun simctl boot "$device" || xcrun simctl list devices | grep "$device.*Booted"
trap 'xcrun simctl shutdown "$device" || true' EXIT
app="$PWD/build/Simulator.app"
mkdir -p "$app"
python3 Scripts/dependencies.py bundle "$app/Glyph.js"
cp App/Info.plist "$app/Info.plist"
plutil -replace CFBundleSupportedPlatforms.0 -string iPhoneSimulator "$app/Info.plist"
cp -R build/Payload/TransferMate.app/Launch.storyboardc "$app/"
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun --sdk iphonesimulator clang -isysroot "$sdk" -target "$(uname -m)-apple-ios15.0-simulator" \
  -fobjc-arc -fmodules -O1 -Wno-deprecated-declarations -ICodec \
  Tests/Simulator.m "${ios[@]}" "${codec[@]}" -framework AVFoundation -framework UIKit -framework Foundation \
  -framework CoreImage -framework QuartzCore -lz -lcompression -o "$app/TransferMate"
codesign -s - -f "$app"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
bundle=com.srgtcauliflour.TransferMate
data=$(xcrun simctl get_app_container "$device" "$bundle" data)
xcrun simctl launch "$device" "$bundle"
for i in {1..60}; do
    if test -f "$data/Documents/smoke.txt"; then
        cat "$data/Documents/smoke.txt"
        grep -qx PASS "$data/Documents/smoke.txt"
        exit
    fi
    sleep 1
done
echo "No simulator result"
exit 1
