#!/usr/bin/env python3
"""Regenerate Smoke icon sizes from Resources/SmokeIcon/smoke-icon.png."""

from __future__ import annotations

import io
import struct
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
ICON_DIR = ROOT / "Resources" / "SmokeIcon"
MASTER = ICON_DIR / "smoke-icon.png"


def fit_square(img: Image.Image, size: int, fill_ratio: float = 0.90) -> Image.Image:
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    target = max(1, int(size * fill_ratio))
    scale = min(target / img.width, target / img.height)
    nw, nh = max(1, int(round(img.width * scale))), max(1, int(round(img.height * scale)))
    resized = img.resize((nw, nh), Image.Resampling.LANCZOS)
    canvas.paste(resized, ((size - nw) // 2, (size - nh) // 2))
    return canvas


def png_bytes(img: Image.Image) -> bytes:
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    return buf.getvalue()


def write_icns(master: Image.Image, path: Path) -> None:
    entries = [
        (b"icp4", fit_square(master, 16)),
        (b"icp5", fit_square(master, 32)),
        (b"icp6", fit_square(master, 64)),
        (b"ic07", fit_square(master, 128)),
        (b"ic08", fit_square(master, 256)),
        (b"ic09", fit_square(master, 512)),
        (b"ic10", fit_square(master, 1024, 1.0)),
        (b"ic11", fit_square(master, 32)),
        (b"ic12", fit_square(master, 64)),
        (b"ic13", fit_square(master, 256)),
        (b"ic14", fit_square(master, 512)),
    ]
    body = b""
    for tag, img in entries:
        data = png_bytes(img)
        body += tag + struct.pack(">I", 8 + len(data)) + data
    path.write_bytes(b"icns" + struct.pack(">I", 8 + len(body)) + body)


def main() -> None:
    master = Image.open(MASTER).convert("RGBA")
    dark = Image.new("RGBA", master.size, (37, 35, 35, 255))
    dark.alpha_composite(master)
    dark.save(ICON_DIR / "smoke-icon-on-dark.png")
    for size, name in [
        (16, "icon-16.png"),
        (32, "icon-32.png"),
        (64, "icon-64.png"),
        (128, "icon-128.png"),
        (256, "icon-256.png"),
        (512, "icon-512.png"),
        (18, "menubar-18.png"),
        (36, "menubar-36.png"),
        (22, "menubar-22.png"),
        (44, "menubar-44.png"),
    ]:
        fit_square(master, size, 0.94 if size <= 44 else 0.90).save(ICON_DIR / name)
    master.save(ROOT / "Windows" / "smokeOS.ico", format="ICO",
                sizes=[(n, n) for n in (16, 20, 24, 32, 40, 48, 64, 128, 256)])
    write_icns(master, ICON_DIR / "AppIcon.icns")
    print(f"Refreshed icons in {ICON_DIR}")


if __name__ == "__main__":
    main()
