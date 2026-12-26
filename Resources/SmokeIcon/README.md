# Smoke icon assets

`smoke-icon.png` is the transparent master used by the app, menu bar, and main window.
`smoke-pixel-16.png` is the 16×16 simulator face.

Regenerated sizes (`icon-*.png`, `menubar-*.png`, `AppIcon.icns`, `smoke-icon-on-dark.png`) come from `Scripts/refresh-icons.py`.

To replace the icon everywhere:

1. Replace `smoke-icon.png` with a square transparent PNG of the new character.
2. Run `python3 Scripts/refresh-icons.py`.
3. Rebuild with `./Scripts/build-app.sh`.

The menu bar, main window, app bundle, and simulator all load from this folder, so one replacement stays consistent.
