#!/bin/bash
# Start the official AWTRIX NG v1.3.0 simulator with the smokeOS Berry script.
# One command on Linux or Apple silicon macOS:
#   ./Scripts/run-smokeos-sim.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
AWTRIX_TAG="v1.3.0"
AWTRIX_REPO="https://github.com/Blueforcer/awtrix-ng.git"
CACHE="${SMOKEOS_AWTRIX_CACHE:-$ROOT/.awtrix}"
PORT="${SMOKEOS_AWTRIX_PORT:-8080}"
DEMO_PORT="${SMOKEOS_DEMO_PORT:-8766}"
DATA_DIR="${SMOKEOS_AWTRIX_DATA:-$CACHE/data}"
PID_DIR="$CACHE/run"
UNAME="$(uname -s)"

mkdir -p "$CACHE" "$DATA_DIR" "$PID_DIR"

need() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "Missing $1. $2" >&2
    exit 1
  }
}

wait_http() {
  local url="$1"
  local i
  for i in $(seq 1 80); do
    if curl -fsS "$url" >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.25
  done
  echo "Timed out waiting for $url" >&2
  return 1
}

stop_pidfile() {
  local file="$1"
  if [[ -f "$file" ]]; then
    local pid
    pid="$(cat "$file" || true)"
    if [[ -n "${pid}" ]] && kill -0 "$pid" 2>/dev/null; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
    fi
    rm -f "$file"
  fi
}

cleanup() {
  stop_pidfile "$PID_DIR/demo.pid"
  stop_pidfile "$PID_DIR/awtrix.pid"
  if [[ "$UNAME" == Darwin ]]; then
    docker rm -f smokeos-awtrix >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT INT TERM

start_demo() {
  local bind="$1"
  python3 "$ROOT/Scripts/smokeos_demo_server.py" \
    --host "$bind" --port "$DEMO_PORT" --awtrix "http://127.0.0.1:${PORT}" \
    >"$PID_DIR/demo.log" 2>&1 &
  echo $! >"$PID_DIR/demo.pid"
  wait_http "http://127.0.0.1:${DEMO_PORT}/smokeos/health"
}

upload_script() {
  "$ROOT/Scripts/upload-smokeos.sh" "http://127.0.0.1:${PORT}" >/dev/null
}

print_ready() {
  cat <<EOF
smokeOS is running in the AWTRIX NG ${AWTRIX_TAG} simulator.

Web UI:     http://127.0.0.1:${PORT}
Demo state: http://127.0.0.1:${DEMO_PORT}/smokeos/state

The Linux simulator has no knob, buttons, microphone, or speaker.
Drive the assistant with:

  ./Scripts/smokeos-demo.sh idle
  ./Scripts/smokeos-demo.sh listening
  ./Scripts/smokeos-demo.sh thinking
  ./Scripts/smokeos-demo.sh reply "NEPTUNE."
  ./Scripts/smokeos-demo.sh long
  ./Scripts/smokeos-demo.sh error
  ./Scripts/smokeos-demo.sh notify
  ./Scripts/smokeos-demo.sh ask

Leave this window open. Ctrl+C stops the simulator.
EOF
}

run_linux() {
  need python3 "Install Python 3."
  need curl "Install curl."
  need git "Install git."
  need cmake "Install cmake and a C++ compiler."

  local src="$CACHE/awtrix-ng"
  if [[ ! -d "$src/.git" ]]; then
    git clone --depth 1 --branch "$AWTRIX_TAG" "$AWTRIX_REPO" "$src"
  fi
  local bin="$src/.pio/linux/awtrix-linux"
  if [[ ! -x "$bin" ]]; then
    echo "Building AWTRIX NG ${AWTRIX_TAG} Linux runtime. This happens once."
    if command -v apt-get >/dev/null 2>&1; then
      sudo apt-get update
      sudo apt-get install -y build-essential cmake libssl-dev liblzma-dev libjpeg-turbo8-dev python3-venv openssl
    fi
    python3 -m venv "$src/.pio/venv-linux"
    # shellcheck disable=SC1091
    . "$src/.pio/venv-linux/bin/activate"
    python -m pip install platformio
    (cd "$src" && pio pkg install -e native)
    cmake -S "$src" -B "$src/.pio/linux" -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=gcc -DCMAKE_CXX_COMPILER=g++
    cmake --build "$src/.pio/linux" --parallel 2
  fi

  start_demo "127.0.0.1"
  "$bin" \
    --data "$DATA_DIR" \
    --port "$PORT" \
    --width 52 --height 16 \
    --webui "$src/webui/index.html" \
    >"$PID_DIR/awtrix.log" 2>&1 &
  echo $! >"$PID_DIR/awtrix.pid"
  wait_http "http://127.0.0.1:${PORT}/api/v1/display/screen"
  upload_script
  print_ready
  wait "$(cat "$PID_DIR/awtrix.pid")"
}

run_macos() {
  need docker "Install Docker Desktop, then run this command again."
  need curl "Install curl."
  if ! docker info >/dev/null 2>&1; then
    echo "Docker is installed but not running. Start Docker Desktop and try again." >&2
    exit 1
  fi

  local image="smokeos-awtrix-linux:1.3.0"
  if ! docker image inspect "$image" >/dev/null 2>&1; then
    echo "Building the AWTRIX NG ${AWTRIX_TAG} simulator image. This happens once."
    docker build -t "$image" -f "$ROOT/docker/awtrix-linux.Dockerfile" "$ROOT"
  fi

  docker rm -f smokeos-awtrix >/dev/null 2>&1 || true
  docker run -d --name smokeos-awtrix \
    -p "127.0.0.1:${PORT}:8080" -p "127.0.0.1:${DEMO_PORT}:8766" \
    -v "$ROOT:/smokeos:ro" \
    -v "$DATA_DIR:/data" \
    "$image" \
    bash -lc '
      set -euo pipefail
      python3 /smokeos/Scripts/smokeos_demo_server.py --host 0.0.0.0 --port 8766 --awtrix http://127.0.0.1:8080 &
      /opt/awtrix-ng/.pio/linux/awtrix-linux \
        --data /data --port 8080 --width 52 --height 16 \
        --lan --listen 0.0.0.0 \
        --webui /opt/awtrix-ng/webui/index.html &
      for i in $(seq 1 80); do
        curl -fsS http://127.0.0.1:8080/api/v1/display/screen >/dev/null 2>&1 && break
        sleep 0.25
      done
      /smokeos/Scripts/upload-smokeos.sh http://127.0.0.1:8080 >/dev/null
      wait
    ' >/dev/null

  wait_http "http://127.0.0.1:${PORT}/api/v1/display/screen"
  print_ready
  echo
  echo "Docker container: smokeos-awtrix"
  docker wait smokeos-awtrix >/dev/null
}

case "$UNAME" in
  Linux) run_linux ;;
  Darwin) run_macos ;;
  *)
    echo "This simulator helper supports Linux and macOS." >&2
    exit 1
    ;;
esac
