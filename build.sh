#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

_env_sign_id="${SIGN_ID-}"
_env_team="${DEVELOPMENT_TEAM-}"
_env_prefix="${APP_ID_PREFIX-}"
_env_bundle_id="${BUNDLE_ID-}"
if [[ -f ./config.local.sh ]]; then
    # shellcheck source=/dev/null
    source ./config.local.sh
fi
SIGN_ID="${_env_sign_id:-${SIGN_ID:--}}"
DEVELOPMENT_TEAM="${_env_team:-${DEVELOPMENT_TEAM:-}}"
APP_ID_PREFIX="${_env_prefix:-${APP_ID_PREFIX:-dev.desk}}"
BUNDLE_ID="${_env_bundle_id:-${BUNDLE_ID:-${APP_ID_PREFIX}.system-meters}}"

shasum -a 256 -c upstream/SHA256SUMS
mkdir -p .build
stage=$(mktemp -d .build/pulse.XXXXXX)
trap 'rm -rf "$stage"' EXIT
app="$stage/系统仪表.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp upstream/smc.swift "$stage/smc.swift"
patch -s -d "$stage" -p0 < patches/read-only-smc.patch
cp Info.plist "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$app/Contents/Info.plist"

install -m 644 "assets/icon/system-meters.icns" "$app/Contents/Resources/DeskIcon.icns"
ditto zh-Hans.lproj "$app/Contents/Resources/zh-Hans.lproj"
install -m 644 upstream/LICENSE "$app/Contents/Resources/Stats-LICENSE.txt"
install -m 644 LICENSE "$app/Contents/Resources/LICENSE.txt"
install -m 644 THIRD_PARTY_NOTICES.md "$app/Contents/Resources/THIRD_PARTY_NOTICES.md"

xcrun clang -mmacosx-version-min=14.0 -O2 -c Sources/Counters.c -o "$stage/Counters.o"
xcrun swiftc -target "$(uname -m)-apple-macos14" -O -import-objc-header Sources/Counters.h \
    Sources/*.swift "$stage/smc.swift" "$stage/Counters.o" -o "$app/Contents/MacOS/MenuPulse"
codesign --force --sign "$SIGN_ID" "$app"
codesign --verify --deep --strict "$app"
python3 - "$app" "$PWD/系统仪表.app" <<'PY'
import ctypes, os, sys
src, dst = map(os.fsencode, sys.argv[1:])
if os.path.exists(dst):
    if ctypes.CDLL(None, use_errno=True).renamex_np(src, dst, 2):
        raise OSError(ctypes.get_errno(), "bundle swap")
else:
    os.rename(src, dst)
PY
echo "$PWD/系统仪表.app"
