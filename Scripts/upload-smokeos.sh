#!/bin/bash
# Simulator: no args. TC002: http://CLOCK_IP MAC_IP WEB_USERNAME
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BASE="${1:-http://127.0.0.1:${SMOKEOS_AWTRIX_PORT:-8080}}"
SCRIPT="$ROOT/Berry/smokeOS.be"
if [[ "$BASE" =~ ^http://127\.0\.0\.1:[0-9]+$ ]]; then
  curl -fsS -X PATCH "$BASE/api/v1/settings" -H "Content-Type: application/json" -d '{"autoTransition":false}' >/dev/null
  curl -fsS -X PUT "$BASE/api/v1/apps/script/smokeOS" -H "Content-Type: text/plain" --data-binary @"$SCRIPT"
  curl -fsS -X PUT "$BASE/api/v1/apps/active" -H "Content-Type: application/json" -d '{"name":"smokeOS","fast":true}'
else
  [[ $# == 3 && "$BASE" == http://* && -n "$3" && "$3" != *:* ]] || {
    echo 'Usage: ./Scripts/upload-smokeos.sh http://CLOCK_IP MAC_IP WEB_USERNAME' >&2
    exit 1
  }
  python3 - "${BASE#http://}" "$2" <<'PY'
import ipaddress, sys
nets = [ipaddress.ip_network(x) for x in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")]
for ip in sys.argv[1:]:
    if not any(ipaddress.IPv4Address(ip) in net for net in nets):
        sys.exit("Use private home Wi-Fi IPv4 addresses.")
PY
  # AWTRIX requires a literal allowlisted host for secret substitution.
  # Only specialize the two addresses. No credential is written to the source.
  sed -e "s/hosts=127\.0\.0\.1/hosts=$2/" \
      -e "/self\.base = \"http/s/127\.0\.0\.1:8766/$2:8767/" "$SCRIPT" |
    curl --noproxy '*' -fsS --user "$3" -X PUT "$BASE/api/v1/apps/script/smokeOS" \
      -H "Content-Type: text/plain" --data-binary @-
fi
echo
