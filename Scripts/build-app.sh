#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG="${1:-release}"
swift build -c "$CONFIG"

BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
APP="$ROOT/dist/smokeOS.app"
MACOS="$APP/Contents/MacOS"
RES="$APP/Contents/Resources"

rm -rf "$APP"
mkdir -p "$MACOS" "$RES"

cp "$BIN_DIR/smokeOS" "$MACOS/smokeOS"
cp "$BIN_DIR/smoke" "$ROOT/dist/smoke"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
mkdir -p "$RES/SmokeIcon"
cp "$ROOT/Resources/SmokeIcon/"*.png "$RES/SmokeIcon/"
cp "$ROOT/Resources/SmokeIcon/AppIcon.icns" "$RES/AppIcon.icns"
cp "$ROOT/Resources/SmokeIcon/smoke-icon.png" "$RES/SmokeIcon/smoke-icon.png"

chmod 755 "$MACOS/smokeOS" "$ROOT/dist/smoke"

if command -v codesign >/dev/null 2>&1; then
  # Entitlements are embedded by codesign. Do not copy the plist into Contents/,
  # or the bundle contains an unsigned nested file and signing fails.
  codesign --force --sign - --entitlements "$ROOT/Resources/smokeOS.entitlements" "$APP"
fi

echo "Built: $APP"
echo "CLI:   $ROOT/dist/smoke"
echo "Launch with: open \"$APP\""
