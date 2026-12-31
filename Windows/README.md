# smokeOS for Windows 11 x64

This unsigned 0.4.0-preview.3 build targets your Ryzen PC. Keep the whole extracted folder together. The .NET runtime, local English speech model and CPU libraries are included. No Docker, Apple tools or GPU driver setup is required.

1. Copy **smokeOS-Windows-x64.zip** to your PC. Right-click → **Extract All** to a permanent folder, then open **smokeOS.exe**. If Windows blocks it, verify its source and checksum before proceeding. Keep Windows security enabled.
2. In **Offline demo**, type a question and choose **Try demo** for a sample reply. Press **Test notification** twice. Look for Smoke’s envelope, the chirp and **2 NEW**. Open the inbox and choose **Mark all read**.
3. Choose **Dictate**, speak into the PC mic and choose **Stop recording**. Review the draft. Up to 60 seconds of audio stay in memory. PC drafts need confirmation before sending. Enable desktop microphone access under **Settings → Privacy & security → Microphone**. If speech fails, check the extracted files and the [Microsoft Visual C++ x64 runtime](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist).
4. Open the sliders at top right. Set **Chirp on new updates**, **Reduce motion**, or **Start in tray at sign-in**. Choose **Check Bluetooth** to check the PC adapter for BLE central support. Choose **Try a WAV file** for a local draft from a standard 44-byte-header, mono 16 kHz PCM16 WAV (0.5 to 20 seconds).
5. To talk to your existing Smoke, choose **Sign in to Slack** with your usual account. The browser returns to localhost port 8765. Choose **Check Slack access** to verify the account, team and channel without posting. Then choose **Use live Slack**. Questions typed or dictated on the PC require a confirmation and go to private #smokeos-test. If delivery is uncertain, use **Check for reply**, including after reopening in live mode. Never resend just to check. Slack replies are display-only.
6. Close the window to keep it in the tray. Click the tray icon to reopen. Right-click → **Quit** to exit. Startup defaults to demo. **Resume live Slack at sign-in** opts into live mode at subsequent launches. Returning to demo clears that preference. To remove the app, disable startup, choose **Forget sign-in**, quit and delete the folder.

The PC uses its own rotating [Slack sign-in](https://docs.slack.dev/authentication/using-pkce/), protected by Windows DPAPI under your user account. The Mac keeps its Keychain entry. While signed in, smokeOS maintains the credential even in demo. Live mode polls for updates. Forgetting the PC sign-in removes its local copy. The PC protects the last 100 unread live updates, last polling position and one desktop reply check in a separate DPAPI file. These survive restarts. Audio and the original question are excluded. Forgetting the Slack sign-in clears the protected inbox too. Demo updates stay in memory. Each computer has its own read state.

## Stock TC002 on trusted home Wi-Fi

1. Start in demo. Under **TC002 on home Wi-Fi**, enter the clock’s IPv4 address and choose **Enable home link**. Use Wi-Fi or Ethernet on the same private subnet. If Windows asks, allow only your trusted private network. Never enable this on campus. HTTP exposes the clock key and content to anyone who can observe traffic.
2. For PC only, click **Save PC clock script**, then upload the generated `smokeOS.be` as **smokeOS** in the clock’s Scripts editor. For both computers use the [two-host upload](https://github.com/Yassine-24/smokeOS/blob/main/SETUP.md#two-computers-on-stock-awtrix) instead. Each script contains addresses only.
3. Choose **Copy clock key** and paste it into **Apps → smokeOS → API keys → Windows clock key** within one minute. Select smokeOS as the voice assistant. Keep Bluetooth and **Send home dial questions to Smoke** off. Hold the dial and speak. Expect **DEMO. I HEARD** and your transcript. Try a notification.
4. For live use, confirm Slack access first, choose **Use live Slack**, enable the home link again, and turn on **Send home dial questions to Smoke** on the clock. Live dial questions send directly. The home listener shuts down on mode change, sleep, network address change or exit. Re-enable it manually at home. Enable Bluetooth separately for automatic reconnection on custom firmware.
5. After **CHECK HOST**, inspect Slack before asking again. Clock audio never transfers to a second computer during a Wi-Fi turn. **Forget home key** stops the listener and removes its separate DPAPI key.

## TC002 Bluetooth

This is experimental. It requires the custom smokeOS firmware described in [the clock guide](https://github.com/Yassine-24/smokeOS/blob/main/Firmware/README.md). Stock AWTRIX 1.3.0 cannot send microphone audio over this link. No pairing secret is in this ZIP.

1. In settings, choose **Import pairing file** and select your private `windows.smokepair` from USB. Enable **Connect automatically over Bluetooth**. Allow Bluetooth pairing when Windows prompts. The local key is protected by DPAPI. Use **Forget clock** to remove it.
2. Leave the clock and both computers in demo. Wait for connected or standby, hold the dial and speak. Expect a local transcription. Try a notification. Let the Mac sleep and check the PC takes over. Wake the Mac and check the PC stays active.
3. Verify both independent Slack sign-ins and channel reads first. To use Smoke, enable live Slack on each desktop and the live dial setting on the clock. **Holding the dial in this mode sends the spoken question directly to Smoke.** Choose startup and resume options if desired. Keep at least one host awake with smokeOS running and internet for Slack.
4. If the clock says **ASK AGAIN**, the recording was interrupted before permission to send. **CHECK HOST** means delivery may be uncertain. Check the private channel before asking again. If both machines are asleep the clock shows **NO HOST**.

## What still needs the PC or clock

The Windows interface, microphone, speaker, startup, DPAPI, live sign-in and coexistence with the Mac still need a Windows test. The same interruption cases run offline in Swift and C#. The encrypted handoff ran with a simulated clock. Bluetooth throughput, pairing, sleep and real dial audio still need testing. The opt-in home listener was checked on loopback. Test the Windows firewall, stock clock upload and both hosts on your own LAN. Only authenticated state reads and audio uploads are accepted.

## Rebuild from the repository on macOS

Install the .NET 10 SDK and use the following from the repository root.

```sh
dotnet run --project Windows/Tests/SlackTests.csproj
# Also test the clock exchange with Swift, C++ and Homebrew OpenSSL 3
./Scripts/test-clock-link.sh
./Scripts/build-windows.sh
```

The build uses [Whisper.net](https://github.com/sandrohanea/whisper.net) and the [whisper.cpp tiny.en model](https://huggingface.co/ggerganov/whisper.cpp). The model checksum is verified at packaging and transcription. Regenerate the preview artwork with `python3 Scripts/windows-art.py` after editing the Berry sprite or Swift compact font.
