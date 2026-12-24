#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
app="$1"
bundle=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")
mkdir -p simulator-evidence
xcrun simctl list devices available -j > simulator-evidence/devices.json
case "$2" in iPhone|iPad) family="$2" ;; *) exit 2 ;; esac
{
  udid=$(python3 - "$family" <<'PY'
import json, sys
with open("simulator-evidence/devices.json") as f:
    runtimes = json.load(f)["devices"]
# Reproduce the same phone and tablet across clean runner images. Prefer
# the latest runtime, then the regression model, never a random UUID alone.
model = {"iPhone": "iPhone 17", "iPad": "iPad Air 11-inch (M2)"}[sys.argv[1]]
choices = [(tuple(map(int, runtime.split("iOS-")[-1].split("-"))),
            device["name"] == model, device["name"], device["udid"])
           for runtime, devices in runtimes.items() if ".iOS-" in runtime
           for device in devices if device["name"].startswith(sys.argv[1])]
print(max(choices)[-1])
PY
)
  printf '%s\n' "$udid" > "simulator-evidence/$family-udid.txt"
  xcrun simctl bootstatus "$udid" -b
  xcrun simctl install "$udid" "$app"
  xcrun simctl launch "$udid" "$bundle" -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN | tee "simulator-evidence/$family-launch.txt"
  sleep 6
  xcrun simctl io "$udid" screenshot "simulator-evidence/$family-light.png"
  xcrun simctl ui "$udid" appearance dark
  xcrun simctl ui "$udid" content_size accessibility-large
  sleep 3
  xcrun simctl io "$udid" screenshot "simulator-evidence/$family-dark-large.png"
  xcrun simctl terminate "$udid" "$bundle"
  xcrun simctl ui "$udid" appearance light
  xcrun simctl ui "$udid" content_size large
  result="$RUNNER_TEMP/$family-reader.xcresult"
  status=0
  xcodebuild test-without-building -project Reader.xcodeproj -scheme ReaderNavigation \
    -configuration Debug -destination "platform=iOS Simulator,id=$udid" \
    -derivedDataPath "$RUNNER_TEMP/reader-simulator" -parallel-testing-enabled NO \
    -resultBundlePath "$result" 2>&1 | tee "$family-ui.log" || status=$?
  if [[ -d "$result" ]]; then
    xcrun xcresulttool export attachments --path "$result" --output-path "simulator-evidence/$family-ui"
  fi
  xcrun simctl shutdown "$udid"
  exit "$status"
}
