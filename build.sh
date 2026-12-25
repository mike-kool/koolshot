#!/bin/bash
# Builds dist/koolShot.app. "./build.sh test" also runs the self-test.
set -euo pipefail
cd "$(dirname "$0")"
# One app for both Apple silicon and Intel Macs.
swift build -c release --arch arm64 --arch x86_64
BIN=.build/out/Products/Release/koolShot
APP=dist/koolShot.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/"
[ -f .build/AppIcon.icns ] && [ .build/AppIcon.icns -nt scripts/icon.swift ] || {
  swift scripts/icon.swift .build/AppIcon.iconset
  iconutil -c icns .build/AppIcon.iconset -o .build/AppIcon.icns
}
cp .build/AppIcon.icns "$APP/Contents/Resources/"
cp Resources/* "$APP/Contents/Resources/" # the tour's pictures
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.mikekool.koolshot</string>
<key>CFBundleName</key><string>koolShot</string>
<key>CFBundleExecutable</key><string>koolShot</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.2.5</string>
<key>CFBundleVersion</key><string>8</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSCameraUsageDescription</key><string>Records you with a screen recording, when you turn the camera on.</string>
<key>NSMicrophoneUsageDescription</key><string>Records your voice with a screen recording, when you turn the microphone on, and hears you when you dictate.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>Turns what you say into text when you click Dictate. It happens on this Mac; nothing you say is sent anywhere.</string>
<key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
<key>ITSAppUsesNonExemptEncryption</key><false/>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeRole</key><string>Editor</string><key>LSHandlerRank</key><string>Alternate</string>
<key>LSItemContentTypes</key><array><string>public.png</string><string>public.jpeg</string></array>
</dict><dict>
<key>CFBundleTypeName</key><string>koolShot Project</string>
<key>CFBundleTypeRole</key><string>Editor</string><key>LSHandlerRank</key><string>Owner</string><key>LSTypeIsPackage</key><true/>
<key>LSItemContentTypes</key><array><string>com.mikekool.koolshot.project</string></array>
</dict></array>
<key>UTExportedTypeDeclarations</key><array><dict>
<key>UTTypeIdentifier</key><string>com.mikekool.koolshot.project</string>
<key>UTTypeDescription</key><string>koolShot Project</string>
<key>UTTypeIconFile</key><string>AppIcon</string>
<key>UTTypeConformsTo</key><array><string>com.apple.package</string><string>public.composite-content</string></array>
<key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>koolshot</string></array></dict>
</dict></array>
</dict></plist>
P
# A real certificate keeps the screen permission across rebuilds; ad-hoc signing loses it each time.
ID=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
codesign --force --options runtime --entitlements koolShot.entitlements --sign "${ID:--}" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP"
if [ "${1:-}" = test ]; then $BIN --selftest .build/selftest; scripts/sandboxtest.sh; fi # the sandboxed app can't write to .build
