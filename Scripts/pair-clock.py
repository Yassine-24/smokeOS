#!/usr/bin/env python3
"""Owner-only USB setup. No network connections to the clock or Slack."""
import argparse
import os
from pathlib import Path
import secrets
import subprocess
import tempfile

ROLES = {"mac": b"M", "windows": b"W"}


def create(folder):
    folder.mkdir(mode=0o700)
    for name, role in ROLES.items():
        with (folder / (name + ".smokepair")).open("xb") as f:
            f.write(role + secrets.token_bytes(32))
    print("Created two private pairing files. Import each on its own computer.")


def usb(*args):
    subprocess.run(["adb", "-d", *args], check=True, stdin=subprocess.DEVNULL,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def provision(folder):
    with tempfile.TemporaryDirectory() as tmp:
        for name, role in ROLES.items():
            data = (folder / (name + ".smokepair")).read_bytes()
            if len(data) != 33 or data[:1] != role:
                raise ValueError("Unexpected pairing file")
            (Path(tmp) / name).write_bytes(data[1:])
        usb("shell", "umask 077 && mkdir -p /data/smokeOS && chmod 700 /data/smokeOS")
        for name in ROLES:
            dest = "/data/smokeOS/" + name + ".key"
            usb("push", str(Path(tmp) / name), dest + ".new")
            usb("shell", f"chmod 600 {dest}.new && mv {dest}.new {dest}")
    print("Clock pairing updated. Restart the clock before testing.")


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    command = parser.add_subparsers(dest="cmd", required=True)
    for verb in ("create", "provision"):
        command.add_parser(verb).add_argument("folder", type=Path)
    command.add_parser("offline").add_argument("mode", choices=("on", "off"))
    args = parser.parse_args()
    if args.cmd == "create":
        return create(args.folder)
    # -d permits one physical USB device. Refuse other ADB targets.
    usb("shell", "test -x /tmp/awtrix-release/bin/awtrix-tc002d && test -d /data/awtrix-ng")
    if args.cmd == "provision":
        return provision(args.folder)
    if args.mode == "on":
        usb("shell", "test -f /data/smokeOS/mac.key && test -f /data/smokeOS/windows.key && "
            "test ! -f /data/awtrix-ng/state/keep-adb-tcp && mkdir -p /data/awtrix-ng/network && touch /data/awtrix-ng/network/smokeOS-offline")
    else:
        usb("shell", "rm -f /data/awtrix-ng/network/smokeOS-offline")
    print("Offline setting saved. Restart the clock to apply it.")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError):
        raise SystemExit("Setup failed. Check the new folder, files, ADB and USB clock. Retry before rebooting.")
