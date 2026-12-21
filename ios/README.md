# The band app

A native iPhone app that reads the Whoop band over Bluetooth, so the band keeps
working without the Whoop subscription. It moves bytes to Domestique, which
decodes them and works out the numbers. Product: spec.md, Band App. Wire
contract: [docs/band.md](../docs/band.md).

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
- `Config/`: xcconfig files. `Local.xcconfig` (gitignored) holds your team ID.
- `project.yml`: the XcodeGen spec. `Domestique.xcodeproj` is generated and not
  checked in.

## Build

`make ios-build` builds for the simulator, unsigned; `make ios-run` installs and
launches it on the booted one. The simulator has no Bluetooth: syncing the band
needs a real iPhone. Needs Xcode and `brew install xcodegen`.

On a device:

```sh
cp ios/Local.xcconfig.example ios/Local.xcconfig   # set DEVELOPMENT_TEAM
make ios-open                                      # run on the phone
```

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
