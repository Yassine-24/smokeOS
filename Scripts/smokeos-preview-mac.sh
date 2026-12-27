#!/bin/bash
# Build the v1.3.0 host on macOS. Its normal renderer follows a remote ESP32.
# For preview, drive the local canvas exactly like LinuxRuntimeLoop and use the
# host's default loopback-only web service without a remote clock or UDP port.
set -euo pipefail
CACHE="$1"
if [[ ! -f "$(brew --prefix openssl@3)/include/openssl/ssl.h" ]]; then
  echo "Install OpenSSL with brew install openssl@3" >&2
  exit 1
fi
mkdir -p "$CACHE"
cd "$CACHE"
if [[ ! -d .git ]]; then
  git clone --depth 1 --branch v1.3.0 https://github.com/Blueforcer/awtrix-ng.git .
fi
[[ "$(git rev-parse HEAD)" == 8137cee22bc133e7edc7fa6702be0d9349aa395b ]] || exit 1
mkdir -p .pio/libdeps/native/base64/src
if [[ ! -x .pio/tools/bin/cmake ]]; then
  python3 -m venv .pio/tools
  .pio/tools/bin/python -m pip install cmake==3.31.6
fi
export PATH="$PWD/.pio/tools/bin:$PATH"
if [[ ! -s .pio/libdeps/native/base64/src/base64.hpp ]]; then
  curl -fsSL https://raw.githubusercontent.com/Densaugeo/base64_arduino/ac168f5fa2865de855384f6a2d61444ce7d92c27/src/base64.hpp -o .pio/libdeps/native/base64/src/base64.hpp
fi
if [[ ! -d .pio/jpeg ]]; then
  git clone --depth 1 --branch 3.1.1 https://github.com/libjpeg-turbo/libjpeg-turbo.git .pio/jpeg
fi
if [[ ! -f .pio/jpeg-build/libjpeg.a ]]; then
  cmake -S .pio/jpeg -B .pio/jpeg-build -DENABLE_SHARED=OFF -DWITH_TURBOJPEG=OFF -DWITH_SIMD=OFF
  cmake --build .pio/jpeg-build --target jpeg-static --parallel 6
fi
cp .pio/jpeg-build/jconfig.h .pio/jpeg/src/
python3 - <<'PY'
from pathlib import Path
from subprocess import check_output
path = Path("src/platform/linux/remote/ScriptRunner.cpp")
code = check_output(["git", "show", "HEAD:" + str(path)], text=True)
def replace_block(first, after, replacement=""):
    global code
    start = code.index(first)
    code = code[:start] + replacement + code[code.index(after, start):]
replace_block("  std::string error;", "void ScriptRunner::composeCapabilities",
              "  return -1;\n}\n\nvoid ScriptRunner::composeAccess() {}\n\n")
replace_block("  role_.setOnCapabilities", "  http_.setOnConfigChanged", "  http_.setDeviceCapabilities(own);\n")
replace_block("  application_.emplace", "  scriptServices_.audioStats")
replace_block("  app_->tick(now, nullptr)", "  store_.tick(now)", "  app_->tick(now, scripts_);\n  app_->render(now);\n")
for line in ("capabilities_->hostOfClock();", "role_.bindScripts(*scripts_, engine());", "role_.bindIcons(scriptIcon_);"):
    code = code.replace("  " + line + "\n", "")
path.write_text(code)
PY
cmake -S . -B .pio/mac -DAWTRIX_HOST_ONLY=ON -DBUILD_TESTING=OFF -DCMAKE_BUILD_TYPE=Release \
  -DOPENSSL_ROOT_DIR="$(brew --prefix openssl@3)" -DJPEG_INCLUDE_DIR="$PWD/.pio/jpeg/src" \
  -DJPEG_LIBRARY="$PWD/.pio/jpeg-build/libjpeg.a"
cmake --build .pio/mac --target awtrix-script-runner --parallel 6
