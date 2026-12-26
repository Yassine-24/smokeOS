#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [[ ! -x "$ROOT/dist/smoke" ]]; then
  "$ROOT/Scripts/build-app.sh" release
fi
mkdir -p "$HOME/.local/bin"
cp "$ROOT/dist/smoke" "$HOME/.local/bin/smoke"
chmod 755 "$HOME/.local/bin/smoke"
echo "Installed $HOME/.local/bin/smoke"
echo "Make sure ~/.local/bin is on PATH, then run: smoke status"
