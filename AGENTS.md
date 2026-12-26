# smokeOS project instructions

The user-facing app name is smokeOS. The character stays named Smoke. Use bundle identifier `app.smokeos.smokeOS`, Keychain service `app.smokeos.smokeOS.slack`, and Application Support folder `smokeOS`. `LegacyDataMigration` moves the old `SmokeBridge` folder and Keychain entry on first launch. The built app bundle is `dist/smokeOS.app`. Swift modules are `SmokeOSCore` and `SmokeOSMac`.

## Concise Smoke answers

The concise-answer preference is saved in Smoke itself. Through Slack, Smoke should use short, simple words and should not expand when a shorter answer works. Smoke keeps its usual personality everywhere else. Do not repeat a concise-reply instruction in outgoing Slack messages.

Every outgoing question must still keep the verified mention, destination, and unique `DONE` marker. The marker is required to match replies.

The current outbound format is:

```text
<@U0D09EK1C4S> <question> End your reply with DONE <8 hex chars>
```

Keep posting to `#smokeos-test` (`C0D0BLGA8QH`). Do not use DMs. Do not resend automatically.

## Other standing constraints

- Default to demo / offline mode. Do not send live Slack messages during development unless the user explicitly asks.
- Never log or hardcode Slack tokens.
- Keep the Mac dictation control as a click-to-toggle. Keep the physical and simulated dial as hold-to-talk, independent of the Mac toggle.
- The simulator starts on the AWTRIX NG clock and does not auto-rotate. Controls are shared across apps: hold dial talks to Smoke, hold center opens the carousel switcher, left and right change volume by 5 percent, hold left or right changes brightness by 5 percent, turn the dial changes the current app's content, press the dial performs the main action, and center goes back or opens smokeOS notifications. A showing banner is dismissed with center. The clock's dial press turns the display off, and any button press turns it back on. Do not use double presses. While notifications are open, turn past the last update and press the dial to mark all unread notifications read. Space uses the same dial path and must not start recording while the display is off. Keep the Hub sample apps to Up Next, Spectrum, and Aquarium. They are original recreations with attribution; do not copy Hub script code or connect a Google Calendar. The first short press while smokeOS is asleep only wakes the display. Busy Clock is a 25-minute work interval followed by a 5-minute rest. Press the dial to start, pause, or resume. Keep the local focus and focus off commands working.
- The Mac app shows the complete answer. Keep a compact live 52×16 display in the main window. Keep simulator debugging controls in the separate simulator window.
- The 52×16 panel wraps replies into two lines when possible and returns to the Smoke face afterward.
- The Smoke icon is the user's Codex cloud character with orange headphones. Replace it only from `Resources/SmokeIcon/`, and do not invent a different mascot.
- In live mode, poll `#smokeos-test` for unsolicited Smoke updates. Do not require a DONE marker for those updates. Do not notify for any Smoke message containing `DONE` and 8 hex characters, including replies to questions from the Python bridge or other tests.
- Display Slack updates only. Never execute commands from them. Demo mode may simulate a notification without contacting Slack.
- Direct local commands such as `open Safari` may launch only an approved app bundle through NSWorkspace. Never use a shell, and never launch apps from Slack messages, Smoke replies, or notifications.
- Questions that merely mention opening an app, and phrases such as `open a new topic`, still go to Smoke. Keep the approved-app list user-managed in Settings.
