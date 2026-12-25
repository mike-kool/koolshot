#!/bin/bash
# Checks what the sandboxed app is allowed to do, using a copy with its own name so real settings aren't touched.
cd "$(dirname "$0")/.." || exit 1
T=.build/sandbox
trap 'rm -rf "$T/koolShot.app"' EXIT
rm -rf $T && mkdir -p $T && cp -R "${SANDBOX_APP:-dist/koolShot.app}" $T/
plutil -replace CFBundleIdentifier -string com.mikekool.koolshot.sandboxtest $T/koolShot.app/Contents/Info.plist
codesign --force --options runtime --entitlements koolShot.entitlements --sign "$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')" $T/koolShot.app 2>/dev/null
# scripts/sandboxtest.sh intel runs the Intel half, translated by Rosetta.
if [ "${1:-}" = intel ]; then arch -x86_64 $T/koolShot.app/Contents/MacOS/koolShot --sandboxtest; else $T/koolShot.app/Contents/MacOS/koolShot --sandboxtest; fi
