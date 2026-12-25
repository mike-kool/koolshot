#!/bin/bash
# Checks that the editor comes to the front when the mouse is released. Uses a separate copy of the app.
cd "$(dirname "$0")/.." || exit 1
T=.build/flow
trap 'rm -rf "$T/koolShot.app"' EXIT # never leave a second koolShot around to be opened by mistake
rm -rf $T && mkdir -p $T && cp -R dist/koolShot.app $T/ && cp .build/out/Products/Release/koolShot $T/koolShot.app/Contents/MacOS/
plutil -replace CFBundleIdentifier -string com.mikekool.koolshot.flowtest $T/koolShot.app/Contents/Info.plist
codesign --force --sign - $T/koolShot.app 2>/dev/null
for i in '' '' --slow --slow; do
  rm -f $T/r.txt; open -g -n $T/koolShot.app --args --flowtest "$PWD/$T/r.txt" $i
  for _ in $(seq 40); do [ -f $T/r.txt ] && break; sleep 0.2; done
  echo "run ${i:-normal}"; cat $T/r.txt; sleep 0.5
done
