#!/bin/bash
# Trigger a mocked smokeOS state on the running AWTRIX simulator.
# Usage: ./Scripts/smokeos-demo.sh idle|listening|thinking|reply|long|error|notify|ask|clear
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HOST="${SMOKEOS_DEMO_HOST:-127.0.0.1}"
PORT="${SMOKEOS_DEMO_PORT:-8766}"
NAME="${1:-idle}"
TEXT="${2:-}"
BODY="$(python3 - "$NAME" "$TEXT" <<'PY'
import json, sys
name, text = sys.argv[1], sys.argv[2]
payload = {"name": name}
if text:
    payload["text"] = text
print(json.dumps(payload))
PY
)"
curl -fsS -X POST "http://${HOST}:${PORT}/smokeos/demo" \
  -H "Content-Type: application/json" \
  -d "$BODY"
echo
