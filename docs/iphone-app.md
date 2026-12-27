# Domestique for iPhone

The iPhone app that replaces the Whoop app (spec.md, iPhone App). It is called
Domestique, like the service. It keeps the Whoop band connected, drains its
history, and uploads the frames to Domestique, which decodes them. Its screens
are the PWA. The wire format and sync steps are in [docs/band.md](band.md);
this is the app around them. How to build it is in
[ios/README.md](../ios/README.md). Nothing has run over real Bluetooth yet.

## Scope

**v1:**

- Pair one band, 4.0 or 5.0
- Keep it connected, drain its history in the background and upload it
- The PWA, full screen, in a web view
- A band plate over the PWA and a Band sheet

**Not built yet:** live heart rate to the PWA during a strength session,
battery and on-wrist in the Band sheet (there's no sourced layout for either),
and the 5.0's no-history warning.

**Later:** a buzz when a rest ends, a smart alarm, battery and wrist events in
Domestique, more than one band paired at once.

**Never:** firmware updates, any command not on the allowlist (see Safety),
and computing metrics on the phone. Numbers come from Domestique, so the app
and the PWA in Safari never disagree.

## Shape

The app is `Domestique` (`net.domestique.app`), iPhone only, iOS 18 and later,
SwiftUI, with no third-party dependencies. XcodeGen generates
`ios/Domestique.xcodeproj` from `ios/project.yml`; the project isn't checked
in. The app targets iOS 18 so `assumeIsolated` works on a dispatch-queue
executor without an unchecked cast. The `BandKit` package stays at iOS 17 and
macOS 14.

| Part | Job |
|---|---|
| `BandKit/Sources/BandKit` | Frames, reassembly, the sync state machine, upload bodies, the command allowlist |
| `BandKit/Sources/BandSync` | The phone's side of a sync: `FrameStore`, `UploadPlan` and `Uploader`, `SyncDriver`, `Backoff` |
| `App/Band` | `BandCentral`: CoreBluetooth scan, connect, restore, subscribe and write, feeding `SyncDriver` |
| `App/Views` | The web view, the band plate, the Band sheet, Pairing |
| `App/Settings` | Server address and token; the token in the Keychain |
| `Config/`, `Scripts/` | xcconfig files, and the script that writes the app-bound domains into Info.plist |

Neither package target uses CoreBluetooth or UIKit, so `make ios-test` runs
them on a Mac. `SyncDriver` is the one place save-before-ack is enforced, and
its tests drive it with made-up notifications.

## First run

1. **Server.** Domestique's https address on the tailnet, as Outpost serves
   it, and a personal access token from Outpost. **Test connection** calls
   `GET /v1/athlete` with the token. A redirect or a 401 reads "Token not
   accepted". The token goes in the Keychain, readable after first unlock on
   this device only, so a Bluetooth wake can upload with the phone locked.
2. **Band.** Pairing scans for both services (4.0: `6108…`, 5.0: `fd4b…`),
   and the service decides the generation. The app remembers the band's
   identifier; there's no other pairing step. With nothing found: "No band
   found. Check it's charged and not connected to the Whoop app."

The web view then opens the PWA, and the athlete signs in to Outpost there
once. Its cookies stay in the web view's persistent store. The token is only
for uploads, and the web view never sees it.

## Connection

- `BandCentral` is an actor on its own serial queue, which is also the
  `CBCentralManager` queue. Callbacks run on it synchronously, so no task hop
  sits between saving a batch and acknowledging it
- Background mode `bluetooth-central`, with the restoration identifier
  `net.domestique.band.central`. Once paired, the app always holds a pending
  connection to the band. It never times out, so iOS relaunches the app when
  the band comes in range, even after the app was suspended
- On disconnect: keep what's saved, drop the half batch (unacknowledged, so
  the band sends it again), and connect again, waiting out the backoff.
  **Sync now** brings a waiting reconnect forward
- A drain that gets no notification for 10 seconds counts as stalled and ends

**When to drain:**

- On every connect
- When the app comes to the front
- From background app refresh (`net.domestique.app.drain`), as often as iOS
  allows
- On a background wake only if the last drain began more than 30 minutes ago

**Staying connected all day** is the default: it makes the background
relaunch reliable, and live heart rate immediate once it's built. Battery is
measured in the side-by-side against the Whoop app on the 5.0. If the band
loses more than a day of battery life a week, change to connect-to-drain.
Whether drains keep data fresh enough is measured there too. If the newest
record is often more than two hours old overnight, try disconnecting after
each drain so the pending connection wakes the app again.

## Saving and uploading

- `FrameStore` keeps each batch as one file under Application Support/Band,
  left out of backups. A file is written, synced to disk and renamed into
  `pending/` before the band gets its acknowledgement. That order is the one
  rule the app can't get wrong: the band trims nothing, but it moves its
  cursor on an acknowledgement
- The uploader sends pending batches oldest first, packed by `UploadPlan`
  under the server's limit, with the Bearer token. It uses a plain
  `URLSession` inside `beginBackgroundTask`, not a background session: the
  data waits on the phone, so a missed upload costs nothing
- Only a `200` whose body decodes as the upload tally counts, so Outpost's
  sign-in page doesn't pass as a success. It moves the batch to `sent/`. Any
  other answer, or none, stops the run and leaves the rest for the next try,
  backing off from 30 seconds to 30 minutes
- Sent batches are deleted 7 days after their `200`. Pending batches are never
  deleted

## The web view

- Loads the server's address. A link the athlete taps to another host opens
  in Safari, and so do links that ask for a new window
- Same look as the installed PWA: no browser chrome, safe areas respected, no
  back and forward swipes. The PWA marks the shell with
  `data-shell="ios"`, and pads its header's trailing edge so the band plate
  doesn't cover its controls
- Downloads, such as the export menu's, go to the share sheet
- **Offline:** WKWebView runs the PWA's service worker only on the app's
  app-bound domains. They come from `DOMESTIQUE_HOST` and `OUTPOST_HOST` in the
  git-ignored `ios/Local.xcconfig`, and `Scripts/app-bound-domains.sh` writes
  them into Info.plist. With no hosts set, the app is online only. On a listed
  server the web view keeps to listed hosts (WebKit's rule), so a sign-in
  through an unlisted host names the host to add

**Bridge (not built).** Live heart rate needs a script message handler,
accepted only from the main frame at the configured server's origin:

| From the PWA | Does |
|---|---|
| `{"op": "status"}` | Sends a `status` event back |
| `{"op": "live", "on": true}` | Starts live heart rate (`TOGGLE_REALTIME_HR`, `0x03`, payload `01`); `false` stops it |
| `{"op": "sheet"}` | Opens the Band sheet |

| To the PWA (`band` CustomEvent on `window`) | Carries |
|---|---|
| `{"type": "hr", "bpm": 142, "t": 1800000000000}` | Live heart rate, once a second, phone time in ms. Off the wrist: no event |
| `{"type": "status", ...}` | The Band sheet's facts |

Live heart rate would stop on its own when the PWA hides, the session ends, or
no `live` message has come for 10 minutes. On the PWA side: a heart rate
number on the strength screen while a set runs, shown only inside the app.

## Band plate and Band sheet

The band plate is a 44 pt glyph over the PWA with no label, per DESIGN.md (no
pills, and chrome never wears a data colour). Its full status is in VoiceOver
and the large-content viewer. Tapping it opens the Band sheet, which pushes
the Server screen.

The Band sheet shows the band (generation and name), the connection ("Waiting
for the band to come in range" while the pending connection waits), the last
sync, and how many batches are waiting to upload.

Actions: **Sync now**, and **Forget band**, which asks first. Batches already
saved still upload after a band is forgotten.

## The 5.0

- Paired like the 4.0, once it's off the Whoop app. Don't pair it here while
  the Whoop app still uses it: the band talks to one phone at a time
- Its drain sequence is unverified. Everything it sends is saved and uploaded;
  Domestique keeps 5.0 history undecoded until its layouts are worked out
- Not built yet: if commands get answers but no history arrives in 10
  minutes, the sheet should say "The band answers but sends no history. Its
  firmware may need a Whoop membership." The app never tries to change
  firmware

## Safety

- BandKit sends only an allowlist (`Opcode.allowed`): `LINK_VALID` `0x01`,
  `TOGGLE_REALTIME_HR` `0x03`, `SET_CLOCK` `0x0A`, `GET_CLOCK` `0x0B`,
  `ABORT_HISTORICAL_TRANSMITS` `0x14`, `SEND_HISTORICAL_DATA` `0x16`,
  `HISTORICAL_DATA_RESULT` `0x17`, `GET_BATTERY_LEVEL` `0x1A`,
  `GET_DATA_RANGE` `0x22`, `GET_HELLO_HARVARD` `0x23`, `GET_ALARM_TIME`
  `0x43`, `GET_ADVERTISING_NAME_HARVARD` `0x4C`, `GET_HELLO` `0x91`. Anything
  else, including high-frequency sync, reboot, power cycle, ship mode, DFU and
  firmware loads, can't be built. A command joins the list only with a test
- No debug screen sends raw bytes
- The token never appears in logs or the web view

## Privacy and the public repo

- Nothing leaves the phone but uploads to the configured server
- No analytics, no crash reporter
- The development team ID, the hosts and any fork's own bundle ID live in
  `ios/Local.xcconfig`, which is git-ignored (`Local.xcconfig.example` shows
  the keys); `Config/App.xcconfig` includes it last
- No captures from a real band in the repo. Tests use made-up frames

## Testing

- **Mac:** `make ios-test` runs the BandKit and BandSync tests: frames,
  resync, `FrameStore` (round trip, corrupt files, pruning), `UploadPlan`,
  `Uploader` (auth header, an HTML `200`, `401`, `500`, network errors),
  `SyncDriver` (save before ack, a failed save never acks, split
  notifications, disconnect, stall), `Backoff` and the service UUIDs
- **Simulator:** `make ios-build` and `make ios-run`. The simulator has no
  Bluetooth, so it checks the web view, the Keychain and the native screens
- **CI:** a macOS `ios` job runs `make ios-test` and `make ios-build`
- **On the band**, before calling v1 done:
  - Pairing, connecting and an overnight drain from the 4.0, with heart rate
    in Domestique the next morning matching Whoop's within a beat or two
  - Phone restarted overnight: the app relaunches and drains on its own
  - Background refresh fires, and the 30-minute wake rule holds
  - Tailscale off for a day: batches wait, then upload with a real token
    through Outpost
  - App killed mid-drain: no gap in the night
  - Outpost sign-in inside the web view (passkeys or an outside identity
    provider may refuse an embedded web view), and offline on a listed host

## Distribution

TestFlight, internal testing, on the paid developer account. One build per
change worth wearing; no App Store release. Until then, run it on a phone from
Xcode (`make ios-open`).

## Build order

1. Project and Settings: server, token, and the web view showing the PWA (done)
2. `BandCentral` and `FrameStore`: pair, drain, save, acknowledge; the Band
   sheet (done, not tried on a band)
3. Uploads, retries, retention (done, not tried on a band)
4. Background: restoration, background app refresh (done), the overnight tests
5. Live heart rate: the bridge, then the PWA's heart rate number
6. The 5.0: pairing, capture, and the no-history warning

## Open

- Server-side: decode live `0x28` frames and band events (wrist, battery),
  and a `GET /v1/band` status so Safari can show when the band last synced
