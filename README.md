# smokeOS Phase 2

smokeOS is a lightweight native macOS menu-bar companion. It keeps the verified Phase 1 Slack route to the existing ChatGPT personal Dot named Smoke, and it adds a 52×16 simulator for the Ulanzi TC002 Pixbar Smart Pixel Clock II. The character stays named Smoke.

The physical TC002 is not required. Phase 2 does not implement firmware, Bluetooth, or dashboard integrations. Voice uses the Mac microphone. The simulator does not assume the clock has a microphone or speaker.

The Berry port of the smokeOS assistant lives in `Berry/smokeOS.be`. It runs on the official AWTRIX NG v1.3.0 Linux runtime at 52×16. The existing Mac app and its Swift simulator stay in place. Busy Clock, Timer, Aquarium, and the other sample apps are not part of this Berry port.

## Phase 1 summary

Phase 1 proved a terminal Slack bridge:

- Slack app: **Smoke Bridge Probe**
- Official OAuth user token with only `chat:write` and `groups:history`
- One new top-level message to private channel `#smokeos-test` (`C0D0BLGA8QH`)
- Message format: mention Smoke `<@U0D09EK1C4S>`, the question, a concise-answer instruction, and `End your reply with DONE <fresh 8 hex chars>`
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

## What Phase 2 adds

- Native Swift / SwiftUI menu-bar app
- Demo / offline mode by default, so nothing is sent until live Slack is explicitly enabled
- Typed questions and hold-to-talk on the Mac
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

In the Mac window, click **Dictate** once to start recording and click again to stop. An elapsed timer appears while recording. Escape cancels. The simulator dial, Space in the simulator window, and a later physical dial stay hold-to-talk: press to start, release to stop. The two input methods do not start or stop each other. Recording stops automatically at 60 seconds.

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

`SmokeDevice` is the hardware boundary for a later BLE phase. The simulator implements it. `BLESmokeDevice` is a stub that reports `notImplemented`. Phase 2 does not assume TC002 microphone or speaker capabilities.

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
Scripts/run-smokeos-sim.sh official AWTRIX Linux simulator
docs/                      Original plan and validation notes (kept locally, not published)
```

## AWTRIX NG Berry simulator

This path runs the same Berry script that will later go on the Ulanzi TC002. It uses the official AWTRIX NG Linux runtime pinned to **v1.3.0**, at 52×16. Speech recognition, Slack credentials, and token renewal stay in the Mac app. The Berry script only draws Smoke and polls a local JSON state URL. It never stores credentials, never talks to Slack, and never runs commands from replies.

The headless Linux simulator has no knob, buttons, microphone, or speaker. Demo commands mock listening, thinking, replies, errors, and unread updates.

### One command on macOS or Linux

Apple silicon Mac, macOS 27.2.1:

1. Install [Docker Desktop](https://www.docker.com/products/docker-desktop/) and start it.
2. From this folder:

```bash
chmod +x Scripts/*.sh
./Scripts/run-smokeos-sim.sh
```

The first run builds an AWTRIX NG v1.3.0 image. Later runs reuse it. Leave that window open. Open http://127.0.0.1:8080 to see the 52×16 panel.

Linux uses the same command. It builds `awtrix-linux` from the v1.3.0 source if needed. Install a C++ compiler, CMake, OpenSSL headers, and Python 3 first.

### Demo states

The simulator has no physical controls, so trigger states from another terminal:

```bash
./Scripts/smokeos-demo.sh idle
./Scripts/smokeos-demo.sh listening
./Scripts/smokeos-demo.sh thinking
./Scripts/smokeos-demo.sh reply "NEPTUNE."
./Scripts/smokeos-demo.sh long
./Scripts/smokeos-demo.sh error
./Scripts/smokeos-demo.sh notify
./Scripts/smokeos-demo.sh ask
```

`ask` plays a mocked listen → think → reply sequence. Nothing is sent to Slack.

The Mac app, or any later driver, can `POST` the same JSON the script already polls:

```json
{"state":"reply","text":"Neptune.","unread":0,"notice":"","seq":1}
```

`state` is `idle`, `listening`, `thinking`, `reply`, or `error`. `unread` is the waiting Smoke update count. Increase `seq` for every new reply or error, even when the text is unchanged. The clock shows each `seq` only once. Keep this URL on the Mac. Do not put Slack tokens in it.

### Upload to the TC002 later

1. Put the clock and the Mac on the same network. Find the clock address in the AWTRIX web UI.
2. Upload the script:

```bash
./Scripts/upload-smokeos.sh http://<clock-ip>
```

3. In the clock web UI, open **System → Voice assistant** and pick **smokeOS**.
4. Open the smokeOS app settings and set **Mac smokeOS URL** to `http://<mac-lan-ip>:8766/smokeos/state`. `127.0.0.1` is the clock itself, so it only works in the simulator.
5. Hold the dial for half a second. AWTRIX opens smokeOS as the voice assistant. Left, right, select, and the knob keep the default AWTRIX NG jobs. Hold select to leave the app.

Until the Mac app serves that JSON URL, use the demo server on the Mac and point the clock at it. Holding the dial starts smokeOS through AWTRIX. Speech still happens on the Mac.

## Later phases

Physical TC002 hardware, firmware, BLE, and dashboard integrations are out of scope for Phase 2.
