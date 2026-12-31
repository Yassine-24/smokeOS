#!/bin/bash
# Simulator: no args. TC002: http://CLOCK_IP MAC_IP WEB_USERNAME [PC_IP]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BASE="${1:-http://127.0.0.1:${SMOKEOS_AWTRIX_PORT:-8080}}"
SCRIPT="$ROOT/Berry/smokeOS.be"
if [[ "$BASE" =~ ^http://127\.0\.0\.1:[0-9]+$ ]]; then
  curl -fsS -X PATCH "$BASE/api/v1/settings" -H "Content-Type: application/json" -d '{"autoTransition":false}' >/dev/null
  curl -fsS -X PUT "$BASE/api/v1/apps/script/smokeOS" -H "Content-Type: text/plain" --data-binary @"$SCRIPT"
  curl -fsS -X PUT "$BASE/api/v1/apps/active" -H "Content-Type: application/json" -d '{"name":"smokeOS","fast":true}'
else
  [[ ( $# == 3 || $# == 4 ) && "$BASE" == http://* && -n "$3" && "$3" != *:* ]] || {
    echo 'Usage: ./Scripts/upload-smokeos.sh http://CLOCK_IP MAC_IP WEB_USERNAME [PC_IP]' >&2
    exit 1
  }
  source_text="$(python3 - "${BASE#http://}" "$2" "${4:-}" "$SCRIPT" <<'PY'
from pathlib import Path
import ipaddress, sys
nets = [ipaddress.ip_network(x) for x in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")]
clock, mac, pc, path = sys.argv[1:]
ips = [clock, mac] + ([pc] if pc else [])
if len(set(ips)) != len(ips): sys.exit("Give each device a different IPv4 address.")
for ip in ips:
    if not any(ipaddress.IPv4Address(ip) in net for net in nets):
        sys.exit("Use private home Wi-Fi IPv4 addresses.")
source = Path(path).read_text()
source = source.replace("hosts=127.0.0.1", "hosts="+mac).replace(
    'self.base = "http://127.0.0.1:8766/', f'self.base = "http://{mac}:8767/')
if pc:
    source = source.replace('self.pc_url = ""', f'self.pc_url = "http://{pc}:8767/smokeos"')
    source = source.replace('# @secret  clock', f'# @config  home_live bool "Send home dial questions to Smoke" default=false\n# @secret  pc label="Windows clock key" hosts={pc}\n# @secret  clock')
sys.stdout.write(source)
PY
)"
  printf '%s\n' "$source_text" | curl --noproxy '*' -fsS --user "$3" -X PUT "$BASE/api/v1/apps/script/smokeOS" \
    -H "Content-Type: text/plain" --data-binary @-
fi
echo
