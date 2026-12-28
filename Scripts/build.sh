#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/sources.sh
root="$PWD/build"
app="$root/Payload/TransferMate.app"
rm -rf "$root/Payload"
mkdir -p "$app"
python3 Scripts/dependencies.py bundle "$app/Glyph.js"
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
xcrun --sdk iphoneos clang -isysroot "$sdk" -target arm64-apple-ios12.0 \
    -fobjc-arc -fmodules -Os -Wall -Wno-deprecated-declarations -ICodec \
    App/Main.m "${ios[@]}" "${codec[@]}" -framework AVFoundation -framework UIKit -framework Foundation \
    -framework CoreImage -framework QuartzCore -lcompression -o "$app/TransferMate"
cp App/Info.plist "$app/Info.plist"
plutil -lint "$app/Info.plist"
xcrun ibtool --compile "$app/Launch.storyboardc" App/Launch.storyboard \
    --target-device iphone --minimum-deployment-target 12.0
xcrun --sdk macosx swift Scripts/Icon.swift "$app"
if codesign -d "$app/TransferMate" 2>/dev/null; then
    codesign --remove-signature "$app/TransferMate"
fi
xcrun lipo "$app/TransferMate" -verify_arch arm64
xcrun vtool -show-build "$app/TransferMate" | tee "$root/version.txt"
grep -Eq 'minos +12\.0($|\.0$)' "$root/version.txt"
cd "$root"
rm -f TransferMate.ipa
/usr/bin/zip -qr TransferMate.ipa Payload
/usr/bin/unzip -t TransferMate.ipa
python3 ../Scripts/verify-ipa.py
shasum -a 256 TransferMate.ipa
