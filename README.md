# Domestique

Keeps every ride, lift and night's sleep on your own computer.

Status: pre-1.0 · release binaries for macOS (Apple silicon) and Linux (amd64, arm64) · MIT

[![CI](https://github.com/sroberts/domestique/actions/workflows/ci.yml/badge.svg)](https://github.com/sroberts/domestique/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/sroberts/domestique)](https://github.com/sroberts/domestique/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

Domestique is a self-hosted training log for one athlete: a cyclist who also lifts. It pulls rides and recovery from Wahoo, Whoop, Zwift and a Strava archive, folds duplicate recordings into one workout, logs gym sets live from your phone, and hands all of it to Claude over MCP.

<p>
  <img src="docs/img/today.png" alt="The Today screen with demo data: readiness call, recovery score, training load and the planned session" width="260">
  <img src="docs/img/live-set.png" alt="A live strength set: exercise, set number, target reps and weight, and the Start set button" width="260">
</p>

## Contents

- [Why](#why)
- [Features](#features)
- [Install](#install)
- [Quickstart](#quickstart)
- [Usage](#usage)
- [Configuration](#configuration)
- [Development](#development)
- [Troubleshooting](#troubleshooting)
- [Status and roadmap](#status-and-roadmap)
- [Contributing · Security · License](#contributing--security--license)

## Why

Ride with a Wahoo head unit and a Whoop strap and the same hour shows up twice, three times if Zwift was running. Recovery lives in one app, power in another, years of history in Strava. Nothing records the sets you do in the gym, so the heart rate from a hard squat session has no sets to belong to.

- **One workout, however many devices recorded it.** Recordings that overlap by at least 80% are matched, and heart-rate correlation decides partial overlaps. Every source record and raw file is kept. ([internal/ingest/merge.go](internal/ingest/merge.go))
- **Heart rate lined up against every set.** The phone's clock offset is measured on each request, and the heart-rate curve is shifted to where it best fits the logged sets, only when the fit is clear. ([internal/strength/align.go](internal/strength/align.go))
- **Built to be read by a coach.** 27 MCP tools give Claude your activities, load, recovery, sleep, gear and plans. ([docs/mcp.md](docs/mcp.md))
- **A logged set is never lost.** The phone app writes each set to the device and queues it until the server is reachable, so a basement gym with no signal is fine. ([web/src/lib/sync.svelte.ts](web/src/lib/sync.svelte.ts))

## Features

### Import
- **Whoop:** recovery, HRV, resting heart rate, sleep stages and naps, strain and daily steps, by webhook or polled every 30 minutes.
- **Wahoo:** rides from the Wahoo Cloud API, by webhook or polled every 15 minutes.
- **Watched folders:** FIT, GPX and TCX files from Zwift's Activities folder, a Dropbox sync folder, or any folder in `DOMESTIQUE_WATCH_DIRS`.
- **Strava history:** import your bulk export once, from the command line or Settings → Import.

### Train
- **Live strength log:** one tap to start a set, one to finish it, a rest timer between. Circuits, and AMRAP rounds with an optional time cap.
- **A call for the day:** Whoop recovery, read against your own HRV and resting heart rate, becomes a plain call such as "Train, but hold the weights."
- **Templates that progress:** last session's weights fill in, and the next increase waits for a session where every set was hit.
- **Zwift routes:** plan a ride on any Zwift route, for some laps, and see its distance and climbing with the lead-in, and about how long it takes you. Route data is from [zwift-data](https://github.com/andipaetzold/zwift-data) (MIT).

### Review
- **One training load:** fitness, fatigue and form across rides (TSS from power) and lifts (from Whoop strain or heart rate).
- **Aerobic durability:** on long steady rides, efficiency (power per beat) and how far it drifts from the first half to the second, trended over 12 weeks.
- **Rides against the plan:** each planned ride set against the one ridden that day ("Planned threshold, ridden as tempo"), and the share ridden as planned over 4 and 12 weeks.
- **Legs and the bike:** each lift has a muscle group, and Today says when a leg day sits the day before a threshold or VO2 max ride, with a day to move one of them to.
- **Goal event:** set the day to be ready for, and Today runs the planned rides and lifts forward to it: the form they leave on the day, a steep build flagged, and the taper framed inside two weeks.
- **Sleep:** last night against your need and your usual, the week's sleep debt, an evening log, and a bedtime worked back from your wake time.
- **Gear and export:** distance on each bike and part; any activity, session or date range as FIT or CSV, plus the raw source files.

Under Outpost with push set up, Domestique can also put the day's call, the bedtime target, a ride check-in and the evening log on your phone, each turned on in Settings. Under Outpost with local models, Domestique also writes notes in a directeur sportif's voice, parses workouts from text, and answers questions about your own data. Without models every screen works as before. See [docs/outpost.md](docs/outpost.md).

## Install

Domestique runs as a service under [Outpost](https://github.com/sroberts/outpost), a Go daemon that supervises local services and gives each one a Tailscale identity. Outpost installs the latest release binary and its `outpost.toml` manifest:

```sh
outpost add https://github.com/sroberts/domestique
```

Then open Settings → Connections in the app to connect Whoop and Wahoo ([docs/connections.md](docs/connections.md)). Update with `outpost update domestique`.

To build from source you need Go 1.27 and Node with npm:

```sh
git clone https://github.com/sroberts/domestique.git
cd domestique
make build
```

`make build` builds the PWA, embeds it, and writes `bin/domestique`. `make release` writes binaries for macOS arm64, Linux amd64 and Linux arm64, plus `SHA256SUMS` and `outpost.toml`, to `dist/`.

## Quickstart

Run it from a clone with demo data, no accounts needed:

```sh
git clone https://github.com/sroberts/domestique.git
cd domestique
make run
```

This serves on `127.0.0.1:8099` with stand-in Whoop data. Open http://127.0.0.1:8099/ for the app, or check the API:

```sh
curl -s http://127.0.0.1:8099/v1/today
```

```json
{"date":"2026-12-13","recovery":{"date":"2026-12-13","score":49,"hrv_ms":67,"resting_hr":55,"source":"demo-whoop"},"sleep":null,"steps":null,"plan":{"id":"upper-a","name":"Upper A", ...
```

## Usage

| Interface | Start it | Use it for |
|---|---|---|
| Server (REST + MCP) | `domestique --port 8099` | REST under `/v1`, MCP at `/mcp`, health at `/up` |
| CLI | `domestique import <path>` | Load a Strava export, a FIT/GPX/TCX file, or a folder |
| Web UI (PWA) | open `/` on the server | Log sets live, review rides, sleep, load and gear |
| MCP | point a client at `<your Domestique address>/mcp` | Let Claude read your training and plan sessions |

### Importing history

```sh
OUTPOST_STORAGE_DIR=~/.outpost/data/domestique domestique import ~/Downloads/export_123.zip
```

Works while the service runs. Also accepts single files and folders. Settings → Import does the same from a browser.

### Use with Claude

The MCP server speaks Streamable HTTP at `/mcp`. Under Outpost, the login gateway decides who reaches it. [docs/mcp.md](docs/mcp.md) lists every tool. Example prompts:

- "How did this week's training load compare with last week?"
- "Plan Upper A for Thursday and a 90-minute endurance ride on Saturday."
- "How has my sleep lined up with recovery over the last month?"

## Configuration

Domestique reads its configuration from the environment. Outpost sets the `OUTPOST_*` variables, and `outpost.toml` holds the rest.

| Variable | Purpose |
|---|---|
| `OUTPOST_PORT` / `--port` | Loopback port |
| `OUTPOST_STORAGE_DIR` | All state: SQLite, raw files (`raw/`), OAuth tokens |
| `DOMESTIQUE_OWNER` | The Outpost username of the athlete whose install this is: events and notifications are theirs. Unset, it is the first user to sign in through Outpost, and stays them. See [Who can see what](#who-can-see-what) |
| `DOMESTIQUE_WHOOP_CLIENT_ID`, `DOMESTIQUE_WHOOP_CLIENT_SECRET` | Whoop developer app (scopes incl. `offline`). Set the secret as an Outpost secret (`outpost secret set`), not in the manifest's `env`; `DOMESTIQUE_WHOOP_CLIENT_SECRET_FILE`, naming a `chmod 600` file, still works |
| `DOMESTIQUE_WAHOO_CLIENT_ID`, `DOMESTIQUE_WAHOO_CLIENT_SECRET` | Wahoo Cloud API app; the secret as for Whoop, or `DOMESTIQUE_WAHOO_CLIENT_SECRET_FILE` |
| `DOMESTIQUE_WATCH_DIRS` | `:`-separated folders polled for FIT/GPX/TCX files |
| `DOMESTIQUE_PUBLIC_URL` | The address to register with Whoop and Wahoo as the OAuth redirect base, e.g. `https://domestique.tail1234.ts.net` (default: the address you browsed from). Without the gateway it is also an allowed host, as below. It plays no part in checking identity |
| `DOMESTIQUE_ALLOWED_HOSTS` | Without the gateway only: comma-separated extra host names Domestique is reached at (a custom name); requests for any other non-local name are refused (DNS-rebinding guard). Behind the gateway it is ignored |
| `OUTPOST_SERVICE` | Set by Outpost. Behind the gateway an identity token is accepted only if its `svc` is this name, so another service on the machine can't replay its own tokens here; the host it names doesn't matter, so a renamed node keeps working (service spec §3) |
| `DOMESTIQUE_TZ` | Athlete's time zone for days and weeks (default: system) |
| `DOMESTIQUE_MAX_HR` | Fallback max HR until one is detected (default 190) |
| `DOMESTIQUE_DEMO=1` | Stand-in Whoop data until Whoop is connected |
| `OUTPOST_AI_URL`, `OUTPOST_AI_TOKEN` | Set by Outpost when the operator has chosen models (service spec §15); see [Outpost's AI models](docs/outpost.md#outposts-ai-models) |
| `OUTPOST_BUS_URL`, `OUTPOST_BUS_CREDS`, `OUTPOST_APP` | Set by Outpost when its event bus runs (service spec §19); see [The event bus](docs/outpost.md#the-event-bus) |


More detail:

- [docs/connections.md](docs/connections.md): Whoop and Wahoo secrets, OAuth redirect URIs, and webhooks
- [docs/outpost.md](docs/outpost.md): the event bus and Outpost's AI models, including `make eval`
- [docs/strength-hr.md](docs/strength-hr.md): posting heart rate for strength sets, and clock alignment
- [docs/bus.md](docs/bus.md): the event contract for apps that build on Domestique

### Who can see what

The data is one athlete's, and it is shared: everyone the operator lets open Domestique sees and can change all of it, including the Whoop and Wahoo connections. Nothing is kept apart per person. To limit who can open it, set `allow` in the Outpost manifest or in the portal.

Events on the bus and phone notifications go to one person, the owner. That is `DOMESTIQUE_OWNER` when it is set (an Outpost username), and otherwise the first user to sign in through Outpost, who stays the owner whoever opens the app later. Set `DOMESTIQUE_OWNER` and restart to change it.

## Development

```sh
make run      # build the PWA and binary, serve on :8099 with demo data
make test     # go test
make check    # everything CI runs: gofmt, go mod tidy, vet + golangci-lint,
              # tests with a coverage floor, race tests, svelte-check,
              # and scripts/conformance.sh against the Outpost service spec
make help     # every target
```

## Troubleshooting

**`no port: pass --port or set OUTPOST_PORT`**
Domestique has no default port. Under Outpost it is set for you; run by hand, pass `--port 8099` or use `make run`.

**`..._CLIENT_ID is set but the client secret isn't`**
Set the Outpost secret `DOMESTIQUE_WHOOP_CLIENT_SECRET` or `DOMESTIQUE_WAHOO_CLIENT_SECRET` (`outpost secret set`, or Secrets under the app's Manage menu in the portal). Or put the secret in a file, `chmod 600` it, and set `DOMESTIQUE_WHOOP_CLIENT_SECRET_FILE` or `DOMESTIQUE_WAHOO_CLIENT_SECRET_FILE` to its path. Or paste it in Settings → Connections. See [docs/connections.md](docs/connections.md#secrets).

**`DOMESTIQUE_OWNER is not an Outpost username`**
It takes one username as Outpost shows it: 1 to 32 of `a-z`, `0-9`, `.`, `_` and `-`, starting with a letter or digit.

**`... is readable by other users (mode 0644)`**
The secret file must be readable only by you. Run `chmod 600` on it.

**`421 unknown host: set DOMESTIQUE_ALLOWED_HOSTS`**
Without the Outpost gateway, Domestique answers only local host names and the one in `DOMESTIQUE_PUBLIC_URL`. Add any other name you reach it at to `DOMESTIQUE_ALLOWED_HOSTS`.

**Whoop or Wahoo webhooks never arrive**
Both providers call from the public internet, so a tailnet-only `*.ts.net` address can't receive them. Leave the webhook URLs unset; polling still syncs Whoop every 30 minutes and Wahoo every 15.

**A strength session shows "Heart rate arrives when your watch syncs."**
Whoop's API has no heart-rate time series. Post samples to `POST /v1/hr`, for example from an iOS Shortcut reading Apple Health. See [docs/strength-hr.md](docs/strength-hr.md).

**`make build` fails at `npm ci`**
The binary embeds the PWA, so building needs Node and npm as well as Go 1.27.

Something else? [Open an issue](https://github.com/sroberts/domestique/issues/new/choose).

## Status and roadmap

Pre-1.0 and used daily by one athlete. One install holds one athlete ([Who can see what](#who-can-see-what)). Releases ship static binaries for macOS on Apple silicon and Linux on amd64 and arm64. [spec.md](spec.md) is the working product spec.

## Contributing · Security · License

- Contributing: see [CONTRIBUTING.md](CONTRIBUTING.md).
- Security: report privately, see [SECURITY.md](SECURITY.md).
- License: [MIT](LICENSE).
