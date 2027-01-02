# Domestique: Workout Tracker Spec

## Bottom Line

Domestique is a self-hosted Outpost service and progressive web app on a user's computer that automatically imports workouts from Whoop, Wahoo, and Zwift, stores them locally, and exposes them over REST and MCP. No manual logging. Long-term goal: replace Strava entirely.

## Goals

- Automated ingestion from Whoop, Wahoo, and Zwift with zero manual entry
- Self-owned storage of raw files and normalized data
- One unified view across mixed workout types (rides, strength, recovery)
- REST and MCP access so Claude can coach directly from the data

## Non-Goals (v1)

- Social features, segments, or leaderboards
- Manual workout entry UI
- Running Zwift on the Mac Mini (iPad stays the primary Zwift device)

## Architecture

One Outpost service with three importers, a normalization layer, a dedup engine, and a SQLite store.

### Whoop Importer

- Official Whoop Developer API, OAuth 2.0, while the subscription lasts; the iPhone app replaces it after (see iPhone App)
- Webhooks for new workouts, recovery, and sleep, plus a nightly backfill poll
- Data: strain, heart rate zones, recovery, HRV, sleep (stages, need, naps; see Sleep)
- Steps: the whole day's count, not only workouts, from `step_count` on Whoop's cycles (`read:cycles`, already granted). A cycle runs from one sleep onset to the next, so a day's steps are the cycle that started the night before (filed by start + 12 hours, which also catches falling asleep after midnight). There is no cycle webhook: today's count refreshes on each sync and is marked partial until the cycle ends, with the time Whoop last counted ("8,317 by 14:20"). A cycle with no count (strap off) stores nothing rather than zero. On Today it sits with training load, not with the recovery figures: steps are activity, not readiness. Also by day in `GET /v1/recovery` and MCP `get_recovery`

### Wahoo Importer

- Wahoo Cloud API, OAuth 2.0
- Workout webhooks trigger download of the raw FIT file
- Fallback: Wahoo's Dropbox auto-sync folder

### Zwift Importer

- Zwift has no public API; use the community-documented endpoints to list and download activity FIT files
- Poll every 15 minutes, with exponential backoff on failure
- Risk: unofficial API may break. Fallback: run Zwift on the Mac Mini and watch the local Activities folder

## Storage

- Raw files: FIT and JSON stored unmodified on disk, content-addressed by SHA-256
- SQLite tables: activities, streams (per-second samples), recovery, sleep, evenings, sources, sync\_state
- Every activity keeps a link to all of its source records

## Deduplication

A Zwift ride recorded on a Wahoo head unit produces two records, and Whoop may log a third.

- Match recordings whose time spans overlap by at least 80% of the shorter one (start times alone miss Whoop, which notices a workout minutes after it starts)
- Use heart rate stream correlation to tell apart workouts that only partly coincide; near-total overlap is one workout regardless
- The activity list shows one entry per workout; its detail page can show every recording's own version alongside the combined one
- Merge into one canonical activity; precedence: Wahoo for power, cadence, and heart rate (chest strap beats wrist band whenever the two disagree), Zwift for virtual route, Whoop for strain and recovery
- Keep all source records; never delete raw data

## Strength Workout Matching

Strength sessions get heart rate from Whoop, since no Wahoo or Zwift record exists for them.

- Detect strength activities from Whoop workout type and from time blocks with no ride record
- Attach the Whoop heart rate stream, strain, and zones to each strength session
- Report heart rate against each strength workout: average, peak, time in zones, and recovery between sets where the data allows
- Exercise detail comes from the live Strength Workout View below

## Strength Workout View

A live logging screen records each set as it happens, timestamped to line up with Whoop heart rate. It is a native screen in the iPhone, iPad and Mac apps (see Native Apps) and a progressive web app served by Outpost for any browser, where it runs on iPhone or iPad from the home screen.

- Load a planned workout: exercises, target sets, reps, and weight
- Follow along set by set; tap to start and finish each set
- Log actual reps and weight as you go; edits allowed after
- Rest timer between sets
  - Offline-first: sets queue on the device and sync to Outpost when the connection returns; timestamps come from the device clock at logging time
- Each set stores start and end timestamps, so the merge step slices the Whoop heart rate stream per set and per rest period
- Post-workout summary: heart rate peak and recovery per set, total volume, strain

## Circuits

A circuit is a group of exercises done back to back, one set of each, then repeated for a number of rounds. Supersets are circuits of two.

- In a template, adjacent exercises can be grouped into a circuit. The group has a round count, a short rest between exercises (often zero), and a longer rest after each round
- The Live Set screen rotates through the group: A1, B1, C1, rest, A2, B2, C2. It shows round X of Y and the next exercise, not just set X of Y
- Each logged set keeps its own exercise and set index, so history, progression, PRs and per-set heart rate bands work unchanged; round N is set N of each exercise
- Session Summary shades each round as one band over the heart rate trace, with the sets inside it marked
- Exercises outside a group behave exactly as today
- REST, MCP and template seed files accept the grouping; Claude can build circuit templates

**Shape:** each exercise has an optional `circuit` key; adjacent exercises sharing it form one circuit. Rounds are the set count, which every exercise in the circuit shares. In a circuit, an exercise's `rest_seconds` is the rest after it, so the last exercise's rest is the rest between rounds. Template and session plans carry the key with the exercises, so no new tables are needed.

A template also has a `circuits` list, one entry per circuit with its `key`, `rounds` and `round_rest_seconds`. Reading a template always fills it. Writers (REST, MCP, seed files) can send it instead of writing every set: an exercise with one set gets it repeated for each round, and `round_rest_seconds` is written to the last exercise's `rest_seconds`. Sets that number neither one nor the rounds are refused. In the editor, Rounds and Rest between rounds sit together in the circuit header.

A circuit can be AMRAP (as many rounds as possible) instead of a set number of rounds. Each of its exercises keeps one set, the target for every round, and carries `amrap: true`; the `circuits` entry has `amrap: true` and no `rounds`. In the editor it's a checkbox under Rounds. During the session the next round lines up on its own after each one, the round number shows AMRAP beside it rather than "of N", and the athlete ends the circuit when they're done (from the rest screen, or End). A round lined up but never started doesn't count as missed. Progression never suggests adding a round to an AMRAP circuit.

An AMRAP can have a time cap (`cap_seconds` on the circuit and its exercises, 60-3600; in the editor, a Time cap stepper in place of Rounds, None by default). The clock starts with the circuit's first set and counts down on the session screen. At the cap a set under way is finished and logged, then the circuit ends on its own, the same as ending it by hand: the rounds started stand, and Undo (until the next set starts) brings it back without its cap, to run until it's ended; its score is then the time it really took. The score is the rounds and the time they took: "3 rounds in 10:00" when all sets are in and on the summary. A capped AMRAP that ran its clock out scores the cap. One stopped short of it (ended by hand, or the session finished first) loses the cap from that session's plan, so a cap in a finished session's plan means the clock ran out, and its score is the time it really took. Workout cards name the cap ("8 sets + AMRAP 10 min · about 40 min"); an open-ended AMRAP's minutes stay a floor.

During a session, after a circuit's last planned round the athlete can add a round (each exercise repeats its last set), and partway through they can end the circuit, keeping the rounds done so far. Either way the session's own plan changes to match, so the summary counts the rounds actually done, while progression still compares against the template.

**Decisions:**

- Strength only for now. Timed work (intervals, EMOM) can come later
- Every exercise in a circuit does the same number of rounds
- Skipping an exercise moves on to the next exercise in the round; the circuit carries on
- Progression suggests increases per exercise, as now, and can also suggest adding a round once every exercise has hit its targets
- Training load: circuits count for more, but not through a fixed multiplier at first (see below)

**Circuits and training load.** Studies of supersets and circuits agree that they feel harder and produce more metabolic stress and muscle damage per set than straight sets, while the session is shorter and total volume is about the same. None of them gives a factor to multiply load by, and session load can go up or down depending on whether it is measured per minute or per session.

Two things already capture part of the extra cost. Strength load comes from Whoop strain, which is built from heart rate, so a circuit's higher heart rate already raises its score. The load per hour is also capped (strain cannot score more than an hour at threshold per hour), and since circuits pack the same work into less time, that cap is what is most likely to undercount them.

- Lift the per-hour cap for the circuit portion of a session, so dense work is not clipped by its own shortness: circuit time is capped at IF 1.25 (the ceiling heart rate load already uses) instead of 1.0
- Do not add a multiplier at launch. A guessed factor on top of strain would count the heart rate twice
- Record each session's circuit share (fraction of working time spent in circuits), then compare next-morning Whoop recovery against sessions of similar strain. If circuits leave recovery consistently lower, add an uplift sized to that gap, starting no higher than 10%

## Sleep

Sleep sits beside training, not under it: what Whoop measures overnight, what the athlete did in the evening, and when to go to bed. It lives in Domestique because the Whoop data and the readiness rules that use it are already here.

**Data.** Keep everything Whoop scores for a sleep, not only time asleep and performance:

- Time in bed, awake, light, deep (slow wave), REM, and without data; disturbances and sleep cycles; respiratory rate
- Sleep performance, efficiency and consistency
- Whoop's sleep need, split into baseline, debt, recent strain and recent naps
- Naps are stored and marked as naps. A night is still the main sleep for its wake-up date, as now; naps show on that day but don't add to the night
- The raw Whoop sleep JSON is kept with the other raw files, so a field added later doesn't need a re-sync
- After the migration, one re-sync of the whole sleep history fills in the new fields for past nights

**Sleep screen.** Opened by tapping last night's sleep on Today; Trends gets a sleep panel that links to it. No new tab.

- Last night: a stage bar (awake, light, deep, REM), time asleep against need, efficiency, disturbances, respiratory rate against the athlete's norm, bed and wake times
- History over 2, 4 or 12 weeks: time asleep against need each night; bed and wake times, with how far they stray from their median in minutes
- Sleep debt: the last seven nights' shortfall against Whoop's baseline need. Baseline, not total need, because total need already includes debt
- Sleep and recovery, as plain medians with counts: next-morning recovery after nights more than an hour short of baseline need against the rest, and sleep after heavy training days (load at least 1.5 times fitness) against the rest. Each shows once both sides have five nights
- REST `/v1/sleep` and `/v1/sleep/trends`; MCP `get_sleep` (nights in a date range, with naps) and `get_sleep_trends` (regularity, debt, the comparisons)

**Evening log.** One tap per item, to see later what goes with a bad night.

- Items: caffeine after 2 pm, alcohol, late meal, screens in bed, stressed, ill
- Late training isn't asked: it's filled in when a workout ended within three hours of that night's bedtime
- A card on Today from 18:00 until noon the next day, saved against the evening's date. Every tap saves; "Nothing tonight" records a clear evening
- Only logged evenings count. An evening with no log is unknown, not clear, so it is never counted as "without"
- Once an item has eight logged evenings with it and eight without, the Sleep screen shows the medians side by side: time asleep, efficiency, and next-morning recovery, with both counts. Numbers only, never a claim that one caused the other
- REST and MCP `save_evening` / `get_evening`

**Bedtime target.** On Today from 16:00: "Bed by 22:40", with one line on why ("Hard ride today, and 1.2 h short this week").

- Wake time: an optional wake time per weekday in Settings, otherwise the median wake time of the last 14 nights on the same kind of day (weekday or weekend). Settings shows that fallback under each day left blank (`GET /v1/wake-times` returns it as `usual`)
- Tonight's need: Whoop scores need only after the night, so it is estimated. Start from Whoop's latest baseline, add a third of the sleep debt as the Sleep screen counts it (the seven nights' shortfall against baseline, not Whoop's need-from-debt, which is only scored after a night), at most an hour, and 30 minutes after a heavy training day. These are starting values: each morning, compare the estimate with the need Whoop scored and tune them
- Time in bed is the need divided by the median efficiency of the last 14 nights. Bed by is the wake time minus that, to the nearest five minutes
- Stepped from habit: a target hours before the athlete's usual bedtime gets ignored, so Bed by starts 30 minutes before the usual bedtime (median of the last 14 nights) and moves 15 minutes earlier each week, counted from the first evening it was given, never earlier than the full-need time. The card says what it's stepping toward
- The target is advice. It doesn't change readiness, which still reads last night's sleep against the athlete's norm

**Decisions:**

- The Sleep screen measures against the athlete's usual need (Whoop's baseline): the headline, the nightly ticks, the averages and the debt. Whoop's whole need for a night, with its own allowance for recent short nights and training, is a note, so the screen never shows rival "need" figures side by side
- Nudges start in the app: the target and the evening card on Today. Under Outpost with push set up, the athlete can also turn on phone notifications for the bedtime target and the evening log, beside the day's call and a ride check-in (docs/outpost.md). Outpost holds the Web Push keys and the devices; Domestique only says what to send and when
- Build order: keep all of Whoop's data and re-sync; the Sleep screen and its REST/MCP; the evening log; the bedtime target
- Whoop is the only sleep source. Another source would go through the same table, with its own `source`

## iPhone App

A native iPhone app, also called Domestique, that reads the Whoop band itself, so the band keeps working when the Whoop subscription ends. Domestique replaces the Whoop app and Whoop's cloud: the app moves bytes, Domestique works out the numbers. The app is built; 5.0 decoding and the derived sleep and recovery are still to come. Its design is in docs/iphone-app.md.

**Bands.** WHOOP 4.0 and 5.0, both owned and tested.

- 4.0: the Bluetooth protocol is publicly documented under MIT (OpenStrap's `research` repo: framing, sync handshake, the 1 Hz record). Expected to work for as long as its firmware doesn't change, so it never reconnects to the Whoop app
- 5.0: same commands in a different envelope (8-byte header, CRC-16) and different record layouts. Firmware 50.43 and later reportedly withholds all data unless the band holds a WHOOP-signed membership token, which no one else can make, so the 5.0 may stop once the subscription ends. Its record layouts are worked out from our own captures, checked against the 4.0 worn at the same time
- OpenStrap is research, not a dependency. Its `protocol` and `analytics` code is AGPL and is never copied here; methods come from the published papers it cites

**Split of work.**

- The app holds the Bluetooth connection, runs the sync handshake and uploads raw frames. It decodes nothing beyond what the handshake needs, plus live heart rate
- Domestique decodes, stores and derives. Raw frames are kept like other raw files, so a better decoder can re-read old nights
- The app's screens are native (see Native Apps below); pairing and band status (connected, battery, on wrist, last sync) are iPhone-only. iPad builds the band code but never starts Bluetooth; the Mac app leaves it out

**Sync.**

- CoreBluetooth with background mode and state restoration: a pending connection to the paired band never times out, so iOS wakes the app when the band comes back in range, without the app being open
- On connect: set the band's clock, then drain its history. Each batch is written to the app's local store before it's acknowledged to the band; an unacknowledged batch is sent again, and draining never erases the band
- Uploads go to `POST /v1/band/frames` through Outpost with a personal access token kept in the Keychain (the phone must be on the tailnet). Frames wait on the phone until Domestique confirms them, and are kept 7 days after that
- Never send the band's destructive commands (flash erase, firmware load, persistent optical)

**Live heart rate.** While a strength session is open, the app turns on the band's realtime heart rate and shows it in the native logger and the session's Live Activity. This lifts the Web Bluetooth constraint under Visual Style inside the app; Safari stays as it is. Later: buzz the band when a rest ends.

**What Domestique derives**, each stored with `source = band` beside Whoop's, from published methods only:

- Heart rate every second, into the same stream as `POST /v1/hr`, so strength sets get heart rate straight from the band
- Workout load from heart rate (TRIMP onto the TSS scale), replacing the Whoop strain mapping
- Sleep: when asleep from wrist angle and motion, then stages from heart rate and motion. Time asleep, efficiency, bed and wake times
- Resting heart rate and HRV (RMSSD from beat-to-beat intervals in deep sleep), and a recovery score from HRV against the athlete's own baseline
- Not at first: steps (1 Hz motion can't count them), SpO2 and skin temperature (relative only), Whoop's sleep need

**Changeover.**

1. Now, while the subscription runs: wear the 5.0 on the Whoop app and the 4.0 on this app. Whoop's scores for the same nights and workouts are the reference for tuning Domestique's own
2. Today, the Sleep screen and readiness read `band` once it has 14 nights of baseline; until then, Whoop
3. When the subscription ends, the Whoop importer stops and its history stays. Move the 5.0 to this app if its firmware still sends data; otherwise keep the 4.0

**Build order:** the upload endpoint and 4.0 decoding in Go (done: `POST /v1/band/frames`, docs/band.md); the protocol core in Swift (done: `apple/BandKit`); the app with background sync; heart rate into strength sets; sleep and recovery side by side with Whoop; 5.0 decoding.

**Decided:** the app lives in this repo, under `apple/`. Its screens are native, not the PWA in a web view. The 5.0 is the band on the Whoop subscription, so it's the reference during the side-by-side and the 4.0 runs on this app. The app is called Domestique (`net.domestique.app`). It keeps the band connected all day and drains it on every connect, whenever the app comes to the front, and on background refresh. If staying connected costs more than a day of band battery a week against the Whoop app, it connects only to drain.

## Native Apps

Native SwiftUI apps for iPhone, iPad and Mac cover everything the PWA does: Today, the strength logger, Workouts, Activities, Sleep, Trends, Gear, Ask and Settings. The PWA stays for Safari and any other browser. Both read the same `/v1` API; the apps sign in with a personal access token kept in the Keychain. They live under `apple/` (apple/README.md): the iPhone and iPad app, a widget extension, a native Mac app (not Catalyst), and the `DomestiqueKit` and `BandKit` Swift packages.

- Native platform conventions: a tab bar on iPhone, a sidebar on iPad and Mac, context menus, swipe actions, keyboard shortcuts, Dynamic Type and VoiceOver. DESIGN.md's tokens and type carry over; system chrome keeps the platform's own material. Links like `domestique://…` open the same screens
- Offline like the PWA: reads fall back to the last saved copy and say how old it is. Logged sessions and sets are saved on the device before the screen moves on, then wait in an outbox until the server has them
- The band is the iPhone's job. iPad and Mac never connect to it
- Widgets for today's readiness and plan, fed by a snapshot the app writes; they never call the server. Without the App Group they show "Open Domestique"
- A Live Activity for an open strength session, with Set done and Skip rest buttons that take the step in the app
- Siri and Shortcuts actions (start today's workout or a named one, check recovery, open a screen), and workouts and recent activities in Spotlight
- Local notifications per device for rest ends, bedtime and today's call, each off until turned on. Server push still covers browsers
- Mac: a full menu bar, a Settings window, Ask and a workout in their own windows, Activities as a sortable table, and drop-to-import for activity files. No Mac widgets
- You can delete any strength session after a confirmation, and edit the sets of one logged on another device. Resting heart rate is read-only; exercise names and muscle groups show what the API supports
- Route maps use MapKit

## Interfaces

- REST: list and query activities, streams, recovery, and training load
- MCP tools: get\_recent\_activities, get\_training\_load, get\_recovery, get\_activity\_detail, get\_sleep, get\_sleep\_trends
- Derived metrics: TSS, CTL, ATL, TSB computed from power data

## Additional Features

These features turn the store into a training tool, not just an archive.

1. **Workout templates and progression:** saved strength templates; the app pre-fills last session's weights and suggests the next increase.
2. **Combined training load:** one fatigue model across rides (TSS from power) and strength (Whoop strain mapped to a load score), feeding CTL, ATL, and TSB. One goal event at a time: a date within a year, a name, and the form wanted on the day (TSB +5 to +15 unless set). The model runs forward from yesterday through the planned rides (their TSS target, or an estimate from length and intensity) and planned lifts (the median load of the last eight weeks' sessions), today's planned ride counting until a ride that day lasts 80% of it; days with nothing planned count as rest, and the goal says how many. A week where fitness climbs more than 7 is a steep build. From 14 days out Today's call frames the taper, and in the last 7 days it never calls for a heavier top set. The form projected for the day is kept once each at 8 to 14 days out, 2 to 7, and the day before, and after the day it is set against the form there was.
3. **Recovery-aware planning:** pull the morning Whoop recovery score and flag days to reduce intensity or swap sessions.
4. **PRs and trends:** power curve PRs, lift PRs, estimated one-rep max, and long-term trend charts. Aerobic durability on steady rides of 50 minutes or more after a 10-minute warm-up: efficiency factor (normalised power per beat) and Pw:HR decoupling (how far power per beat falls from the first half to the second; under 5% reads as durable). Rides more variable than VI 1.15 aren't read. Trends compares endurance rides (IF 0.80 or under) over the last 4 weeks against weeks 5 to 12, as medians with counts, once each side has three rides. Planned rides are set against the day's longest ride: ridden as planned when it lasts at least 80% of the planned time at the planned intensity, read from the whole ride's intensity factor with power (edges at 0.60, 0.76 and 0.82) or its average heart rate as a share of max without (0.65, 0.75, 0.80). Threshold and VO2 max count as one, since a whole ride's numbers can't tell them apart. Today ticks a planned ride off, and the leg-day warning counts it ridden, only once the day's longest ride lasts 80% of the planned time; a shorter one shows its check and leaves the plan open. Ride Detail shows the time in the planned intensity's zone; Trends counts the last 4 and 12 weeks: as planned, harder, easier, cut short and missed. Each exercise has one muscle group (legs, posterior chain, push, pull, core), suggested from its name for common lifts and changeable beside exercise aliases. A session with 6 or more working sets of legs and posterior chain is a leg day. Today warns when a lifted leg day falls the day before a planned threshold or VO2 max ride, or a hard ride (IF 0.82 or more) the day before a planned leg day, and offers the first day in the next week to move one of them to; a hard ride and lifting on the same day are left alone. Trends counts working sets by group each week and sets the hard planned rides ridden the day after a leg day against the rest, as medians with counts, never as a cause.
   A planned indoor ride can point at a Zwift route and a number of laps (1 to 20, loops only). The plan then carries the distance and climbing, the free-ride lead-in counted once, and Today, the rides coming up and Ride Detail show them. Its length starts as an estimate the athlete can change: every 100 m of climbing counts as 2.5 km more flat road, at the median speed of their indoor rides over the last 12 weeks (30 km/h until there are three). A ride on a route is as planned only when it also matches it: at least 80% of the distance, and climbing from 70% to 150% of the route's, give or take 30 m and allowing for riding on afterwards. What wasn't recorded isn't judged. The check gives both figures against the route's, and Trends counts a ride at the right intensity that missed the route as off the planned route. The route list opens on the routes that fit the ride's length, with the laps that bring each closest to it. Because that is an estimate, an indoor ride covering 80% of the route's distance counts as ridden too, as long as it lasts half the planned time. Rides with no altitude recorded don't count toward the speed. The routes are built in from zwift-data and refreshed with `make zwift-routes` at a pinned version.
5. **Offsite backups:** automated encrypted nightly backups of SQLite and raw files to an offsite target, with restore testing.
6. **Gear tracking:** bike and component mileage (chain, tires), chest strap battery reminders.
7. **Export:** standard FIT and CSV export of any activity or date range, so the data never locks in.

## Name

**Domestique.** In pro cycling, the domestique rides for the leader: fetches bottles, blocks the wind, does the unglamorous work. This app does the same with data. It fetches every ride and lift so the athlete only has to train. Repo and service name: `domestique`. Home screen label: Domestique (10 characters, fits iOS without truncation).

## Visual Style

Structured as a design context for impeccable. Direction: **Team Car**, the inside of a pro team car with race radio, a clipboard of splits, hand-painted race numbers, and tape on the dash.

**Users:** one athlete, mid-set, sweaty hands, phone on a bench or bar mount, reading the screen in under two seconds. Secondary: post-ride analysis on iPad or Mac.

**Brand personality:** loyal, precise, unflashy.

**Aesthetic direction:** dark graphite cabin, bone-white numerals, one signal color. Data-dense but calm. Utility over decoration.

**Anti-references:** Strava orange and social feeds; neon gradient fitness apps; purple-blue gradients; glassmorphism; identical icon card grids; badges, streak flames, and confetti.

**Design principles:**

1. Glanceable first: current set, target, and rest time readable at arm's length.
2. Numbers are the hero: large tabular numerals, small quiet labels.
3. One action per state during a workout, with tap targets of at least 56px in the bottom thumb zone.
4. Color carries meaning only: heart rate zones and the active state, never decoration.
5. Dark by default for the gym and pain cave, with a full light theme for daylight.

**Color tokens:**

| Token | Dark | Light | Use |
| --- | --- | --- | --- |
| bg | #16171A | #F4F1EA | App background |
| surface | #1F2126 | #FFFFFF | Panels, sheets |
| line | #2E3138 | #DDD8CC | Dividers, borders |
| text | #ECE8DF | #1B1C1F | Primary text, numerals |
| text-muted | #949AA3 | #63676E | Labels, metadata |
| signal | #F2C230 | #E6AC00 (fill), #7F5F00 (ink) | Active set, primary action, PRs |
| zone-1 | #7D8590 | #7D8590 | HR zone 1 |
| zone-2 | #4F8FD9 | #2F6FB9 | HR zone 2 |
| zone-3 | #45B07A | #2A8A57 | HR zone 3 |
| zone-4 | #F2A33A | #C67912 | HR zone 4 |
| zone-5 | #E5484D | #C8323A | HR zone 5 |

**Typography:**

- Numerals and display: Barlow Condensed, 600 to 700, tabular figures (race-number feel)
- UI and body: Public Sans, 400 to 600
- Timestamps and logs: IBM Plex Mono
- Scale: live numerals 96px, set targets 48px, headings 24px, body 16px, labels 12px uppercase with 0.08em tracking

**Layout and motion:** 8px grid, 16px side gutters, primary action anchored to the bottom. Rest timer is a full-width bar that drains. Motion only marks state changes (150ms set start and finish) and respects reduced motion. No shimmer skeletons.

**Key screens:**

1. Today: morning Whoop recovery, planned session, ease-off flag
2. Live Set: exercise, set X of Y, target reps and weight, one big log button
3. Rest: draining timer bar with next set preview
4. Session Summary: heart rate trace with each set shaded as a band
5. Ride Detail: route map, power, heart rate, cadence, merged source badges
6. Trends: fitness, fatigue, and form chart, power curve, lift PRs
7. Gear: component mileage and battery reminders

**Signature element:** the Session Summary trace. Each set appears as a shaded band over the heart rate line, like a stage profile with climbs marked. It shows effort and recovery per set at a glance.

**Constraint:** iOS Safari blocks Web Bluetooth, so the PWA in Safari shows no live heart rate. Heart rate attaches to sets after the band or Whoop syncs. The native app shows it live (Band App).

## Security

- OAuth tokens stored in macOS Keychain
- Service bound to localhost or Tailscale only

## Migration Off Strava

- One-time import of Strava bulk export archive into the same store
- Run in parallel with Strava until the data matches, then stop uploads

## Decided

Questions left open in the first draft, and how the build settled them.

- **Clock drift between the phone and Whoop when aligning sets.** Every API response carries the server's time, and the phone estimates its offset from each quick round trip (median of the last seven). The offset goes up with the session, and ingest moves the set times onto server time before matching them against Whoop's heart rate. Whoop's own timestamps are taken as true.
- **Maps for rides.** Ride Detail draws GPS rides on MapLibre with OpenFreeMap tiles (no key, no tracking), loaded only when a ride has a route. Made-up Zwift worlds use Zwift's own map instead; offline, the route still draws on a plain background.
- **A web dashboard in v2.** Not needed: the PWA is the dashboard, with Trends, Activities and Gear alongside the strength flow.
- **Load for Whoop strength sessions.** Strain maps onto the TSS scale (strain 14 is about an hour at threshold), capped at an hour at threshold per hour; circuits raise the cap toward the heart-rate ceiling. Ride TSS from power wins when there is enough of it, and entries judged stray carry no load.
