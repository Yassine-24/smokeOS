#!/usr/bin/env bash
# Produce a local TC002 development bundle only. Never deploy from a build.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $(uname -sm) != 'Linux x86_64' ]]; then
  echo 'Use an x86-64 Linux or WSL2 build host. See Firmware/README.md.' >&2
  exit 1
fi
out="$PWD/dist/smokeOS-tc002"
python3 Firmware/prepare.py
cd .awtrix/smokeos-tc002
jobs=${JOBS:-4}
pio pkg install -e native
cmake --preset host
cmake --build --preset host -j "$jobs"
ctest --preset host --output-on-failure
source tools/tc002/toolchain/env.sh
if [[ -z ${TC002_MUSL_PREFIX:-} ]]; then
  if [[ ! -x "$TC002_CACHE/smokeOS-musl/output/host/bin/arm-linux-gcc" ]]; then
    python3 tools/system/build.py toolchain --work "$TC002_CACHE/smokeOS-musl" --jobs "$jobs"
  fi
  export TC002_MUSL_PREFIX="$TC002_CACHE/smokeOS-musl/output/host/bin/arm-linux-"
fi
if [[ -z ${TC002_GLIBC_PREFIX:-} ]]; then
  bash tools/tc002/toolchain/fetch-arm-gnu-9.2.sh "$TC002_CACHE/toolchains"
  export TC002_GLIBC_PREFIX="$TC002_CACHE/toolchains/gcc-arm-9.2-2019.12-x86_64-arm-none-linux-gnueabihf/bin/arm-none-linux-gnueabihf-"
fi
tc002_need_musl
tc002_need_glibc
tools/tc002/kernel/fetch-source.sh
tools/tc002/kernel/prepare-tree.sh
bash tools/tc002/install/build_bundle.sh "$out" --jobs "$jobs"
test -s "$out/bundle/release.img"
sha256sum "$out/bundle/release.img"
