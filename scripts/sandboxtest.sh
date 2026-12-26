#!/bin/bash
# Checks what the sandboxed app is allowed to do, using a copy with its own name so real settings aren't touched.
cd "$(dirname "$0")/.." || exit 1
T=.build/sandbox
ID=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
# Without one, macOS takes every build for a different app and stops to ask about the last one's files.
[ -n "$ID" ] || { echo "skipped: the sandbox check needs an Apple Development certificate"; exit 0; }
trap 'rm -rf "$T/koolShot.app"' EXIT
rm -rf $T && mkdir -p $T && cp -R "${SANDBOX_APP:-dist/koolShot.app}" $T/
plutil -replace CFBundleIdentifier -string com.mikekool.koolshot.sandboxtest $T/koolShot.app/Contents/Info.plist
codesign --force --options runtime --entitlements koolShot.entitlements --sign "$ID" $T/koolShot.app 2>/dev/null
# scripts/sandboxtest.sh intel runs the Intel half, translated by Rosetta.
RUN=("$T/koolShot.app/Contents/MacOS/koolShot" --sandboxtest); [ "${1:-}" = intel ] && RUN=(arch -x86_64 "${RUN[@]}")
# Stops after 3 minutes: macOS can hold the app at a question about an earlier copy's files, and it would wait forever.
perl -e 'alarm 180; exec @ARGV' "${RUN[@]}"
[ $? -eq 142 ] && echo "FAIL  the sandbox check didn't finish: look for a macOS question about koolShot, or restart the Mac"
