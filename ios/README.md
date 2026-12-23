# Domestique for iPhone

A native iPhone app, called Domestique, that reads the Whoop band over Bluetooth, so the band keeps
working without the Whoop subscription. It moves bytes to Domestique, which
decodes them and works out the numbers. Product: spec.md, iPhone App. Wire
contract: [docs/band.md](../docs/band.md).

## Layout

- `BandKit/`: the protocol core as a Swift package (frames, reassembly, the sync
  state machine, upload bodies). No CoreBluetooth or UIKit, so it tests on a Mac:
  `make ios-test`. Its tests check against frames captured from a real 4.0 and
  against frames built by Domestique's Go code (`internal/band`), so the two
  sides can't drift apart.
- The app itself (CoreBluetooth with background restoration, the local frame
  store, uploads, the PWA in a web view) is next, and needs Xcode. Its design:
  [docs/iphone-app.md](../docs/iphone-app.md).

## Rules

- Save a batch before acknowledging it to the band. `SyncStep.batch` hands over
  both; the order is the app's job.
- Send only the allowlisted commands (`Opcode.allowed`). `Command.build`
  returns nil for anything else; a command joins the list only with a test.
- No recordings from a real band in this repo: it's public. Tests use made-up
  frames.
