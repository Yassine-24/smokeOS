# smokeOS on the TC002 over Bluetooth

**Experimental, for development at home.** The Windows ZIP runs independently. Stock AWTRIX NG v1.3.0 supports the [existing home Wi-Fi path](../SETUP.md). Bluetooth clock audio requires this separate build. There is no hardware-tested release image here. Keep both radio settings off on stock firmware. The desktop packages never flash the clock.

## What was checked

On Apple silicon, the native C++ clock protocol exchanged packets with the Swift cipher and the C# session through local pipes. The tests cover wrong and stale packets, Mac priority, PC takeover after a lost receipt, one mock send, notification deduplication and missing WAV data. The modified AWTRIX translation units passed host syntax checks. The AWTRIX Mac preview exercised the stock Berry display path. These checks cannot exercise real ATT queues, simultaneous central connections, the TC002 audio drivers, a firmware boot or Windows sign-in.

```sh
cd ~/Documents/smokeOS
swift test
# With .NET 10, Xcode command line tools and Homebrew openssl@3
./Scripts/test-clock-link.sh
python3 Firmware/prepare.py
```

Preparation uses [Blueforcer v1.3.0](https://github.com/Blueforcer/awtrix-ng/tree/8137cee22bc133e7edc7fa6702be0d9349aa395b) and makes a local commit in the separate ignored `.awtrix/smokeos-tc002` clone. The upstream builder exports committed files. Keep edits in this directory, outside the generated clone.

## Build and recovery gates

1. On x86-64 Linux or WSL2, use its Linux filesystem, the [upstream prerequisites](https://github.com/Blueforcer/awtrix-ng/blob/v1.3.0/docs/developers/tc002/install-tools.md), PlatformIO, CMake, Ninja, OpenSSL development headers and squashfs-tools 4.6+. The first build downloads and compiles two toolchains, drivers and their dependencies. The script runs the upstream host suite including the offline-start test before building the bundle. It never runs deploy.

```sh
git clone --branch main https://github.com/Yassine-24/smokeOS.git ~/smokeOS-build
cd ~/smokeOS-build
python3 Firmware/prepare.py
(cd .awtrix/smokeos-tc002 && python3 tools/system/build.py doctor)
./Scripts/build-clock.sh
```

2. Before installing anything on a factory clock, read the [USB instructions](https://github.com/Blueforcer/awtrix-ng/blob/v1.3.0/docs/developers/tc002/install-tools.md#back-up-the-flash). For a private partition backup, use a USB data cable, one TC002, ADB, Node 22+ and Python 3. Use the serial shown by ADB. The documented TC002 serial is shown below. The backup can include credentials. Keep it outside source control and cloud sync. A backup after installation only captures the current state.

```sh
cd ~/Documents/smokeOS/.awtrix/smokeos-tc002
installer=tools/tc002/install/tc002_install.py
serial=0123456789ABCDEF
umask 077
python3 "$installer" --serial "$serial" connect
python3 "$installer" --serial "$serial" backup --output "$HOME/TC002-private-backup"
python3 "$installer" verify-backup "$HOME/TC002-private-backup"
```

3. Validate [stock installation and recovery](../SETUP.md#when-the-tc002-arrives) first. Keep its USB bundle, private backup and original rescue files. For a later custom release, follow [upstream USB deploy](https://github.com/Blueforcer/awtrix-ng/blob/v1.3.0/docs/developers/tc002/install-tools.md#deploy) only after successful host tests, a repeatable bundle build, USB status and a known recovery plan. The output is `dist/smokeOS-tc002/bundle`. Use the upstream installer with the whole bundle. Never flash the standalone image directly. If a loader write is interrupted, follow the upstream failure instructions before rebooting. A physical reset can erase user data. Remove private pairing material separately before transferring the clock.

## Pair at home after a verified custom installation

On the Mac, with only the AWTRIX clock attached over USB and ADB available, run these from the project root. Use a new private directory. No pairing data is printed.

```sh
cd ~/Documents/smokeOS
python3 Scripts/pair-clock.py create "$HOME/smokeOS-private"
python3 Scripts/pair-clock.py provision "$HOME/smokeOS-private"
```

1. Upload [the same Berry script](../Berry/smokeOS.be) as **smokeOS** using the Scripts editor on trusted home Wi-Fi. Turn on **Bluetooth (smokeOS firmware only)** under app settings. Leave **Send Bluetooth dial questions to Smoke in Slack** off. Select **System → Voice assistant → smokeOS**, keep the default buttons and restart the clock. If speech is installed, enable **Speak dial replies**.
2. In Mac **Settings → TC002**, import `mac.smokepair` and allow Bluetooth. This disables the home HTTP listener. Transfer only `windows.smokepair` privately via USB to [Windows](../Windows/README.md) and import it in settings. Allow pairing only with your clock. Keep both desktops in demo. The Mac saves its key in Keychain and Windows uses current-user DPAPI. Remove the loose files after successful pairing. To replace a lost key, repeat provisioning with a fresh folder and reimport both files.
3. Test a short dial question, notifications, paging and optional speech. Try 3, 8 and 20 seconds of speech, then sleep the active host. Check the other one takes over and stays active when the first wakes. With neither available, a dial hold should show **NO HOST**. Confirm both computers can see the service concurrently and negotiate MTU ≥177. Record timing and retry behavior before relying on the radio.
4. Verify each Slack sign-in with **Check Slack access** on each host. Confirm refresh on one leaves the other working through a renewal cycle. Only then enable both hosts’ live modes and the clock’s live dial setting. A live dial question sends directly to the existing Smoke in private #smokeos-test. No computer is needed for the clock face, but one awake, signed-in computer with internet is required for live Smoke.
5. After Bluetooth works on home Wi-Fi, test offline startup while USB is still connected. Run the following, then power-cycle and verify the clock neither joins Wi-Fi nor opens a setup hotspot. The custom daemon keeps the shared radio drivers. Confirm the clock still records and displays answers. Check local Bluetooth policy with UCF before campus use.

```sh
python3 Scripts/pair-clock.py offline on
```

To restore normal Wi-Fi startup at home, run the following over USB and restart the clock. Disable the script’s Bluetooth settings and re-enable the Mac Wi-Fi listener if switching back. Stock firmware ignores the offline flag.

```sh
python3 Scripts/pair-clock.py offline off
```

## Data and failure handling

The [stock voice module](https://blueforcer.github.io/awtrix-ng/tc002/guides/voice-scripts/) keeps the clip opaque. The extension reads only the active smokeOS app’s WAV. [AWTRIX BLE](https://blueforcer.github.io/awtrix-ng/tc002/guides/ble/) carries encrypted records. Each role has a separate random USB secret. Both peers contribute fresh random challenges. HMAC-SHA256 derives a session key and AES-256-GCM authenticates each direction with separate counters. The BLE service accepts no shell commands, URLs or arbitrary file paths. Protect the AWTRIX administrator account and only install trusted scripts.

The clock keeps the current host while healthy. Windows waits briefly for a simultaneous Mac connection. Missing heartbeats expire after 8.5 seconds. Only contiguous WAV bytes are acknowledged. Interruption before send permission discards the turn. The clock stores the turn ID and corresponding DONE marker before issuing one grant. After that, the other host can only look up the exact marker or Slack timestamp. A lost grant may mean zero posts. Check the private channel before repeating an uncertain question. In-flight state and the most recent 64 notification IDs are in memory and clear on restart.
