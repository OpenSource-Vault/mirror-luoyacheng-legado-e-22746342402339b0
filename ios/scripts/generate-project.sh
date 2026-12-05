#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Always use the dedicated full-bleed iOS artwork supplied by the user.
# Never regenerate from Android assets (which include their own padding/mask).
swift scripts/prepare-icon.swift Branding/ReaderIcon.webp App/Assets.xcassets/AppIcon.appiconset/AppIcon.png
xcodegen generate --spec project.yml
