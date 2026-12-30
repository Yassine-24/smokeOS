# Smoke icon assets

The transparent master `smoke-icon.png` keeps Smoke’s cloud silhouette, black eyes and coral headphones. Run `python3 Scripts/refresh-icons.py` with Pillow installed to generate the Mac icon, menu bar sizes and Windows ICO. Rebuild the apps afterward.

The 18×14 display sprite is pixel art in `Berry/smokeOS.be` and `Sources/SmokeOSCore/PixelFace.swift`. Run `python3 Scripts/windows-art.py` to refresh the Windows preview after changing the sprite or compact font. The old `smoke-pixel-16.png` is a reference only.
