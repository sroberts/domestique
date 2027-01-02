# MCP

Domestique serves the Model Context Protocol over Streamable HTTP at one path, `/mcp`, on the same loopback port as the REST API ([internal/mcp/mcp.go](../internal/mcp/mcp.go)). The tools run through the same handlers as the app, so they return what the screens show.

## Connecting

- **Under Outpost:** `mcp = true` in `outpost.toml` makes Outpost route its portal to `/mcp`. Point your MCP client at the address Outpost gives the service, for example `https://domestique.<your-tailnet>.ts.net/mcp`.
- **Locally:** `make run`, then `http://127.0.0.1:8099/mcp`.

## Auth

Domestique listens only on `127.0.0.1`. When Outpost runs its login gateway (`OUTPOST_AUTH=gateway`), every request, `/mcp` included, needs a valid identity token issued for this service (`OUTPOST_SERVICE`). Without the gateway, requests are accepted only for local host names and those in `DOMESTIQUE_PUBLIC_URL` or `DOMESTIQUE_ALLOWED_HOSTS`, which stops DNS rebinding ([internal/auth/gateway.go](../internal/auth/gateway.go)).

## Tools

Read-only tools carry the `readOnlyHint` annotation. The app's own Ask screen offers the model only the read-only ones.

| Tool | Read-only | What it does |
|---|---|---|
| `get_today` | yes | Today at a glance: morning recovery (Whoop), last night's sleep, steps so far (Whoop, all day, not only workouts), training form (fitness/fatigue/form), and more. |
| `get_recent_activities` | yes | Activities (rides, indoor rides, strength, runs) newest first, merged across Wahoo, Zwift, Whoop, Strava and the app. |
| `get_activity_detail` | yes | One activity in depth: metrics (power, HR, cadence, ascent, and durability on a long steady ride), power curve against the athlete's prior best, time in power and HR zones, the day's planned ride against what was ridden, and more. |
| `get_week_note` | yes | The directeur sportif's note on one finished Monday-to-Sunday training week, written by the LLM Outpost provides from that week's load, lifting, recovery and sleep. |
| `get_training_load` | yes | Daily training load: TSS (split ride / strength / other), fitness (CTL, 42-day), fatigue (ATL, 7-day), form (TSB) and hours, plus the athlete's current FTP, and more. |
| `get_recovery` | yes | Whoop morning recovery (score, HRV, resting HR), sleep (time asleep, sleep performance) and daily steps by day. |
| `get_sleep` | yes | Whoop nights and naps by wake-up date: time asleep, in bed and awake; light, deep (slow wave) and REM; disturbances, cycles, respiratory rate, efficiency, and more. |
| `get_sleep_trends` | yes | The athlete's sleep picture: last night with its naps and the norms from the 28 nights before (respiratory rate, deep, REM, efficiency); each night of the last 2, and more. |
| `get_evening` | yes | The athlete's evening log for a date: what they did before that night (caffeine after 2 pm, alcohol, late meal, screens in bed, stressed, ill). |
| `save_evening` | no | Log an evening from the athlete's words: every item that applied, or an empty list for a clear evening (nothing of note). |
| `get_trends` | yes | Long-term trends: power curve (all-time and last 90 days, with the ride that set each best), FTP by month, weekly volume for 26 weeks, lift PRs, aerobic durability over 12 weeks, planned rides against what was ridden over 4 and 12 weeks, and weekly sets by muscle group. |
| `get_gear` | yes | Bikes and their wearing parts (chain, tyres, cassette, brake pads): distance and hours on each, wear against the replace-at distance, and more. |
| `list_templates` | yes | Strength templates the athlete can be planned onto: exercises, sets, reps, weights and rest. |
| `save_template` | no | Create or replace a strength template. |
| `delete_template` | no | Delete a strength template. |
| `merge_strength_sessions` | no | Merge two finished strength sessions from the same day into one, when one workout was saved as two (say a circuit stopped after a round, then started again). |
| `plan_strength_session` | no | Plan a template for a date. |
| `get_checkin` | yes | How the athlete said a workout went (their check-in), the questions that fit it, and session RPE load (srpe = CR-10 effort x minutes). |
| `save_checkin` | no | Record how a workout went, from the athlete's answers in chat. |
| `plan_ride` | no | Plan a bike ride for a date (one per day, beside any strength session; planning again replaces it), on a Zwift route for some laps if given one. |
| `find_zwift_routes` | yes | Find Zwift cycling routes by name, world, distance or climbing, with about how long each takes the athlete, to plan with `plan_ride`. |
| `get_planned_rides` | yes | List the bike rides planned from a date (default today) to another (default two weeks on, at most 62 days). |
| `clear_planned_ride` | no | Remove the bike ride planned for a date. |
| `move_planned_workout` | no | Move the ride or strength session planned for one date to another, keeping it the same plan (a time block for it in a calendar moves too). |
| `get_goal` | yes | The goal event the athlete is training for, with the plan run forward to it: form on the day against the range wanted, the steepest week of the build, and the phase (build, taper, final week, day, past). |
| `set_goal` | no | Set the goal event: a date, a name, and the form wanted on the day (+5 to +15 unless said). |
| `clear_goal` | no | Remove the goal event. |
