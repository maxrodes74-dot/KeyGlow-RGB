#!/bin/zsh
# Builds build/RzerRGB.app: the menu bar app, for Apple silicon and Intel Macs on macOS 13 or later.
#
#   ./build.sh          build the app
#   ./build.sh --zip    also pack build/RzerRGB-<version>.zip, for a GitHub release
#
# Needs only Apple's command line tools (xcode-select --install); there is no Xcode project.
# The app is signed ad-hoc. To sign with a Developer ID instead:
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./build.sh --zip
# (then notarize the zip with `xcrun notarytool submit`, so it opens on other Macs without a warning).
set -euo pipefail
cd "${0:A:h}"

VERSION=${VERSION:-1.2.0}
BUNDLE_ID=local.rzerrgb
APP=build/RzerRGB.app

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj

# One slice per processor, built side by side, then joined.
pids=()
for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos13.0" Sources/*.swift -o "build/obj/RzerRGB-$arch" &
  pids+=($!)
done
for pid in $pids; do wait $pid; done
lipo -create build/obj/RzerRGB-arm64 build/obj/RzerRGB-x86_64 -output "$APP/Contents/MacOS/RzerRGB"

cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp rgb "$APP/Contents/Resources/rgb"   # the command-line tool travels with the app

# macOS only lets an app bundle with a Bluetooth usage description talk to Bluetooth devices.
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
<key>CFBundleName</key><string>RzerRGB</string>
<key>CFBundleDisplayName</key><string>KeyGlow RGB</string>
<key>CFBundleExecutable</key><string>RzerRGB</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSBluetoothAlwaysUsageDescription</key><string>KeyGlow RGB reads your keyboard's battery level over Bluetooth, and controls Razer keyboards that way.</string>
</dict></plist>
PLIST

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
else
  # Ad-hoc, with a requirement tied to the bundle id rather than to this exact binary. Otherwise every
  # rebuild looks like a new app to macOS, and it asks for Bluetooth and Input Monitoring again.
  codesign --force --sign - -r="designated => identifier \"$BUNDLE_ID\"" "$APP"
fi
echo "built $APP ($VERSION, $(lipo -archs "$APP/Contents/MacOS/RzerRGB"))"

if [[ "${1:-}" == "--zip" ]]; then
  zip="build/RzerRGB-$VERSION.zip"
  rm -f "$zip"
  ditto -c -k --sequesterRsrc --keepParent "$APP" "$zip"
  echo "packed $zip"
fi
