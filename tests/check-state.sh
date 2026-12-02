#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
stage=$(mktemp -d .build/state.XXXXXX)
domain="${APP_ID_PREFIX:-dev.desk}.system-meters.test.$(uuidgen)"
trap 'defaults delete "$domain" >/dev/null 2>&1 || true; rm -rf "$stage"' EXIT
cp upstream/smc.swift "$stage/smc.swift"
patch -s -d "$stage" -p0 < patches/read-only-smc.patch
xcrun clang -O2 -c Sources/Counters.c -o "$stage/c.o"
xcrun swiftc -O -import-objc-header Sources/Counters.h Sources/{Battery,Sampler,Model,History,Solar}.swift \
    "$stage/smc.swift" "$stage/c.o" tests/state/main.swift -o "$stage/check"
"$stage/check" write "$domain" "$PWD/$stage/history.plist"
"$stage/check" read "$domain" "$PWD/$stage/history.plist"
