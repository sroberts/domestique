# The band app

The iPhone app that replaces the Whoop app (spec.md, Band App). It keeps the
Whoop band connected, drains its history, and uploads the frames to
Domestique, which decodes them. Its screens are the PWA. The wire format and
sync steps are in [docs/band.md](band.md); this is the app around them. Draft;
not built.

## Scope

**v1:**

- Pair one band, 4.0 or 5.0
- Drain its history in the background and upload it
- The PWA, full screen, in a web view
- Live heart rate to the PWA during a strength session
- A band status sheet

**Later:** a buzz when a rest ends, a smart alarm, battery and wrist events in
Domestique, more than one band paired at once.

**Never:** firmware updates, any command not on the allowlist (see Safety),
and computing metrics on the phone. Numbers come from Domestique, so the app
and the PWA in Safari never disagree.

## Shape

One Xcode project, `ios/BandApp.xcodeproj`, with BandKit as a local package.
iOS 17 and later, iPhone only, SwiftUI, no third-party dependencies (SQLite
through the system's `SQLite3`).

| Part | Job |
|---|---|
| `BandKit` (exists) | Frames, reassembly, the sync state machine, upload bodies. Pure Swift, tested on a Mac |
| `BandLink` | CoreBluetooth: scan, connect, restore, subscribe, write commands, feed BandKit |
| `FrameStore` | SQLite on the phone: every frame, durable before its batch is acknowledged |
| `Uploader` | Background `URLSession` uploads to `POST /v1/band/frames` |
| `WebShell` | `WKWebView` with the PWA, and the JavaScript bridge |
| `Setup` | First run: server, token, pairing. Keychain for the token |

`BandLink` talks to CoreBluetooth through a small protocol (peripheral,
characteristic, write, notify), so its tests drive it with a fake band that
replays made-up streams.

## First run

Three steps, one screen each, one primary action at the bottom:

1. **Server.** Domestique's address on the tailnet, as Outpost serves it. The
   app calls `GET /up` to check it, and says so plainly if Tailscale is off.
2. **Token.** A personal access token from `outpost token create`, pasted in.
   Checked with `GET /v1/me`. Kept in the Keychain, readable after first unlock
   on this device only, so background uploads work with the phone locked.
3. **Band.** Scan for both services (4.0: `6108…`, 5.0: `fd4b…`), list what
   answers with its signal strength, tap one. The service decides the
   generation. The app remembers the band's identifier; there's no other
   pairing step.

If nothing answers: "No band found. Close the Whoop app or turn off its
Bluetooth: the band talks to one phone at a time."

The web view then opens the PWA, and the athlete signs in to Outpost there
once. Its cookies stay in the web view's persistent store. The token is only
for uploads; a web view can't attach it to every request.

## Connection

- Background mode `bluetooth-central`, with a state restoration identifier.
  Once paired, the app always holds a pending connection to the band. It never
  times out, so iOS relaunches the app when the band comes in range, even
  after the app was suspended or the phone restarted
- On connect: discover services, request the largest MTU, subscribe to the
  response (`0003`), event (`0004`) and data (`0005`) characteristics, then
  `SyncSession.start`: set the clock and open the drain. Each command is a
  write with response, one at a time
- Keep-alive: `LINK_VALID` (`0x01`) every 10 seconds while the app is running.
  In the background the band's own notifications keep the app awake while a
  drain runs; between drains iOS may suspend it, which is fine
- On disconnect: keep what's saved, drop the half batch (unacknowledged, so
  the band sends it again), and connect again

**When to drain:**

- On every connect
- When the band asks (event 96, high-frequency sync prompt). The app drains
  normally; it never turns on high-frequency sync
- When the app comes to the front
- From background app refresh (`BGAppRefreshTask`), as often as iOS allows

Whether this keeps data fresh enough is measured in the side-by-side. If the
newest record is often more than two hours old overnight, try disconnecting
after each drain so the pending connection wakes the app again.

**Staying connected all day** is the default: it makes live heart rate
immediate and the background relaunch reliable. Battery is measured in the
side-by-side against the Whoop app on the 5.0; if the band loses more than a
day of battery life a week, change to connect-to-drain.

## Saving and uploading

- `FrameStore` is one SQLite table: `id`, `gen`, `band` (the identifier),
  `received_at`, `raw` (the whole frame), `batch`, `uploaded_at`
- A batch is written in one transaction and synced to disk before
  `SyncStep.batch`'s acknowledgement is sent. That order is the one rule the
  app can't get wrong: the band trims nothing, but it moves its cursor on an
  acknowledgement
- Frames are saved as they arrive (events and live records too), so the upload
  is everything the band said, in order
- The uploader sends unsent frames in order, chunked by `UploadBody.chunked`,
  as background upload tasks from a file. A `200` marks them uploaded; any
  other answer, or no answer, leaves them for the next try, backing off from a
  minute to an hour
- Uploaded frames are deleted after 7 days. Unsent frames are never deleted.
  Past 30 days unsent (about 250 MB) the status sheet says so in red

## The web view

- Loads the server's address; links to other hosts open in Safari
- Same look as the installed PWA: no browser chrome, safe areas respected, no
  pull-to-refresh, no pinch zoom
- Offline, the PWA's own offline shell runs as it does today. A set logged
  with no signal is stored by the PWA, not the app
- The PWA detects the app by the bridge (`window.webkit.messageHandlers.band`)
  and shows app-only controls only then

**Bridge.** Messages are accepted only from the main frame at the configured
server's origin.

| From the PWA | Does |
|---|---|
| `{"op": "status"}` | Sends a `status` event back |
| `{"op": "live", "on": true}` | Starts live heart rate (`TOGGLE_REALTIME_HR`, `0x03`, payload `01`); `false` stops it |
| `{"op": "sheet"}` | Opens the band status sheet |

| To the PWA (`band` CustomEvent on `window`) | Carries |
|---|---|
| `{"type": "hr", "bpm": 142, "t": 1800000000000}` | Live heart rate, once a second, phone time in ms. Off the wrist: no event |
| `{"type": "status", ...}` | The status sheet's facts (below) |

Live heart rate stops on its own when the PWA hides, the session ends, or no
`live` message has come for 10 minutes. The live frames (`0x28`) are uploaded
like the rest, so Domestique keeps them; heart rate for sets still comes from
the history, which covers every second.

**PWA side** (later, in `web/`): a heart rate number on the strength screen
while a set runs, beside the rest timer, styled as a stat. Settings gets a
Band row that opens the sheet. Both appear only inside the app.

## Band status sheet

A native sheet over the web view, styled from DESIGN.md (graphite, bone,
Barlow Condensed numbers, tape lines, 56 px actions). Ruled rows, no cards:

- Connected, or when it was last seen ("Band connected" / "Last seen 07:42")
- Battery, from `GET_BATTERY_LEVEL` (`0x1A`), polled every 20 minutes while
  connected (the standard battery service always reads 100%)
- On wrist or off, from events 9 and 10
- Last drain, and how far behind the newest record is
- Waiting to upload: frames and the oldest one's age. Last upload
- Band: generation and identifier

Actions: **Sync now** (primary), **Forget band** (asks first).

The same facts go into `status` events, so the PWA could show them later.

## The 5.0

- Paired like the 4.0, once it's off the Whoop app. Don't pair it here while
  the Whoop app still uses it: the band talks to one phone at a time
- Its drain sequence is unverified. Everything it sends is saved and uploaded;
  Domestique keeps 5.0 history undecoded until its layouts are worked out
- If commands get answers but no history arrives in 10 minutes, the sheet says:
  "The band answers but sends no history. Its firmware may need a Whoop
  membership." The app keeps connecting; it never tries to change firmware

## Safety

- BandKit changes from refusing known bad commands to sending only an
  allowlist: `LINK_VALID` `0x01`, `TOGGLE_REALTIME_HR` `0x03`, `SET_CLOCK`
  `0x0A`, `GET_CLOCK` `0x0B`, `ABORT_HISTORICAL_TRANSMITS` `0x14`,
  `SEND_HISTORICAL_DATA` `0x16`, `HISTORICAL_DATA_RESULT` `0x17`,
  `GET_BATTERY_LEVEL` `0x1A`, `GET_DATA_RANGE` `0x22`, `GET_HELLO_HARVARD`
  `0x23`, `GET_ALARM_TIME` `0x43`, `GET_ADVERTISING_NAME_HARVARD` `0x4C`,
  `GET_HELLO` `0x91`. Anything else, including high-frequency sync, reboot,
  power cycle, ship mode, DFU and firmware loads, can't be built. A command
  joins the list only with a test
- No debug screen sends raw bytes
- The token never appears in logs, the web view, or the bridge

## Privacy and the public repo

- Nothing leaves the phone but uploads to the configured server
- No analytics, no crash reporter
- The development team ID and bundle ID prefix live in `ios/Local.xcconfig`,
  which is git-ignored; the checked-in project reads them from there
- No captures from a real band in the repo. Tests use made-up frames

## Testing

- **BandKit:** `make ios-test`, as now
- **BandLink, FrameStore, Uploader:** unit tests in the Xcode project with the
  fake band: a drain across many notifications, a disconnect mid-batch (nothing
  acknowledged, nothing lost), a crash between save and acknowledgement, an
  upload that fails and retries, a `200` that marks frames sent
- **On the band**, before calling v1 done:
  - Overnight drain from the 4.0, with heart rate in Domestique the next
    morning matching Whoop's within a beat or two
  - Phone restarted overnight: the app relaunches and drains on its own
  - Tailscale off for a day: frames wait, then upload
  - A strength session with live heart rate on screen, and per-set heart rate
    in the summary afterwards
  - App killed mid-drain: no gap in the night

`make ios-test` stays outside `make check` until CI has a Mac runner.

## Distribution

TestFlight, internal testing, on the paid developer account. One build per
change worth wearing; no App Store release.

## Build order

1. Project and Setup: server, token, and the web view showing the PWA
2. `BandLink` and `FrameStore`: pair, drain, save, acknowledge; the status sheet
3. `Uploader`: background uploads, retries, retention
4. Background: restoration, background app refresh, the overnight tests
5. Live heart rate: the bridge, then the PWA's heart rate number
6. The 5.0: pairing, capture, and the no-history warning

## Open

- App name and bundle ID
- Server-side: decode live `0x28` frames and band events (wrist, battery),
  and a `GET /v1/band` status so Safari can show when the band last synced
