# AGENTS.md

Domestique is a Go service with an embedded Svelte PWA. It runs under Outpost and serves REST at `/v1`, MCP at `/mcp` and health at `/up`, on loopback only.

## Commands

```sh
make web       # npm ci, svelte-check, node tests, build the PWA into internal/webui/dist
make build     # web, then go build into bin/domestique
make run       # build and serve on :8099 with demo data (STORAGE defaults to ./.data)
make test      # go test ./...
make lint      # go vet + golangci-lint (pinned version)
make check     # the Go and web checks CI runs (the macOS `apple` job is its own workflow, apple.yml)
make apple-test  # BandKit and DomestiqueKit tests (Swift; needs Xcode)
make apple-project  # generate apple/Domestique.xcodeproj from apple/project.yml (needs xcodegen)
make apple-build # build the iPhone/iPad app and widgets for the simulator, ad-hoc signed
make mac-build # build the Mac app, ad-hoc signed
make apple-run   # install and launch on a simulator (SIM=<udid>, default: the booted one)
make apple-open  # open the app in Xcode
make eval SYSTEM1=<model>   # score models on internal/coach/eval/cases
```

The binary embeds the PWA, so run `make web` before `go build` after changing anything in `web/`. Release builds are cgo-free; only `make test-race` turns cgo on.

## Layout

- `main.go`: flags, env, wiring, `domestique import`
- `internal/api`: REST handlers under `/v1`
- `internal/mcp`: MCP server; tools call the REST handlers
- `internal/ingest`, `internal/importer`, `internal/provider`: Whoop, Wahoo, Strava and watched-folder imports, and merging recordings
- `internal/band`: Whoop band Bluetooth frames from the iPhone app (framing, sync markers, the 1 Hz record; see `docs/band.md`)
- `internal/strength`, `internal/load`, `internal/sleep`, `internal/gear`: domain logic
- `internal/coach`: Outpost AI model use; `internal/coach/eval` holds the fixed eval cases
- `internal/auth`: Outpost login gateway and host allowlist
- `internal/bus`, `internal/blocks`: event bus cards (see `docs/bus.md`)
- `internal/store`: SQLite (modernc.org/sqlite, pure Go)
- `web/`: Svelte + Vite PWA
- `apple/`: the native apps: iPhone/iPad (with the band), widgets and Mac, all SwiftUI against `/v1`; `DomestiqueKit` (shared core and design) and `BandKit` packages (apple/README.md, spec.md Native Apps)
- `scripts/conformance.sh`: checks the built binary against `outpost-service-spec.md`

## Conventions

- `spec.md` is the product spec; `PRODUCT.md` and `DESIGN.md` govern UI copy and design.
- GitHub Flow: branch off `main`, open a PR, never push to `main`.
- Coverage is a ratchet (`COVER_MIN` in the Makefile): raise it, never lower it.
- The repo is public: use generic fixtures and no personal data.
- Native apps: DEBUG builds read `DOMESTIQUE_DEBUG_*` env vars for headless simulator checks (apple/README.md). The band is iPhone-only. The App Group needs Xcode signed in; keep the database out of it.
