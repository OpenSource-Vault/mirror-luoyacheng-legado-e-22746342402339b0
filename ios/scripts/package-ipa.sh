#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$1"
channel="${2:-rc.1}"
build="${3:-25}"
[[ "$channel" =~ ^rc\.[1-9][0-9]*$ && "$build" =~ ^[1-9][0-9]*$ ]]
out="$PWD/dist"
[[ -d "$app" && -f "$app/Info.plist" ]]
mkdir -p "$out"
exe="$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$app/Info.plist")"
[[ "$exe" == Reader && -f "$app/$exe" ]]
[[ "$(lipo -archs "$app/$exe")" == arm64 ]]
xcrun vtool -show-build "$app/$exe" | grep -E 'platform IOS$'
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/Payload"
ditto "$app" "$stage/Payload/Reader.app"
rm -rf "$stage/Payload/Reader.app/_CodeSignature"
rm -f "$stage/Payload/Reader.app/embedded.mobileprovision"
ipa="$out/Reader-iOS-1.0.0-${channel}-unsigned.ipa"
[[ ! -e "$ipa" ]]
(cd "$stage" && zip -qry "$ipa" Payload)
unzip -tq "$ipa"
python3 scripts/verify-ipa.py "$ipa" "$channel" "$build"
(cd "$out" && shasum -a 256 "$(basename "$ipa")" > SHA256SUMS.txt)
