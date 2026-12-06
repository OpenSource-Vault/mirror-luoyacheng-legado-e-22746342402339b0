#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Always use the dedicated full-bleed iOS artwork supplied by the user.
# Never regenerate from Android assets (which include their own padding/mask).
swift scripts/prepare-icon.swift Branding/ReaderIcon.webp App/Assets.xcassets/AppIcon.appiconset/AppIcon.png
# Original launcher alternatives are separate from the user-provided primary icon.
command -v rsvg-convert >/dev/null || { echo "Install librsvg (rsvg-convert) before generating the iOS project." >&2; exit 1; }
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
python3 scripts/original-launcher-svg.py "$tmp"
for n in 1 2 3 4 5 6 7; do
  name="Launcher$n"
  rsvg-convert -w 1024 -h 1024 -o "$tmp/$name.png" "$tmp/$name.svg"
  swift scripts/prepare-icon.swift "$tmp/$name.png" "App/Assets.xcassets/$name.appiconset/Icon.png"
  sips -z 192 192 "App/Assets.xcassets/$name.appiconset/Icon.png" --out "App/Assets.xcassets/${name}Preview.imageset/Preview.png" >/dev/null
done
sips -z 192 192 App/Assets.xcassets/AppIcon.appiconset/AppIcon.png --out App/Assets.xcassets/ReaderDefaultIconPreview.imageset/Preview.png >/dev/null
sips -z 240 240 App/Assets.xcassets/AppIcon.appiconset/AppIcon.png --out App/Assets.xcassets/ReaderLaunchLogo.imageset/Logo.png >/dev/null
xcodegen generate --spec project.yml
