#!/bin/bash
# Makes two koolShot disk images other people can open, one for Apple silicon Macs and one for Intel Macs: builds, signs, has Apple notarize it, and checks the result.
#   scripts/release.sh          the real thing
#   scripts/release.sh --try    packaging only, signed for this Mac; not for sharing
set -euo pipefail
cd "$(dirname "$0")/.."
PROFILE=${KOOLSHOT_NOTARY_PROFILE:-koolshot}
TRY=; [ "${1:-}" = --try ] && TRY=1
if [ -n "$TRY" ]; then
  ID=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
else
  ID=$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2; exit}')
  [ -n "$ID" ] || { echo "No Developer ID Application certificate on this Mac. Create one in Xcode: Settings > Accounts > Manage Certificates."; exit 1; }
  xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 || {
    echo "Apple sign-in for notarizing isn't saved yet, or didn't work. Run:  xcrun notarytool store-credentials $PROFILE"; exit 1; }
fi
./build.sh
VERSION=$(plutil -extract CFBundleShortVersionString raw dist/koolShot.app/Contents/Info.plist)
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT # so no second copy of the app is left around
STAMP=--timestamp; [ -n "$TRY" ] && STAMP=--timestamp=none
mkdir -p dist/release
# aarch64 is for Apple silicon Macs and x86_64 for Intel Macs. There is no combined one: people pick theirs.
for ARCH in aarch64 x86_64; do
  SLICE=$ARCH; [ "$ARCH" = aarch64 ] && SLICE=arm64
  rm -rf "$WORK/koolShot"; mkdir "$WORK/koolShot"
  cp -R dist/koolShot.app "$WORK/koolShot/"
  APP="$WORK/koolShot/koolShot.app"
  [ "$ARCH" = universal ] || lipo -thin "$SLICE" dist/koolShot.app/Contents/MacOS/koolShot -output "$APP/Contents/MacOS/koolShot"
  codesign --force --options runtime --entitlements koolShot.entitlements $STAMP --sign "$ID" "$APP"
  codesign --verify --strict "$APP"
  ln -s /Applications "$WORK/koolShot/Applications"
  DMG="$WORK/koolshot-$VERSION-macos-$ARCH.dmg" # the name pattern the ArtCraft Launcher looks for
  hdiutil create -quiet -volname koolShot -srcfolder "$WORK/koolShot" -format UDZO "$DMG"
  codesign --force $STAMP --sign "$ID" "$DMG"
  if [ -n "$TRY" ]; then
    hdiutil verify -quiet "$DMG"
    echo "Packaging works for $ARCH ($(du -h "$DMG" | cut -f1 | tr -d ' '), $(lipo -archs "$APP/Contents/MacOS/koolShot")). Nothing was kept or sent."
    continue
  fi
  echo "Sending the $ARCH download to Apple. This usually takes a few minutes."
  xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait | tee "$WORK/notary.txt"
  grep -q 'status: Accepted' "$WORK/notary.txt" || { echo "Apple didn't accept it. For the reasons: xcrun notarytool log <id above> --keychain-profile $PROFILE"; exit 1; }
  xcrun stapler staple "$DMG"
  spctl -a -t open --context context:primary-signature -vv "$DMG"
  mv "$DMG" dist/release/
done
[ -n "$TRY" ] && exit 0
cd dist/release
shasum -a 256 koolshot-"$VERSION"-macos-*.dmg > SHA256SUMS.txt
echo "Ready to share, in $PWD:"; ls koolshot-"$VERSION"-macos-*.dmg SHA256SUMS.txt
