#!/usr/bin/env python3
"""Save the current AWTRIX 52x16 frame as a nearest-neighbor PNG."""

from __future__ import annotations

import argparse
import json
import struct
import urllib.request
import zlib
from pathlib import Path


def write_png(path: Path, width: int, height: int, rows: list[bytes]) -> None:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    raw = b"".join(b"\x00" + row for row in rows)
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    path.write_bytes(png)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--url", default="http://127.0.0.1:8080/api/v1/display/screen")
    parser.add_argument("--out", required=True)
    parser.add_argument("--scale", type=int, default=12)
    args = parser.parse_args()

    with urllib.request.urlopen(args.url, timeout=5) as response:
        data = json.loads(response.read().decode("utf-8"))

    width = int(data["width"])
    height = int(data["height"])
    pixels = data["pixels"]
    scale = max(1, args.scale)
    rows: list[bytes] = []
    for y in range(height):
        row = b""
        for x in range(width):
            color = int(pixels[y * width + x])
            pixel = bytes([(color >> 16) & 255, (color >> 8) & 255, color & 255])
            row += pixel * scale
        rows.extend([row] * scale)

    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    write_png(out, width * scale, height * scale, rows)
    print(out)


if __name__ == "__main__":
    main()
