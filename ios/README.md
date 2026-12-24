# The native apps

Domestique's native apps: iPhone and iPad (which also read the Whoop band over
Bluetooth, so the band keeps working without the Whoop subscription), their
widgets, and a native Mac app. They call Domestique's `/v1` API with a personal
access token. Product: spec.md, Band App. Wire contract:
[docs/band.md](../docs/band.md).

## Layout

- `BandKit/`: the band protocol core as a Swift package (frames, reassembly, the
  sync state machine, upload bodies). No CoreBluetooth or UIKit, so it tests on a
  Mac. Its tests check against frames captured from a real 4.0 and against
  frames built by Domestique's Go code (`internal/band`), so the two sides can't
  drift apart. `BandSync`, in the same package, is the phone's side of a sync:
  the frame store, uploads and the per-connection driver that keeps
  save-before-ack.
- `DomestiqueKit/`: what the apps share. `DomestiqueCore` (models, API client,
  offline store, logic; no UI) and `DomestiqueDesign` (DESIGN.md's tokens, type
  and components).
- `App/`: iPhone and iPad only: the app entry, pairing and band status, and
  `Band/`, the CoreBluetooth central that keeps the band connected and drains it.
- `Shared/`: screens and settings built into both the iOS and the Mac app.
- `Mac/`: the Mac app (native macOS, not Catalyst).
- `Widgets/`: the widget extension, embedded in the iOS app.
- `Config/`: xcconfig files. `Common.xcconfig` holds the bundle ID and App Group;
  `Local.xcconfig` (gitignored) holds your team ID.
- `project.yml`: the XcodeGen spec. `Domestique.xcodeproj` is generated and not
  checked in.

## Build

`make ios-test` runs the BandKit and DomestiqueKit tests. `make ios-build`
builds the iOS app and its widgets for the simulator, ad-hoc signed; `make
ios-run` installs and launches it on the booted one. `make mac-build` builds the
Mac app, ad-hoc signed. The simulator has no Bluetooth: syncing the band needs a
real iPhone. Needs Xcode and `brew install xcodegen`.

On a device:

```sh
cp ios/Local.xcconfig.example ios/Local.xcconfig   # set DEVELOPMENT_TEAM
make ios-open                                      # run on the phone
```

Forks set `APP_BUNDLE_ID` in `Local.xcconfig`; the widgets' bundle ID and the
App Group follow from it.

First launch asks for the server address and a personal access token (made in
Outpost). The token goes in the Keychain. The device must be on the tailnet.

## Rules

- Save a batch before acknowledging it to the band. `SyncStep.batch` hands over
  both; the order is the app's job.
- Send only the allowlisted commands (`Opcode.allowed`). `Command.build`
  returns nil for anything else; a command joins the list only with a test.
- No recordings from a real band in this repo: it's public. Tests use made-up
  frames.
