#!/bin/zsh
# Runs every check. The three suites share the app's saved tool settings, so they run one after another;
# run together they trip each other up. The sandbox check uses a copy of the app with settings of its own.
cd "$(dirname "$0")/.." || exit 1
B=".build/out/Products/Release/koolShot"
# scripts/test.sh store checks the Mac App Store edition: STORE=1 CHECKS=1 ./build.sh first.
[ "${1:-}" = store ] && B=".build/storechecks/out/Products/Release/koolShot" && export SANDBOX_APP=dist/storechecks/koolShot.app
# scripts/test.sh intel runs the Intel half of the app, translated by Rosetta.
[ "${1:-}" = intel ] && B="arch -x86_64 $B"
(scripts/sandboxtest.sh ${${1:-}:#store} > .build/sandbox.txt 2>&1) &
${=B} --selftest .build/selftest > .build/main.txt 2>&1
KOOLSHOT_TEST=video ${=B} --selftest .build/v > .build/video.txt 2>&1
KOOLSHOT_TEST=text ${=B} --selftest .build/t > .build/text.txt 2>&1
wait
tail -qn1 .build/main.txt .build/video.txt .build/text.txt
grep -h FAIL .build/main.txt .build/video.txt .build/text.txt .build/sandbox.txt
if grep -q ^skipped .build/sandbox.txt; then echo "sandbox: $(cat .build/sandbox.txt)"; else echo "sandbox: $(grep -c ok .build/sandbox.txt) ok"; fi
