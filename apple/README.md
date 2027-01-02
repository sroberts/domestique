# The native apps

Domestique's native apps: iPhone and iPad, a native Mac app, and the widgets.
They cover everything the PWA does and call Domestique's `/v1` API with a
personal access token. The iPhone app also reads the Whoop band over Bluetooth,
so the band keeps working without the Whoop subscription. Product: spec.md,
Native Apps and Band App. Wire contract: [docs/band.md](../docs/band.md).

## Targets

- `Domestique`: the iPhone and iPad app (`App/` plus `Shared/`).
- `DomestiqueWidgets`: the widget extension, embedded in the iPhone and iPad app.
- `DomestiqueMac`: the Mac app (`Mac/` plus `Shared/`). Native macOS, not Catalyst.
- `BandKit/`: the band protocol core as a Swift package (frames, reassembly, the
  sync state machine, upload bodies, realtime heart rate). No CoreBluetooth or
  UIKit, so it tests on a Mac. Its tests check against frames captured from a
  real 4.0 and against frames built by Domestique's Go code (`internal/band`),
  so the two sides can't drift apart. `BandSync`, in the same package, is the
  phone's side of a sync: the frame store, uploads and the per-connection
  driver that keeps save-before-ack.
- `DomestiqueKit/`: what the apps share. `DomestiqueCore` (models, API client,
  offline store and sync, logic; Foundation and SQLite only, no UI) and
  `DomestiqueDesign` (DESIGN.md's tokens, bundled fonts and components).

## Layout

- `App/`: iPhone and iPad only: the app entry, pairing and band status, `Band/`
  (the CoreBluetooth central that keeps the band connected and drains it) and
  `LiveActivity/`.
- `Shared/`: built into both apps: `Screens/`, `Navigation/`, `Components/`,
  `Charts/`, `Intents/`, `Notifications/` and `Settings/`.
- `Mac/`: the Mac app's entry, menus and Settings scene.
- `Widgets/`: the widget extension.
- `Config/`: xcconfig files. `Common.xcconfig` holds the bundle ID and App Group.
- `Scripts/fixtures.sh`: captures demo-server JSON into the DomestiqueCore tests.
- `project.yml`: the XcodeGen spec. `Domestique.xcodeproj` is generated and not
  checked in.

## What the apps do

- **Screens.** Today, Workouts and the workout editor, the live strength
  session and its summary, Activities and the activity page, Sleep, Trends,
  Gear, Ask and Settings. Ask shows only when the server has an AI model.
  Route maps use MapKit; Zwift worlds draw over the world's map image.
- **Navigation.** A tab bar on iPhone; a sidebar on iPad and Mac, with Sleep
  and Ask under Review. Links like `domestique://workout/…` open the same
  screens. Chrome takes the system's Liquid Glass; content stays flat.
- **Offline.** Reads fall back to the last saved copy and say how old it is. A
  logged session or set is written to a local SQLite store before the screen
  moves, then waits in an outbox until the server has it. The database lives in
  the app's own Application Support, not the App Group: iOS kills an app that
  holds a lock on a shared database while suspended.
- **Live heart rate.** While a session is open, the iPhone turns on the band's
  realtime heart rate and shows it in the logger and the Live Activity.
- **Widgets.** Readiness and plan, in small, medium and lock screen sizes. The
  app writes `widget.json` to the App Group; widgets read it and never call the
  API.
- **Live Activity.** An open strength session shows on the Lock Screen and
  Dynamic Island with Set done and Skip rest buttons. The buttons run in the
  app's process, take the same step as a tap on the session screen, and wait for
  the local save before they report back.
- **Siri, Shortcuts and Spotlight.** App Shortcuts to start today's workout or a
  named one, check recovery, and open a screen. Workouts and recent activities
  are in Spotlight; the index is cleared when the server changes.
- **Notifications.** Local, per device: rest over, bedtime and today's call.
  Each is off until you turn it on in Settings, which asks for permission. The
  server's push toggles still cover browsers.
- **Mac.** A full menu bar (File, Go, View, with shortcuts such as ⌘N for a
  workout, ⌘K for Ask and ⌘1 to ⌘6 for Today through Sleep), a Settings window (⌘,) with a
  tab for each section, Ask in its own window, a workout in its own window,
  and Activities as a sortable table. Drop a FIT, GPX or TCX file or a Strava
  archive on the window to import it. There are no Mac widgets.
- **iPhone only: the band.** Pairing, status, background sync and live heart
  rate. iPad builds the band code but never starts Bluetooth; the Mac app
  doesn't compile it. The simulator has no Bluetooth either.

## Build

```sh
make apple-project   # generate the Xcode project from project.yml
make apple-test      # BandKit and DomestiqueKit tests
make apple-build     # iPhone/iPad app and widgets for the simulator, unsigned
make apple-run       # install and launch on a simulator (SIM=<udid>)
make mac-build     # the Mac app, ad-hoc signed
make apple-open      # open the project in Xcode
```

Needs Xcode 26 and `brew install xcodegen`. CI builds with the oldest Xcode 26
on its runner, in its own workflow (`.github/workflows/apple.yml`), which runs
only when `apple/`, the `Makefile` or that workflow change. A pull request that
touches only `apple/` skips the service's checks (`ci.yml`).

## Signing and a device

```sh
cp apple/Local.xcconfig.example apple/Local.xcconfig   # set DEVELOPMENT_TEAM
make apple-open                                      # run on the phone
```

`Local.xcconfig` is gitignored. Forks set `APP_BUNDLE_ID` in it; the widgets'
bundle ID and the App Group follow from it.

The App Group needs Xcode signed in to an account (Settings > Accounts), so it
can make the group for your team. Without it the app still runs, but it can't
share `widget.json` with the widgets, and they show "Open Domestique". The
ad-hoc signed simulator and Mac builds work the same way.

First launch asks for the server address (like `domestique.example.ts.net`) and
a personal access token. Make one on your Outpost account page, under Access
tokens, or have the operator run
`outpost token create <user> --name <device> --app domestique`. Use one token
per device, limited to Domestique, so a lost phone is one revocation. The token
goes in the Keychain. The device must be on the tailnet. Only https addresses
are accepted; a Debug build also takes `http://127.0.0.1` and
`http://localhost`, for `make run`.

## Releases

- App versions are tagged `apple-vX.Y.Z`. Plain `v*` tags are the service's.
- Don't publish a GitHub release for an app tag, or mark it a prerelease if
  you want notes: `outpost update` installs the repository's latest release
  that isn't a prerelease, and an app release has no server binary.
- The app ships through TestFlight.
- Ship the server side first. When an app version needs a new endpoint,
  release the service, give operators time to update, then release the app.

## Headless checks

A simulator can't be tapped from a script, so Debug builds read these
environment variables (pass them with the `SIMCTL_CHILD_` prefix):

- `DOMESTIQUE_DEBUG_SERVER` and `DOMESTIQUE_DEBUG_TOKEN`: sign in without the
  setup screen. Both are needed.
- `DOMESTIQUE_DEBUG_OPEN`: a `domestique://…` link to open at launch.
- `DOMESTIQUE_DEBUG_BEGIN=1`: start a session from the server's first workout,
  or the one named in `DOMESTIQUE_DEBUG_TEMPLATE`.
- `DOMESTIQUE_DEBUG_STEPS`: a comma list of session steps to take, spaced
  `DOMESTIQUE_DEBUG_STEP_SECONDS` apart (default 3).
- `DOMESTIQUE_DEBUG_ASK`: a question to ask at launch.
- `DOMESTIQUE_DEBUG_SCROLL`: a Sleep section to scroll to (`nights`, `debt`,
  `evenings`).
- `DOMESTIQUE_DEBUG_ANCHOR`: scroll views open that far down (0 to 1).

None of them exist in Release builds. For fixtures, run the demo server
(`make run`) and `apple/Scripts/fixtures.sh`.

## Rules

- Save a batch before acknowledging it to the band. `SyncStep.batch` hands over
  both; the order is the app's job.
- Send only the allowlisted commands (`Opcode.allowed`). `Command.build`
  returns nil for anything else; a command joins the list only with a test.
- Send only through `APIClient`, and write a type's every field: a `PUT`
  replaces the whole record.
- No recordings from a real band in this repo: it's public. Tests use made-up
  frames and generic fixtures.
