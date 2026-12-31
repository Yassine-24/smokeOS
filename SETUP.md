# smokeOS setup

For the PC, follow the [Windows 11 preview guide](Windows/README.md).

## On this Mac today

The Mac menu-bar app handles speech, Slack, matching replies, automatic Keychain renewal and notifications. Keep it running and the Mac awake. Smoke’s Slack automation must still be enabled. The preview, Docker and a coding assistant are unnecessary once the TC002 is paired.

### 1. Build and open smokeOS

Quit any older copy from the menu bar first. These commands use Xcode’s Swift tools, Python 3, Git and Homebrew on Apple silicon. The first preview build downloads the pinned AWTRIX source, CMake and build dependencies under the ignored `.awtrix` folder. It can take a few minutes. Subsequent runs use the cache.

```bash
cd ~/Documents/smokeOS
git status --short --branch
git switch main
git pull --ff-only origin main
swift --version
brew list --versions openssl@3 || brew install openssl@3
./Scripts/test.sh
./Scripts/build-app.sh
open "$PWD/dist/smokeOS.app"
```

Check **Settings → Slack connection → Live Slack** before asking. A fresh install defaults to demo. An existing installation remembers its setting. Turn Live Slack **off** for the following tests. Leave **Launch at login** enabled for autonomous startup.

### 2. Start the 52×16 browser preview

```bash
cd ~/Documents/smokeOS
./Scripts/run-smokeos-sim.sh --mac
```

Leave that terminal open. After the ready message, run in a second terminal:

```bash
cd ~/Documents/smokeOS
open http://127.0.0.1:8080/
```

This uses a local adaptation of the v1.3.0 macOS script runner. It draws the AWTRIX canvas locally instead of waiting for a remote ESP32. The browser shows AWTRIX’s web UI and **Scripts** editor. A missing voice capability in preview is expected. No microphone, speaker or dial is emulated there. The preview uses loopback ports 8080 and 8766. Only run it on a trusted Mac. Other local processes can see the display while it is running.

1. In the menu bar choose **Ask Smoke**. Type `Name one planet.` and press **Send**. Demo Smoke answers **Neptune.** Look for the reply on the panel and the full answer on the Mac.
2. Click **Dictate**, speak, click **Stop**, review, then **Send**. Grant microphone and speech permissions when prompted. The Mac uses installed whisper.cpp with a local ggml model or Apple on-device Speech. If recognition is unavailable it stops. In the separate Swift **Simulator**, hold Space while speaking and release to submit.
3. Click **Simulate notification** in the demo Ask window. Watch the banner and Smoke’s unread count. Click the Mac notification bar to mark updates read. The separate Swift simulator also offers a local test notification in live mode.
4. For a real question, use **Settings → Slack connection**. Reuse the saved connection or choose **Sign in with Slack** or **Reconnect Slack** if required. Enable **Live Slack** only when ready to send. Each Send goes to the original Smoke through private `#smokeos-test`, except recognized local commands. Use **Check again** after a timeout to read without reposting. No Slack credential belongs on the clock, in a script or in Terminal.
5. Edit the source and reload from the second terminal:

```bash
cd ~/Documents/smokeOS
nano Berry/smokeOS.be
# Save with Control-O, Return, then Control-X.
./Scripts/upload-smokeos.sh
open 'http://127.0.0.1:8080/#/scripts'
```

Edits in the browser affect the running copy only. Copy them back to `Berry/smokeOS.be` before restarting. Startup uploads the file from disk. Check `.awtrix/run/awtrix.log` if a script fails.

### 3. Offline animation tests and shutdown

Press **Control-C** in the preview terminal before changing modes. Run the standalone demo with no Mac app needed:

```bash
cd ~/Documents/smokeOS
./Scripts/run-smokeos-sim.sh --demo
```

In the second terminal, run these one at a time and allow each display to finish:

```bash
cd ~/Documents/smokeOS
./Scripts/smokeos-demo.sh ask
./Scripts/smokeos-demo.sh long
./Scripts/smokeos-demo.sh notify
./Scripts/smokeos-demo.sh clear
./Scripts/smokeos-demo.sh error
./Scripts/smokeos-demo.sh idle
```

**Control-C** stops the preview and relay. Close the browser tab. **Quit smokeOS** in the menu bar stops the Mac app, Wi-Fi listener, Slack polling and renewal until relaunch. Closing the Ask window leaves the app running.

### Optional official Linux simulator

The native preview requires no Docker. For the unmodified [AWTRIX Linux runtime](https://blueforcer.github.io/awtrix-ng/tc002/developers/linux/), install [Docker Desktop for Apple silicon](https://docs.docker.com/desktop/setup/install/mac-install/), open it, finish its first-run prompts and wait for the engine. Stop the native preview first.

```bash
open -a Docker
docker info
cd ~/Documents/smokeOS
SMOKEOS_DOCKER=1 ./Scripts/run-smokeos-sim.sh --mac
```

The first run builds the image. Use the same browser address and reload command. Replace `--mac` with `--demo` for animation tests. Control-C removes the preview container. Quit Docker Desktop from its menu if desired.

## When the TC002 arrives

### 1. Understand recovery before writing

Use only the **TC002** [USB installer instructions](https://blueforcer.github.io/awtrix-ng/tc002/getting-started/tc002/) and [reset and recovery guide](https://blueforcer.github.io/awtrix-ng/tc002/guides/reset-recovery/). The TC001 ESP32 flash commands do not apply.

- For an exact private partition backup before the first install, use the [developer USB backup and verification commands](Firmware/README.md#build-and-recovery-gates). The desktop installer has no full export option. Record the original version and settings before installation. Installation removes the Ulanzi Wi-Fi and cloud login. If restoring the exact original version is essential, stop here.
- To run the Ulanzi app offline for one boot, power off, hold in the dial while powering on and keep holding until the Ulanzi app appears. Restart normally for AWTRIX.
- To remove AWTRIX, **hold the physical reset button for five seconds**. This erases clock data, including Wi-Fi, apps and settings, and restores the stored Ulanzi firmware, possibly an older version. The web UI’s factory reset leaves AWTRIX installed. Back up AWTRIX settings and files in **System → Backup & restore → Download backup** before erasing. Script API keys need to be paired again.

### 2. Install the pinned release

Download the [official ARM64 installer](https://github.com/Blueforcer/awtrix-ng-installer/releases/latest) and [v1.3.0 TC002 installation ZIP](https://github.com/Blueforcer/awtrix-ng/releases/tag/v1.3.0) to a new folder, leaving the ZIP compressed. The checksum below is for the v1.3.0 USB ZIP only.

```bash
mkdir -p ~/Downloads/smokeOS-TC002
cd ~/Downloads/smokeOS-TC002
curl -fLO https://github.com/Blueforcer/awtrix-ng-installer/releases/latest/download/AWTRIX-NG-TC002-Installer-macos-arm64.dmg
curl -fLO https://github.com/Blueforcer/awtrix-ng/releases/download/v1.3.0/usb-awtrix-ng-tc002.zip
echo '8c61d839fc88135aceff51ef13b8f47bbfa068173598524dca4dc2d965a0c420  usb-awtrix-ng-tc002.zip' | shasum -a 256 -c -
open AWTRIX-NG-TC002-Installer-macos-arm64.dmg
```

1. Proceed only if the ZIP check says **OK**. Copy the installer to Applications and launch it. Close other USB utilities. Before connecting, use **Choose firmware ZIP…** and select that ZIP. Confirm **Local firmware** and v1.3.0. An automatic download can select a newer release. The `.awup` file is for updates.
2. Connect one TC002 via a USB-C **data** cable with stable power. Turn it on, or power-cycle it once if already on. Enter **Home Wi-Fi** credentials in the installer. Use a trusted WPA2-Personal network where both devices can reach each other.
3. Click **Install AWTRIX NG**. Keep power and USB connected until verification and restart finish. If interrupted during writing, keep the installer open and clock powered and use **Reconnect & finish installation**. Do not reset during writing.
4. Choose **Open your clock**. If needed, wait for **AP MODE**, join the displayed setup network, open `http://192.168.4.1`, save home Wi-Fi and rejoin it on your Mac. Find the clock IPv4 address at boot, in Status or in your router. Confirm the clock runs 1.3.0.
5. Set a unique login under **System → Web server** before enabling voice or pairing. Keep scripting enabled. Use DHCP reservations for both devices where possible. Neither the setup hotspot nor the clock web UI should be exposed on a public network.

### 3. Pair and upload privately

On the Mac, open smokeOS and leave Live Slack off. Go to **Settings → TC002**, enter the **clock’s** private IPv4 address and click **Enable Wi-Fi**. Allow local network and incoming connections for smokeOS when macOS asks. The status should show port 8767.

In Terminal run the following from home Wi-Fi. Enter the clock IP and the AWTRIX web username at the prompts. If the Wi-Fi device lookup returns nothing, run `networksetup -listallhardwareports` and use the Wi-Fi device’s actual name. The last command asks privately for the AWTRIX web password.

```bash
cd ~/Documents/smokeOS
WIFI_DEVICE="$(networksetup -listallhardwareports | awk '/Hardware Port: Wi-Fi/{getline; print $2}')"
MAC_IP="$(ipconfig getifaddr "$WIFI_DEVICE")"
echo "$MAC_IP"
printf 'Clock IPv4 address > '
read -r CLOCK_IP
printf 'AWTRIX web username > '
read -r CLOCK_USER
./Scripts/upload-smokeos.sh "http://$CLOCK_IP" "$MAC_IP" "$CLOCK_USER"
open "http://$CLOCK_IP/"
```

The helper uploads the same Berry file directly. It substitutes the Mac address in the URL and [AWTRIX secret host allowlist](https://blueforcer.github.io/awtrix-ng/tc002/guides/scripting/network/#api-keys) in transit. No marketplace, credentials in source, or Docker on the clock.

1. Under **Apps**, enable smokeOS and open its gear → **API keys**. On the Mac click **Copy clock key**. Paste into **smokeOS clock key** and save within 60 seconds. This random key is separate from Slack. The Mac stores it in Keychain. Use **Replace key** and pair again if exposed.
2. In the same app settings enable **Speak dial replies** if desired. Check **Audio** for audible volume. [Clock speech](https://blueforcer.github.io/awtrix-ng/tc002/guides/speech/) requires a voice. English is built in on supported firmware. Long spoken answers use a short excerpt to fit the 512-byte limit.
3. Under [**System → Voice assistant → Assistant**](https://blueforcer.github.io/awtrix-ng/tc002/guides/voice/#choose-the-assistant), select **smokeOS**. Leave wake-word detection and Block buttons off. No Home Assistant setup is required.
4. The Mac listens on Wi-Fi for the selected source IP and checks the clock key for both `GET /smokeos/state` and `POST /smokeos/audio`. This is authenticated **plain HTTP**. Someone able to observe the traffic could read the key, audio and replies. Use only a trusted private network. Never port-forward it. Disable the listener in **Settings → TC002** before leaving home. If the Mac IP changes, re-upload and re-pair. If the clock IP changes, apply the new address on the Mac.

### 4. Test the hardware in demo mode first

1. Navigate with left/right to smokeOS. Look for Smoke floating and blinking. Turn and press the knob to check the normal AWTRIX controls. Select should still dismiss banners.
2. From another app, hold the dial about half a second. Speak “Name one planet” when the blue listening bar appears. Stop speaking. The [assistant trigger](https://blueforcer.github.io/awtrix-ng/tc002/guides/voice-scripts/) starts recording. A one-second pause ends it, with a 20-second maximum. The default hold does not pass a release event to the assistant.
3. Watch the meter move, check the transcript on the Mac, then look for **Neptune** and listen for the clock voice. A silent trial should show **NO SPEECH**. Only knob-triggered answers are spoken on the clock. The Mac’s **Speak answers** toggle is independent.
4. In the Mac app, simulate a notification with the clock showing a different app. Check the banner, the jumping unread count on smokeOS and clearing on the Mac. To test long pages with smokeOS visible, run `./dist/smoke display "One two three four five six seven eight nine ten eleven twelve thirteen fourteen."` from the project. Check two lines, 1.5 s steps and return to the face. Very long replies end with **SEE MAC**.
5. If you see **CHECK MAC**, check both IPs, the web login, pairing, firewall and Wi-Fi isolation. **CHECK KEY** means pair again. **MAC BUSY** means a question is in progress or the same audio was already submitted. Check Speech Recognition permission for **VOICE ERROR**. After a connection failure inspect the Mac before repeating a question. No automatic resend.
6. Once satisfied, enable Live Slack and deliberately ask one question. Only the transcript goes to Smoke. The recording is a temporary 16 kHz mono PCM WAV, removed after local transcription. The clock cannot launch Mac apps or issue shell commands. Replies and updates are display content only.

### Two computers on stock AWTRIX

For trusted home Wi-Fi only, the same script can choose a Mac or a Windows PC between questions. The Mac-only instructions above remain valid. This mode needs no custom firmware. The AWTRIX preview tested the switching logic with mock hosts. The physical TC002 and Windows firewall still need a home test.

1. Use the latest builds on both computers in demo. On the Mac enable the TC002 Wi-Fi listener as above. On Windows open Settings → **TC002 on home Wi-Fi**, enter the clock IP and choose **Enable home link**. Use the PC address displayed there, including when it uses Ethernet. Reserve all three IPv4 addresses in the router.
2. To upload the two-host script directly, run these commands on the Mac. The last command prompts privately for the clock web password.

```bash
cd ~/Documents/smokeOS
WIFI_DEVICE="$(networksetup -listallhardwareports | awk '/Hardware Port: Wi-Fi/{getline; print $2}')"
MAC_IP="$(ipconfig getifaddr "$WIFI_DEVICE")"
printf 'Clock IPv4 address > '
read -r CLOCK_IP
printf 'PC IPv4 address > '
read -r PC_IP
printf 'AWTRIX web username > '
read -r CLOCK_USER
./Scripts/upload-smokeos.sh "http://$CLOCK_IP" "$MAC_IP" "$CLOCK_USER" "$PC_IP"
```

3. In **Apps → smokeOS → API keys** save the Mac key under **smokeOS clock key** and the PC key under **Windows clock key**. Each is restricted to its own host. Leave **Bluetooth** and **Send home dial questions to Smoke** off. Select smokeOS under **System → Voice assistant**.
4. Test the Mac first. Disable its listener and wait for a successful PC poll before the next dial hold. Re-enable the Mac and verify that the PC stays active. Disable the PC and verify the next question goes to the Mac. With neither host available, wait for the next failed poll and expect **NO HOST**. An interrupted upload is never repeated. Check the original host or Slack before repeating an uncertain question.
5. When ready, sign in independently and verify channel access on both computers. Switch each app to live mode, re-enable the Windows home link and enable **Send home dial questions to Smoke** on the clock. Only a matching host may accept a new turn. The active host determines the unread count. Reading a notification clears it locally. Switching hosts establishes a fresh notification baseline so old updates do not chirp again.
6. Turn off both Wi-Fi listeners before leaving home. PC home mode stops on exit, network address change, sleep or demo/live change. To use only Windows, follow the [standalone script steps](Windows/README.md#stock-tc002-on-trusted-home-wi-fi).

## Away from home and UCF

Home Wi-Fi is the initial setup and hardware test path. **Away from home, use either desktop app with the home links off.** It needs internet for live Smoke. Use the full clock connection only on an approved private network.

- **Bluetooth** uses the [experimental firmware and pairing guide](Firmware/README.md). The [stock voice module](https://blueforcer.github.io/awtrix-ng/tc002/guides/voice-scripts/) exposes an opaque recording. The private extension transfers its WAV to one paired host using [Berry BLE](https://blueforcer.github.io/awtrix-ng/tc002/guides/ble/). Leave both Bluetooth toggles off on stock firmware. The source passed simulated transfers. Real radio and offline startup tests are pending.
- **UCF_WPA2 follow-up.** Track [AWTRIX #156](https://github.com/Blueforcer/awtrix-ng/issues/156). v1.3.0’s [Wi-Fi build](https://github.com/Blueforcer/awtrix-ng/blob/v1.3.0/docs/developers/tc002/wpa-supplicant.md) omits EAP. Joining would require firmware with enterprise authentication, secure credential provisioning and server certificate verification. A Berry edit cannot add that. Confirm network eligibility and peer reachability with UCF IT first. Even successful sign-in may leave clients isolated. Require encrypted transport before considering a shared network.
- [UCF ResNet restrictions](https://it.ucf.edu/services/resnet/) prohibit personal hotspots, access points and externally accessible web services. Keep the clock listener off there. Do not use a private router to bypass these restrictions.
