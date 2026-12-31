# smokeOS

smokeOS connects a 52×16 Ulanzi TC002 to the existing Smoke assistant via the Mac menu-bar app or Windows tray app and private Slack channel. The [assistant](Berry/smokeOS.be) and standalone [smokeOS Busy Clock](Berry/BusyClock.be) are separate Berry scripts. Start with the **[Mac preview and TC002 setup guide](SETUP.md)** for the browser editor, microphone, pairing, recovery, and campus limitations.

The Docker-free preview runs AWTRIX NG v1.3.0’s Berry engine and web UI using an adapted macOS script runner. The official Linux simulator is optional. The separate Swift simulator retains its own controls. No physical TC002 verification yet.

## Windows 11 preview and Smoke’s display

The [Windows 11 x64 tray app](Windows/README.md) includes offline English dictation, a WAV test, 52×16 preview, notifications, optional automatic startup, independent Slack sign-in and a no-post access check. Extract the entire ZIP, then run `smokeOS.exe`. Demo is the default.

[Stock AWTRIX at home](SETUP.md#two-computers-on-stock-awtrix) can choose either computer for a new question. Each host has a separate clock key. Windows can also export a standalone PC script. The home listener is opt-in and uses plain HTTP on a trusted LAN. Keep it off at UCF.

[Experimental Bluetooth setup](Firmware/README.md) connects either desktop to a custom AWTRIX NG v1.3.0 build. The Mac, PC and clock code exchanged test packets locally. Physical Bluetooth, the Windows GUI, independent live renewals and a TC002 firmware image still need verification. Keep the stock home setup for first use.

Smoke bobs, follows a puff, watches a sparkle, dozes and bounces to a beat. An envelope opens before **1 NEW**, **2 NEW** or **9+ NEW** appears. The [AWTRIX drawing loop](https://blueforcer.github.io/awtrix-ng/tc002/guides/scripting/) uses elapsed time for animation. Toggle **Animate Smoke** and **Chirp on new updates** in the script configuration. The [sound API](https://blueforcer.github.io/awtrix-ng/tc002/guides/scripting/sound/) must report RTTTL support for the clock chirp. The desktop apps synthesize a short rising sound independently.

## smokeOS Busy Clock for AWTRIX NG v1.3.0

The [52×16 timer](Berry/BusyClock.be) runs entirely on the clock. It needs no Mac, voice module or Slack connection.

**Preview on an Apple silicon Mac.** Install the [Mac preview prerequisites](SETUP.md#1-build-and-open-smokeos) and run the following commands.

```bash
cd ~/Documents/smokeOS
./Scripts/preview-busy-clock.sh
```

Open [the local preview](http://127.0.0.1:18084/) and watch the dashboard. A temporary copy simulates button taps and uses eight seconds of work and five seconds of rest. Control-C stops it. The assistant preview on port 8080 and the file on disk stay unchanged.

**Install on the TC002.** Copy the script with `pbcopy < Berry/BusyClock.be` from the project directory. In AWTRIX **Scripts**, create `BusyClock`, paste and save. In **Apps**, enable it and choose **Show**. Leave smokeOS selected under **System → Voice assistant**.

- Tap **Select** (middle button) to start, pause or resume. **BUSY** runs for 25 minutes. After the two-second check mark, **REST** waits for a tap to begin five minutes of rest. Tap during a check mark to skip to the next ready screen.
- The timer keeps counting when you switch apps. Disable automatic rotation if you want it to stay visible. Reloading the script, disabling it or restarting the clock resets the timer.
- With the default controls, holding the dial still invokes Smoke. Select taps on this timer replace dismiss and double-press actions. To match the Swift simulator, enable **Use dial instead of Select** in the app settings. [AWTRIX gives the whole press to the script](https://blueforcer.github.io/awtrix-ng/tc002/guides/scripting/time-buttons-sensors/#the-knob), so in dial mode switch to another app before holding the dial for Smoke. A hold here leaves the timer unchanged.

## Phase 1 summary

Phase 1 proved a terminal Slack bridge:

- Slack app: **Smoke Bridge Probe**
- Official OAuth user token with only `chat:write` and `groups:history`
- One new top-level message to private channel `#smokeos-test` (`C0D0BLGA8QH`)
- Message format: mention Smoke `<@U0D09EK1C4S>`, the question, and `End your reply with DONE <fresh 8 hex chars>`
- Smoke replies in a new thread under that message, and sometimes in the main channel
- Reads use `conversations.replies` with `ts` equal to the sent message, plus `conversations.history` as a fallback
- Only a newer message authored by Smoke `U0D09EK1C4S` that contains the exact fresh marker is accepted
- Own echoes, old messages, unrelated messages, and duplicates are ignored
- Smoke is never filtered out just because the message has bot metadata
- Slack reads can lag, so the client keeps checking until timeout and can check again without resending
- Messages are never automatically resent, including after uncertain sends, sleep, or reconnect
- This works because Smoke's own automation replies when pinged. DMs did not get replies in recent tests, so this app does not use DMs
- The Phase 1 credential lives at `~/.config/smokeos/slack-user-token.json`

Verified live checks on 2026-12-26 returned answers such as `Neptune. DONE e79af872` and the internship list, with round trips around 17–20 seconds.

The old Phase 1 terminal helpers were removed. Use **Sign in with Slack** in smokeOS Settings.

## Mac features

- Native Swift / SwiftUI menu-bar app
- Demo / offline mode by default, so nothing is sent until live Slack is explicitly enabled
- Typed questions, click-to-toggle Mac dictation and hold-to-talk on the Swift simulator
- Full answers with the completion marker removed, plus latency and clear errors
- Pixel-accurate 52×16 TC002 simulator with an AWTRIX NG clock, status screen, custom app switcher, Hub-inspired sample apps, animated Smoke face, scrolling or paging, knob, buttons, keyboard, and disconnect/reconnect
- Local commands such as timers that never contact Smoke
- Narrow `smoke` CLI over a current-user Unix socket
- Keychain storage, explicit import of the Phase 1 file, and native Slack PKCE sign-in
- Official Slack token refresh

Smoke is not replaced with a separate OpenAI API assistant. There is no email transport, no ChatGPT Work, no browser automation, and no private ChatGPT endpoints.

## Requirements

- macOS 14 or later. Developed for macOS 27.2.1 on Apple silicon
- Xcode and Swift 6.4.4
- Optional: whisper.cpp (`whisper-cli`) plus a local ggml model. If those are missing, hold-to-talk uses Apple on-device Speech only

## Build and run

From this folder on the Mac:

```bash
chmod +x Scripts/*.sh
./Scripts/test.sh
./Scripts/build-app.sh
open "dist/smokeOS.app"
```

Debug launch:

```bash
./Scripts/run.sh
```

Install the CLI for the current user:

```bash
./Scripts/install-cli.sh
smoke status
smoke face happy
smoke display "READY"
smoke speak "Timer finished"
smoke timer 25
smoke notify "Stand up"
```

The menu-bar app must be running before the CLI can talk to it. The built app is `dist/smokeOS.app`. Settings, approved apps, notifications, and the Slack credential stay in the existing locations: `~/Library/Application Support/smokeOS/`, the Keychain service `app.smokeos.smokeOS.slack`, and bundle identifier `app.smokeos.smokeOS`. Local IPC uses a current-user Unix socket at `~/Library/Application Support/smokeOS/ipc.sock`. If that path would exceed the macOS `sun_path` limit, both the app and CLI fall back to `/tmp/smokeos-<uid>/ipc.sock`. On first launch after this rebrand, smokeOS moves data from the legacy `SmokeBridge` Application Support folder and Keychain service automatically.

On the first launch of this update, smokeOS enables Launch at login once. You can turn it off later in Settings, and that choice is kept.

## First-run setup

1. Launch **smokeOS** from `dist/smokeOS.app`. It starts in demo / offline mode and opens the Ask window.
2. Type a question or click **Dictate**, then send. Try `Name one planet.` or `timer 25`. Demo mode sends nothing to Slack.
3. When you want the real Smoke, open Settings → **Slack connection** and choose **Sign in with Slack**. If a credential is already saved, **Reconnect Slack** stays available. Credential import and export stay under Advanced.
4. Then turn on **Live Slack**.

The OAuth callback listens only on `http://localhost:8765/oauth/callback` during sign-in. Tokens are stored in the macOS Keychain. The app never asks you to paste a token into chat, and it never logs tokens.

### Rotating tokens and the Phase 1 file

The Slack user token rotates about every 12 hours. Refreshing issues a new refresh token and revokes the previous one after a short grace period. PKCE refresh tokens expire after 30 days, so smokeOS also renews at least weekly while the menu-bar app is running.

- smokeOS refreshes shortly before expiry whenever it contacts Slack, including after sleep or reopening
- Imported or migrated Keychain credentials often omit `obtained_at`. Those credentials are treated as needing renewal, including recovery of an already expired access token on first launch of this update if the refresh token is still valid
- If Slack returns `token_expired`, smokeOS renews with the saved refresh token and retries that request once. Other send failures, timeouts, sleep, and reconnects still do not resend
- New access and refresh tokens are saved in the Keychain. Concurrent refreshes are serialized, and a refresh does not overwrite a newer sign-in or import
- Temporary network failures back off and retry automatically. If the refresh token is expired or revoked, smokeOS shows one notification and Settings → Slack connection shows **Reconnect Slack**
- Import copies the Phase 1 file into Keychain and **does not** modify or delete `~/.config/smokeos/slack-user-token.json`
- If smokeOS later refreshes, the Keychain copy is updated and the Phase 1 file is left unchanged
- After that refresh, the Python script's file copy may be stale
- Use **Export Keychain credential to the Phase 1 file** only when you explicitly want the Python script to use the new tokens
- Do not refresh in both places independently

PKCE refresh uses official `oauth.v2.access` with `grant_type=refresh_token` and `client_id`. No client secret is stored in this app. The `smoke` CLI talks to the running menu-bar app and does not refresh Slack tokens itself.

## Slack behavior preserved from Phase 1

Live mode posts one root message:

```text
<@U0D09EK1C4S> <question> End your reply with DONE <8 hex chars>
```

The concise-answer preference is saved in Smoke itself: through Slack, Smoke uses short, simple words and does not expand when a shorter answer works, while keeping its usual personality elsewhere. smokeOS does not repeat that instruction in each message. The mention, question, `#smokeos-test` destination, and unique `DONE` marker stay on every outgoing ask so replies can still be matched.

While waiting for an answer, it polls `conversations.replies` and `conversations.history`. Rate limits honor `Retry-After`. If the wait times out, use **Check again**. That reads Slack again and does not send another message.

In live mode, while the Mac app is running, it also checks `#smokeos-test` for new unsolicited updates from Smoke. Those updates do not need a DONE marker. Any Smoke message containing `DONE` and 8 hex characters is treated as a question reply, including replies to the Python bridge and other test questions in the same channel. The first time notifications are enabled, smokeOS starts from the current time so old history does not flood the window. A short lookback still covers Slack read lag, and messages at or before that start time are ignored. Later launches catch up from the saved cursor. Slack messages are displayed only and never executed.

If a send result is uncertain, after sleep, or after a network change, smokeOS does not resend.

Slack replies are display text only. The app never executes commands from Slack messages.

## Voice

In the Mac window, click **Dictate** once to start recording and click again to stop. An elapsed timer appears while recording. Escape cancels. The simulator dial, Space in the simulator window, stay hold-to-talk, with release to stop. On the TC002, AWTRIX starts the assistant on a dial hold and stops recording after silence. The two input methods do not start or stop each other. Recording stops automatically at 60 seconds.

1. If `whisper-cli` / `whisper-cpp` and a local ggml model are installed, recognition runs locally with whisper.cpp
2. Otherwise Apple Speech is used with `requiresOnDeviceRecognition = true`
3. If on-device recognition is unavailable, voice fails closed. Cloud speech recognition is never used

Optional answer playback uses the Mac speaker.

## Local commands

These stay on the Mac:

- `timer 25`
- `cancel timer`
- `timer status`
- `sleep` / `wake`
- `focus` / `focus off`
- `stop speaking`
- `status`
- `help`
- `open Safari`, `launch Notes`, `can you open Safari?`, `open Safari please`

App launch is local. smokeOS opens only an approved application bundle through NSWorkspace and brings it to the foreground. It does not use a shell, and it does not open URLs or file paths from the command. Typed questions, Mac dictation, and dial hold-to-talk all use the same routing.

Settings → Apps keeps the approved-app list, with each app’s icon and name. You can add an installed `.app` and remove apps. On first launch, smokeOS seeds Safari, Notes, Calendar, Music, Mail, Messages, Finder, and System Settings when those apps are installed. Aliases include Chrome for Google Chrome and VS Code for Visual Studio Code.

A direct command is `open`, `launch`, or `start` followed by an app name, with optional polite words such as `can you` or `please`. If the app is installed but not approved, missing, or ambiguous, the app shows a short message and does not launch it. Questions that merely mention opening an app, such as `Like if i ask you to open an app what would handle that`, still go to Smoke. `open a new topic` also goes to Smoke. Incoming Slack messages, Smoke replies, and notifications never launch apps.

A successful launch shows `Opened Safari.` in the window and on the 52×16 display.

## Simulator controls

The simulator starts on the AWTRIX clock and does not rotate apps automatically. App switching uses a custom carousel on top of AWTRIX. AWTRIX NG's built-in menu cannot be redesigned this way. Open the simulator from the main window with **Simulator**. The main window stays free of those debugging controls. The guide under the controls updates for the current screen.

Hold center for half a second in any app to open the switcher. It shows one app at a time, with an icon and name, and slides when you browse. The order is smokeOS, clock, status, Busy Clock, Timer, Up Next, Spectrum, and Aquarium. smokeOS shows an unread count when updates are waiting, Timer shows the remaining time while it is running or paused, and Up Next is marked SAMPLE. Holding center in the switcher goes back to the app you came from. App state is kept when you switch.

The same controls work in every app:

| Control | Action |
| --- | --- |
| Hold dial, then release | Talk to Smoke, then send only if something was recorded. Space does the same, and does nothing while the display is off. |
| Hold center | Open the app switcher, or go back if it is already open. |
| Left or right | Volume down or up by 5 percent. |
| Hold left or right | Brightness down or up by 5 percent. |
| Turn the dial | Change the current app's main content. |
| Press the dial | Do the current app's main action. |
| Center | Go back one step. On an app's main screen, open smokeOS notifications. Center again returns to the app you were using. |
| Center while a banner is showing | Dismiss the banner. |

| App | Turn the dial | Press the dial |
| --- | --- | --- |
| Clock | Cycle the clock face, the large clock, and status. | Turn the display off. Any button press turns it back on. |
| Status | Return to the clock faces. | Return to the clock. |
| Switcher | Browse apps. The list wraps around. | Open the selected app. A second press right after opening is ignored. |
| smokeOS | Browse answers, or notifications while they are open. | Show the latest answer, or open the selected notification. |
| smokeOS notifications | Turn past the last update to reach ALL READ. | On ALL READ, mark every unread notification read. History stays available. |
| Busy Clock | No content change. | Start, pause, or resume the interval. Work is 25 minutes, then rest is 5 minutes. |
| Timer | Set the minutes. While paused, change the remaining countdown and keep it paused. | Start, pause, or clear DONE. |
| Up Next | Step through eight sample events. | Preview upcoming, imminent, in-progress, and maybe states. |
| Spectrum | Change the visual style. | Pause or resume the simulated music. |
| Aquarium | Change the biome. | Feed the fish. |

Busy Clock follows a 25-minute work interval and a 5-minute rest. Before an interval starts, a gray outlined BUSY or REST label sits beside a green play mark and START. During work, a red panel shows BUSY with the remaining time, LEFT, and a progress bar. During rest, REST is green on a dark green panel. When an interval ends, a check mark and the interval name fill the screen, then the next interval waits for the dial. The countdown keeps running if you leave the app. Local `focus` and `focus off` commands are unchanged.

A Smoke notification that arrives while another app is showing appears briefly over that app. It stays unread and does not switch apps. Recording is not interrupted. The first short press while smokeOS is asleep only wakes the display.

## Hub sample apps

These simulator apps are original recreations inspired by AWTRIX Hub designs. No Hub script code or assets are copied. Hub script source requires sign-in, and the Hub terms do not grant a right to republish someone else's script. Each app is credited to its Hub author and page.

| Simulator app | Inspired by | Author | Hub page | Sample data |
| --- | --- | --- | --- | --- |
| Up Next | Google UpNext | floodedcodeboy | https://awtrix.de/script/b6hagOVekVq7 | Eight labeled sample events. No Google Calendar connection. |
| Spectrum | Spectrum Visualization | Blueforcer | https://awtrix.de/script/9AZhB3aASWVr | Simulated music levels. The original needs an I2S DAC. |
| Aquarium | Pixel Aquarium | Galadril | https://awtrix.de/script/OlcCJsf8ARNX | Offline scene. |

Up Next shows a calendar page on the left and the event name with big digits on the right. Start time and time-to-go alternate, the countdown turns amber when the event is close, the calendar page empties over the last 10 minutes, and an event in progress shows green time left. Maybe events are grey with a question mark. Press the dial to preview those states. Nothing is read from or published to a calendar.

Keyboard: hold Space to talk, Return for the knob press, arrow keys to rotate, C for center, − and + for left and right, and D to disconnect. Volume and brightness are saved in settings.

A local test notification can be added from the simulator in demo or live mode. It is labeled as a local test and is never sent to Slack.

- Pixel canvas is exactly 52×16
- The same Smoke sprite is used for idle, listening, notifications, and jumping: a fluffy cloud, oval eyes, and coral headphones
- Idle Smoke floats gently, blinks, and shows a small music note unless Reduce Motion or sleep is on
- Replies use a proportional pixel font, wrap into two static lines whenever they fit, and spread short lines across the panel
- If a reply does not fit, the panel pauses, advances two lines at a time, pauses at the end, then returns to the face
- Unread Smoke updates move that same character to the left, jump it without clipping, and show `1 NEW` / `2 NEW` beside it
- The Mac window always shows the complete answer
- Disconnect / reconnect is simulated in software
- The main window shows a compact live 52×16 display so Smoke can jump and show unread updates

## Device interface

`SmokeDevice` is the hardware boundary for a later BLE phase. The simulator implements it. `BLESmokeDevice` is a stub that reports `notImplemented`. The physical TC002 uses a separate Wi-Fi path in ClockServer and Berry/smokeOS.be.

### Cross-platform checks

Run `./Scripts/test-clock-link.sh` with .NET 10, Xcode tools and Homebrew OpenSSL 3. It tests both directions, interrupted audio transfers, stale replies, Windows loopback and inbox recovery. After building the Mac preview, run `python3 Scripts/test-home-switch.py` to exercise the actual 52×16 Berry script against two local test servers. Neither command needs a Slack login or sends live messages.

### UCF handoff simulation

Run this offline on the Mac. No Windows PC, clock, Bluetooth pairing, Slack login or running app is required.

```bash
cd ~/Documents/smokeOS
swift test --filter ClockHandoffTests
```

[ClockHandoff](Sources/SmokeOSCore/ClockHandoff.swift) models one clock and two competing computers in memory. The [tests](Tests/SmokeOSCoreTests/ClockHandoffTests.swift) use mock Slack and a short synthetic WAV with a fixed transcript. [Windows tests](Windows/Tests/HandoffTests.cs) replay the shared interruption cases. BLE transport, real Windows sign-in checks and persistence across clock restarts remain open.

[Shared examples](Tests/Fixtures/HandoffCases.json) for both companions use these rules.

- Read the readiness snapshots in order. A local host can handle demo turns. Live turns require an online host. Keep the current eligible host, prefer the Mac on a tie and assign a fresh link ID on reconnect.
- Decode the base64 WAV. Each chunk indexes its bytes by offset and length. The next offset acknowledges contiguous data. Only one complete, valid file can reach transcription.
- Each new question gets a UUID. In the permission cases, former and current refer to the IDs from before and after reconnecting. The clock records the DONE marker before granting one send to the active link.
- Repeat each disconnect in both directions. Before permission, discard partial work and ask again. After permission, only look up the original post and its reply. A lost grant can leave zero posts. Abandoning the turn never resends it.
- Replay the notification timestamp on both links. Only one banner should appear. The model keeps the last 64 displayed IDs in memory. Replies and updates are display content only.

## Tests

```bash
swift test
```

Coverage includes reply matching, bot-metadata replies, duplicates, timeouts, late check-again without resend, local commands, approved app launch with a mock launcher, CLI validation, PKCE, credential parsing, Slack token refresh with mocked Slack responses, `token_expired` retry, concurrent refresh coordination, demo-mode posting, outbound messages without a repeated concise-answer instruction, two-line reply layout, paged scrolling, dictation/dial isolation, unsolicited Smoke updates, simulator rendering, AWTRIX app switching, the custom app switcher, shared controls, Hub sample apps, and context-specific controls.

## Notifications

When Smoke posts an unsolicited update in `#smokeos-test`, the Smoke character jumps and the main window shows a notification bar such as `1 notification` or `2 notifications`. The compact 52×16 display in that window shows `1 NEW` or `2 NEW`. Click the bar to read the full updates and mark them read. **Clear** dismisses them. Demo mode can simulate a notification without sending anything to Slack.

## Smoke icon

The app icon, menu bar, main window, and simulator face use the Codex Smoke character: a white cloud with black oval eyes and orange headphones. Replace `Resources/SmokeIcon/smoke-icon.png` and run `python3 Scripts/refresh-icons.py` to update every size. See `Resources/SmokeIcon/README.md`.

## Project layout

```text
Package.swift
Sources/SmokeOSCore/     portable logic, matcher, simulator, CLI protocol
Sources/SmokeOSMac/      menu-bar app, Keychain, speech, OAuth
Sources/smoke/           local CLI
Tests/SmokeOSCoreTests/
Scripts/build-app.sh
Berry/smokeOS.be           AWTRIX NG Berry assistant
Scripts/run-smokeos-sim.sh native AWTRIX preview or Linux simulator
docs/                      Original plan and validation notes (kept locally, not published)
```

## AWTRIX NG Berry assistant

See [SETUP.md](SETUP.md) for commands and the firmware checklist. In connected mode the preview reads only the current user's panel snapshot through the existing Unix socket. The real clock uses a separate, opt-in Wi-Fi listener. The panel shows replies once per sequence, two lines per page, at 1.5-second intervals. The full answer remains on the Mac.
