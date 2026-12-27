#!/bin/bash
# Upload Berry/smokeOS.be to a running AWTRIX NG clock or simulator.
# Usage: ./Scripts/upload-smokeos.sh [http://awtrix-ip:port]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BASE="${1:-http://127.0.0.1:8080}"
SCRIPT="$ROOT/Berry/smokeOS.be"
curl -fsS -X PUT "${BASE}/api/v1/apps/script/smokeOS" \
  -H "Content-Type: text/plain" \
  --data-binary @"$SCRIPT"
echo
curl -fsS -X PUT "${BASE}/api/v1/apps/active" \
  -H "Content-Type: application/json" \
  -d '{"name":"smokeOS","fast":true}'
echo
