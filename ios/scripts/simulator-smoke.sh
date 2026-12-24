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
choices = [(tuple(map(int, runtime.split("iOS-")[-1].split("-"))), device["udid"])
           for runtime, devices in runtimes.items() if ".iOS-" in runtime
           for device in devices if device["name"].startswith(sys.argv[1])]
print(max(choices)[1])
PY
)
  printf '%s\n' "$udid" > "simulator-evidence/$family-udid.txt"
  xcrun simctl bootstatus "$udid" -b
  xcrun simctl install "$udid" "$app"
  xcrun simctl launch "$udid" "$bundle" -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN | tee "simulator-evidence/$family-launch.txt"
  sleep 6
  xcrun simctl io "$udid" screenshot "simulator-evidence/$family-light.png"
  # Exercise the production route handler, including returning to the shelf.
  for tab in discover feeds profile shelf; do
    xcrun simctl openurl "$udid" "legado-reader://$tab"
    sleep 2
    xcrun simctl io "$udid" screenshot "simulator-evidence/$family-$tab.png"
  done
  xcrun simctl ui "$udid" appearance dark
  xcrun simctl ui "$udid" content_size accessibility-large
  sleep 3
  xcrun simctl io "$udid" screenshot "simulator-evidence/$family-dark-large.png"
  xcrun simctl terminate "$udid" "$bundle"
  xcrun simctl shutdown "$udid"
}
