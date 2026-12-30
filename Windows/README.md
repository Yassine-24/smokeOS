# smokeOS for Windows 11 x64

This unsigned preview runs on your Ryzen PC. Keep the whole extracted folder together. The .NET runtime, local English speech model and CPU libraries are included. No Docker, Apple tools or GPU driver setup is required.

1. Copy **smokeOS-Windows-x64.zip** to your PC. Right-click → **Extract All** to a permanent folder, then open **smokeOS.exe**. If Windows blocks it, verify its source and checksum before proceeding. Keep Windows security enabled.
2. In **Offline demo**, type a question and choose **Try demo** for a sample reply. Press **Test notification** twice. Look for Smoke’s envelope, the chirp and **2 NEW**. Open the inbox and choose **Mark all read**.
3. Choose **Dictate**, speak into the PC mic and choose **Stop recording**. Review the draft. Up to 60 seconds of audio stay in memory. Only confirmed text goes to Slack. Enable desktop microphone access under **Settings → Privacy & security → Microphone**. If speech fails, check the extracted files and the [Microsoft Visual C++ x64 runtime](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist).
4. Open the sliders at top right. Set **Chirp on new updates**, **Reduce motion**, or **Start in tray at sign-in**. Choose **Check Bluetooth** to check the PC adapter for BLE central support. This does not pair the clock.
5. To talk to your existing Smoke, choose **Sign in to Slack** with your usual account. The browser returns to localhost port 8765. Choose **Use live Slack**. New questions require a confirmation and go to private #smokeos-test. If delivery is uncertain, use **Check for reply** in the same session. Never resend just to check. Slack replies are display-only.
6. Close the window to keep it in the tray. Click the tray icon to reopen. Right-click → **Quit** to exit. Every launch starts in demo. To remove the app, disable startup, choose **Forget sign-in**, quit and delete the folder.

The PC uses its own rotating [Slack sign-in](https://docs.slack.dev/authentication/using-pkce/), protected by Windows DPAPI under your user account. The Mac keeps its Keychain entry. Live mode polls for updates and renews access. Forgetting the PC sign-in removes its local copy. Pending checks and the inbox are in memory.

## What still needs the PC or clock

The Windows interface, microphone, speaker, startup, DPAPI, live sign-in and coexistence with the Mac still need a Windows test. The same interruption cases run offline in Swift and C#. Automatic failover and clock microphone transport over Bluetooth still require firmware and real links. Keep using the Mac path at home. The PC preview has no inbound clock or command server.

## Rebuild from the repository on macOS

Install the .NET 10 SDK and use the following from the repository root.

```sh
dotnet run --project Windows/Tests/SlackTests.csproj
./Scripts/build-windows.sh
```

The build uses [Whisper.net](https://github.com/sandrohanea/whisper.net) and the [whisper.cpp tiny.en model](https://huggingface.co/ggerganov/whisper.cpp). The model checksum is verified at packaging and transcription. Regenerate the preview artwork with `python3 Scripts/windows-art.py` after editing the Berry sprite or Swift compact font.
