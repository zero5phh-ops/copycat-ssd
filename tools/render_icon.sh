#!/bin/sh
# Renders the app icon from CopyCatSSD/LogoMark.swift (one source of truth).
set -e
cd "$(dirname "$0")/.."
OUT=CopyCatSSD/Assets.xcassets/AppIcon.appiconset/AppIcon.png
TMP=$(mktemp -d)
swiftc -parse-as-library -O CopyCatSSD/LogoMark.swift tools/render_icon.swift -o "$TMP/render_icon"
"$TMP/render_icon" "$TMP/icon.png"
# App icons must not have an alpha channel.
sips -s format jpeg "$TMP/icon.png" --out "$TMP/icon.jpg" >/dev/null
sips -s format png "$TMP/icon.jpg" --out "$OUT" >/dev/null
rm -rf "$TMP"
echo "wrote $OUT"
