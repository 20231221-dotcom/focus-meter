#!/bin/zsh
# アプリアイコン Resources/AppIcon.icns を作り直す。
set -euo pipefail
cd "$(dirname "$0")/.."
TMP=$(mktemp -d)
swift scripts/make_icon.swift "$TMP/icon_1024.png"
ICONSET="$TMP/AppIcon.iconset"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s "$TMP/icon_1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d "$TMP/icon_1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
cp "$TMP/icon_1024.png" docs/images/app-icon.png 2>/dev/null || { mkdir -p docs/images && cp "$TMP/icon_1024.png" docs/images/app-icon.png; }
rm -rf "$TMP"
echo "Created Resources/AppIcon.icns"
