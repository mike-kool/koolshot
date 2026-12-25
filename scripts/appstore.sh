#!/bin/bash
# Makes the package that goes to the Mac App Store.
#   scripts/appstore.sh --try              packaging only, to check the steps; can't be uploaded
#   scripts/appstore.sh <profile file> <Apple ID number>
#                                          the real thing: the Mac App Store provisioning profile from developer.apple.com, and the
#                                          app's number from App Store Connect (App Information, "Apple ID"), which makes the Share link
# It builds the store edition (see Store.swift): no update check, no donate link, no key presses, no checks inside.
# Upload the result with Transporter (free on the Mac App Store).
set -euo pipefail
cd "$(dirname "$0")/.."
TRY=; [ "${1:-}" = --try ] && TRY=1
PROFILE=${1:-}
APPID=$(security find-identity -v -p codesigning | awk '/Apple Distribution/ {print $2; exit}')
[ -n "$APPID" ] || { echo "No Apple Distribution certificate on this Mac. Create one in Xcode: Settings > Accounts > Manage Certificates."; exit 1; }
TEAM=$(security find-certificate -c "Apple Distribution" -p | openssl x509 -noout -subject -nameopt multiline | awk -F'= ' '/organizationalUnitName/ {print $2; exit}')
PKGID=$(security find-identity -v | awk '/3rd Party Mac Developer Installer|Mac Installer Distribution/ {print $2; exit}')
if [ -z "$TRY" ]; then
  [ -f "$PROFILE" ] || { echo "Give the Mac App Store provisioning profile:  scripts/appstore.sh ~/Downloads/koolShot.provisionprofile"; exit 1; }
  case "${2:-}" in ""|*[!0-9]*) echo "Give the app's Apple ID number from App Store Connect too:  scripts/appstore.sh <profile> 1234567890"; exit 1;; esac
  export APPLE_ID=$2
  [ -n "$PKGID" ] || { echo "No Mac Installer Distribution certificate on this Mac. Create one in Xcode: Settings > Accounts > Manage Certificates."; exit 1; }
fi
STORE=1 ./build.sh
BUNDLE=$(plutil -extract CFBundleIdentifier raw dist/store/koolShot.app/Contents/Info.plist)
VERSION=$(plutil -extract CFBundleShortVersionString raw dist/store/koolShot.app/Contents/Info.plist)
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
cp -R dist/store/koolShot.app "$WORK/"
APP="$WORK/koolShot.app"
# The store's copy says which app and team it is; the everyday build doesn't need to.
cp koolShot.entitlements "$WORK/store.entitlements"
plutil -insert com\\.apple\\.application-identifier -string "$TEAM.$BUNDLE" "$WORK/store.entitlements"
plutil -insert com\\.apple\\.developer\\.team-identifier -string "$TEAM" "$WORK/store.entitlements"
[ -n "$TRY" ] || cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"
xattr -cr "$APP"
codesign --force --options runtime --entitlements "$WORK/store.entitlements" --sign "$APPID" "$APP"
codesign --verify --strict "$APP"
# Nothing Apple doesn't allow may slip in: these must not be in the store's copy.
B="$APP/Contents/MacOS/koolShot"
strings -a "$B" > "$WORK/words"; nm -u "$B" > "$WORK/calls"
for w in --selftest --flowtest --crashtest; do if grep -qF -- "$w" "$WORK/words"; then echo "The store edition still has: $w"; exit 1; fi; done
if grep -qE 'ListenEventAccess|CGEventTapCreate' "$WORK/calls"; then echo "The store edition still watches keys"; exit 1; fi
[ "$(lipo -archs "$B" | wc -w | tr -d ' ')" = 2 ] || { echo "Not built for both kinds of Mac"; exit 1; }
# App Store Connect turns away a kind of document without a name (90243).
for i in $(seq 0 $(($(plutil -extract CFBundleDocumentTypes raw "$APP/Contents/Info.plist") - 1))); do
  plutil -extract "CFBundleDocumentTypes.$i.CFBundleTypeName" raw "$APP/Contents/Info.plist" >/dev/null || { echo "Document type $i has no name"; exit 1; }
done
[ -f "$APP/Contents/Resources/PrivacyInfo.xcprivacy" ] || { echo "The privacy manifest is missing"; exit 1; }
mkdir -p dist/release
PKG="dist/release/koolShot-$VERSION.pkg"
if [ -n "$TRY" ]; then
  productbuild --component "$APP" /Applications "$WORK/try.pkg" >/dev/null
  pkgutil --check-signature "$WORK/try.pkg" >/dev/null 2>&1 || true
  echo "Packaging works for $BUNDLE $VERSION, team $TEAM ($(du -h "$WORK/try.pkg" | cut -f1 | tr -d ' ')). Nothing was kept or sent."
  [ -n "$PKGID" ] || echo "Still needed for the real thing: a Mac Installer Distribution certificate."
  exit 0
fi
productbuild --component "$APP" /Applications --sign "$PKGID" "$PKG"
pkgutil --check-signature "$PKG" | head -3
echo "Ready to upload with Transporter: $PWD/$PKG"
