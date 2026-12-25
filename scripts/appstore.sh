#!/bin/bash
# Makes the package that goes to the Mac App Store.
#   scripts/appstore.sh --try              packaging only, to check the steps; can't be uploaded
#   scripts/appstore.sh <profile file>     the real thing, with the Mac App Store provisioning profile from developer.apple.com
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
  [ -n "$PKGID" ] || { echo "No Mac Installer Distribution certificate on this Mac. Create one in Xcode: Settings > Accounts > Manage Certificates."; exit 1; }
fi
./build.sh
BUNDLE=$(plutil -extract CFBundleIdentifier raw dist/koolShot.app/Contents/Info.plist)
VERSION=$(plutil -extract CFBundleShortVersionString raw dist/koolShot.app/Contents/Info.plist)
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
cp -R dist/koolShot.app "$WORK/"
APP="$WORK/koolShot.app"
# The store's copy says which app and team it is; the everyday build doesn't need to.
cp koolShot.entitlements "$WORK/store.entitlements"
plutil -insert com\\.apple\\.application-identifier -string "$TEAM.$BUNDLE" "$WORK/store.entitlements"
plutil -insert com\\.apple\\.developer\\.team-identifier -string "$TEAM" "$WORK/store.entitlements"
[ -n "$TRY" ] || cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"
xattr -cr "$APP"
codesign --force --options runtime --entitlements "$WORK/store.entitlements" --sign "$APPID" "$APP"
codesign --verify --strict "$APP"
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
