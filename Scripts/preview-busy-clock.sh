#!/bin/bash
# Run a repeating demo in a temporary copy of the Mac preview. No Slack or Mac app.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${SMOKEOS_AWTRIX_CACHE:-$ROOT/.awtrix}/mac-v1.3.0"
BIN="$SRC/.pio/mac/awtrix-script-runner"
if [[ ! -x "$BIN" ]]; then "$ROOT/Scripts/smokeos-preview-mac.sh" "$SRC"; fi
URL=http://127.0.0.1:18084
if curl --noproxy '*' -s --max-time 1 "$URL/" >/dev/null; then
  echo "Port 18084 is in use. Stop the previous preview first." >&2
  exit 1
fi
DIR="$(mktemp -d)"
cleanup() {
  if [[ -n "${pid:-}" ]]; then
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  fi
  rm -rf "$DIR"
}
trap cleanup EXIT
trap 'exit 0' INT TERM
"$BIN" --data "$DIR" --port 18084 --width 52 --height 16 --webui "$SRC/webui/index.html" \
  --clock preview --key-file /dev/null --clock-url http://127.0.0.1 &
pid=$!
api() { curl --noproxy '*' -fsS "$@"; }
for i in {1..80}; do
  kill -0 "$pid"
  if api "$URL/api/v1/display/screen" >/dev/null 2>&1; then break; fi
  sleep 0.1
done
kill -0 "$pid"
api -X PATCH "$URL/api/v1/settings" -H 'Content-Type: application/json' -d '{"autoTransition":false}' >/dev/null
# The native runner has no buttons. Shorten only this copy and simulate taps.
sed -e 's/1500 : 300/8 : 5/' -e '/^  def setup()/a\
    timer.after(2000, / -> self.toggle(now_ms()))\
    timer.after(5000, / -> self.toggle(now_ms()))\
    timer.after(7000, / -> self.toggle(now_ms()))\
    timer.every(15000, / -> self.toggle(now_ms()))
' "$ROOT/Berry/BusyClock.be" |
  api -X PUT "$URL/api/v1/apps/script/BusyClock" -H 'Content-Type: text/plain' --data-binary @-
api -X PUT "$URL/api/v1/apps/active" -H 'Content-Type: application/json' -d '{"name":"BusyClock","fast":true}'
printf '\nsmokeOS Busy Clock • %s • Control-C to stop\n' "$URL"
wait "$pid"
