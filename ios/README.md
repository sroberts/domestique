# Domestique for iPhone

A native iPhone app, called Domestique, that reads the Whoop band over
Bluetooth, so the band keeps working without the Whoop subscription. It moves
bytes to the Domestique service, which decodes them and works out the numbers. Product: spec.md, iPhone App. Wire
contract: [docs/band.md](../docs/band.md). Design:
[docs/iphone-app.md](../docs/iphone-app.md).

## Layout

- `BandKit/`: the protocol core as a Swift package (frames, reassembly, the sync
  state machine, upload bodies). No CoreBluetooth or UIKit, so it tests on a Mac:
  `make ios-test`. Its tests check against frames captured from a real 4.0 and
  against frames built by Domestique's Go code (`internal/band`), so the two
  sides can't drift apart.
  `BandSync`, in the same package, is the phone's side of a sync: the frame
  store, uploads and the per-connection driver that keeps save-before-ack.
- `App/`: the iPhone app (SwiftUI): settings, the PWA in a web view, pairing
  and band status, and `Band/`, the CoreBluetooth central that keeps the band
  connected and drains it.
- `Config/`: xcconfig files. `Local.xcconfig` (gitignored) holds your team ID
  and your hosts.
- `Scripts/app-bound-domains.sh`: writes the Info.plist the app is built with,
  adding the app-bound domains.
- `project.yml`: the XcodeGen spec. `Domestique.xcodeproj` is generated and not
  checked in.

## Build

`make ios-build` builds for the simulator, ad-hoc signed; `make ios-run` installs and
launches it on the booted one. The simulator has no Bluetooth: syncing the band
needs a real iPhone. Needs Xcode and `brew install xcodegen`.

On a device:

```sh
cp ios/Local.xcconfig.example ios/Local.xcconfig   # set DEVELOPMENT_TEAM and the hosts
make ios-open                                      # run on the phone
```

**Offline.** WKWebView runs the PWA's service worker only on the app's
app-bound domains, so the PWA opens with no signal only from a host built into
the app. Set `DOMESTIQUE_HOST` (Domestique's host) and `OUTPOST_HOST` (your
Outpost portal, where sign-in happens) in `Local.xcconfig`: bare names, no
`https://`. The simulator also gets `localhost`, for `make run`. On a listed
server the web view stays on listed hosts, so a sign-in through anywhere else
stops with the host to add. With no hosts set, the app works as before, online
only. These are build settings: change one and build again.

First launch asks for the server address and a personal access token (made in
Outpost). The token goes in the Keychain and is used only for uploads. The phone
must be on the tailnet.

## Rules

- Save a batch before acknowledging it to the band. `SyncStep.batch` hands over
  both; the order is the app's job.
- Send only the allowlisted commands (`Opcode.allowed`). `Command.build`
  returns nil for anything else; a command joins the list only with a test.
- No recordings from a real band in this repo: it's public. Tests use made-up
  frames.
