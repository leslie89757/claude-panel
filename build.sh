#!/bin/zsh
set -euo pipefail

HERE="${0:A:h}"
APP="$HOME/Desktop/Claude 面板.app"

echo "embedding VM pty helper..."
/usr/bin/python3 "$HERE/embed_helper.py"

echo "embedding VM query helper..."
/usr/bin/python3 "$HERE/embed_query.py"

echo "building with SwiftPM..."
xcrun swift build -c release --package-path "$HERE"
BIN_DIR="$(xcrun swift build -c release --package-path "$HERE" --show-bin-path)"
BIN="$BIN_DIR/ClaudePanel"
[[ -x "$BIN" ]] || { echo "missing binary: $BIN" >&2; exit 1; }

if [[ ! -f "$HERE/ClaudePanel.icns" ]]; then
  echo "building icon..."
  WORK="$HERE/build"
  mkdir -p "$WORK"
  xcrun swiftc -O -o "$WORK/make-icon" "$HERE/make-icon.swift" -framework AppKit
  "$WORK/make-icon" "$WORK/icon-1024.png"
  ICONSET="$WORK/ClaudePanel.iconset"
  mkdir -p "$ICONSET"
  for spec in "16 icon_16x16" "32 icon_16x16@2x" "32 icon_32x32" "64 icon_32x32@2x" \
              "128 icon_128x128" "256 icon_128x128@2x" "256 icon_256x256" \
              "512 icon_256x256@2x" "512 icon_512x512" "1024 icon_512x512@2x"; do
    set -- ${=spec}
    sips -z "$1" "$1" "$WORK/icon-1024.png" --out "$ICONSET/$2.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$HERE/ClaudePanel.icns"
fi

echo "assembling app bundle..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ClaudePanel"
cp "$HERE/Info.plist" "$APP/Contents/Info.plist"
cp "$HERE/ClaudePanel.icns" "$APP/Contents/Resources/ClaudePanel.icns"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
touch "$APP"

echo "built: $APP"
