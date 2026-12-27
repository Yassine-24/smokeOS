# Official AWTRIX NG Linux runtime, pinned to v1.3.0, for the smokeOS simulator.
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential cmake git curl ca-certificates \
      libssl-dev liblzma-dev libjpeg-turbo8-dev \
      python3 python3-venv python3-pip openssl \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /opt/awtrix-ng
RUN git clone --depth 1 --branch v1.3.0 https://github.com/Blueforcer/awtrix-ng.git . \
    && python3 -m venv .pio/venv-linux \
    && . .pio/venv-linux/bin/activate \
    && python -m pip install --no-cache-dir platformio \
    && pio pkg install -e native \
    && cmake -S . -B .pio/linux -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=gcc -DCMAKE_CXX_COMPILER=g++ \
    && cmake --build .pio/linux --target awtrix-linux --parallel 2

EXPOSE 8080 8766
