#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
ssl="${OPENSSL_ROOT_DIR:-$(brew --prefix openssl@3)}"
c++ -std=c++17 -Wall -Wextra -Werror -I"$ssl/include" -L"$ssl/lib" \
  Tests/ClockLink/Peripheral.cpp -lcrypto -o .build/clock-test-peripheral
swiftc Sources/SmokeOSMac/ClockCipher.swift Tests/ClockLink/main.swift -o .build/clock-test-mac
export SMOKEOS_CLOCK_TEST="$PWD/.build/clock-test"
dotnet run --project Windows/Tests/SlackTests.csproj
