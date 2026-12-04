#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Reuse original artwork; normalize only dimensions and alpha for iOS asset catalog.
swift scripts/prepare-icon.swift ../app/src/main/res/mipmap-xxxhdpi/ic_launcher.png App/Assets.xcassets/AppIcon.appiconset/AppIcon.png
xcodegen generate --spec project.yml
