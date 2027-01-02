# Review flows

Walked by the web-app-review pipeline against a running Domestique (default
`http://127.0.0.1:8099`, phone viewport 390×844 unless noted). Data: the dev
history in the scratch storage dir, or any store with rides and strength
sessions. Each step lists its expected outcome.

## 1. Today briefing
1. Open `/`. → Wordmark, date, a readiness card (title + one-sentence detail), recovery score with band swatch, HRV and resting HR.
2. Scroll. → Training load: fitness, fatigue, form numbers; Mon–Sun bars with legend, then Steps (Whoop's whole-day count, "N by HH:MM" while the day is still counting; on its own in the side column when there's no load; absent when Whoop has no count); planned session sheet with per-lift change notes; three latest activities. The vitals under the verdict (HRV, Resting, Sleep) sit on one line at 375 and 390.
3. → Primary "Start <plan>" button sits above the tab bar; no horizontal scroll. From 21:00 it's an outlined button on a solid ground (the Tonight log has the evening), not signal yellow.
4. At 1024 wide with nothing for the side column (no load, no steps, no latest). → One column; the Start button is as wide as the plan.

## 2. Live strength session
1. From Today, tap "Start <plan>". → `/session/<id>`: exercise name, set ladder, plate "1 of N", target reps × weight, "Start set". Tab bar hidden.
2. Tap "Start set". → Plate ringed in signal colour, "In set" timer counting.
3. Tap "Finish set". → Rest screen: countdown, draining bar, "Logged" line at target with a "Fix" button, "Next" preview.
4. Tap "Fix", then "−" reps and "+" weight. → Values change; "Target was …" note; next targets carry the new weight.
5. Tap "End" → sheet titled "End early?": "Finish session now" (primary; "Leave without saving" when no set is logged), one plan change ("Skip the rest of …") or, in a circuit with both, "Change the plan ›" which swaps the sheet for "End … after N rounds", "Skip the rest of …" and "Back" (no End circuit in its last round), red-outlined "Discard session (N sets)" while the session is short (first tap arms it with a warning sign for 4 s, second discards), and a quiet "Keep going" ("Not yet" after the last set), focused. Escape closes it.
6. Repeat start/finish until "Finish session"; tap it. → `/session/<id>/summary` with sets table; heart-rate trace or "Heart rate arrives when your watch syncs." state.

## 3. Activities list
1. Open `/activities`. → Filter chips (All, Rides, Strength, Other), weeks with totals, rows with name, meta line, TSS + NP/HR.
2. Tap "Rides". → Only rides and indoor rides.
3. Scroll to the end, tap "Show older" if present. → Older weeks append.

## 4. Ride detail
1. Open an outdoor ride from the list. → Name, meta, source badges, route map with start/end markers, stat grid, load note.
2. Move the pointer across "Over the ride". → Crosshair in every panel, readouts show values, a marker moves on the map.
3. → Power curve vs "Best before" with legend; time in power zones; time in HR zones; "Recorded by" list.
4. Open an indoor ride recorded by Zwift and Wahoo. → A Combined / Wahoo / Zwift switch and a "Versions, 2 recordings" table.

## 5. Trends
1. Open `/trends`. → Fitness/fatigue/form chart with legend and end labels; range control (3 months, 6 months, 1 year).
2. Tap "1 year". → Chart redraws with a longer range.
3. → Weekly load stacked bars with legend; power curve (90 days vs all time) with bests list; FTP by month; lifts with estimated 1RM.

## 6. Settings
1. Open `/settings`. → Connections (Whoop, Wahoo) with status and setup instructions; Import file picker; Thresholds form; heart-rate instructions; Appearance.
2. Enter an FTP override and Save. → "Saved. Every activity has been rescored." Clear it and Save again to restore detection.
3. Tap "Use light theme". → Whole app switches to the light theme; choice persists across reload.

## 7. Offline
1. Load `/` online, then go offline and reload. → App shell loads from the service worker; "No connection. Showing today as of …" notice; status reads "Offline".
2. Start a session and log a set offline. → Set is kept; status shows it waiting; going back online syncs it.

## 8. Sleep screen
1. On Today, tap last night's sleep figure (link with a chevron, shown when there's a sleep for today). → `/sleep`, Back reads "Today".
2. → Header "Night to <day> · bed–wake · N% of need (Whoop)"; time asleep "of X needed" with why need is what it is; stage bar (awake, light, deep, REM) with each stage named and timed, deep and REM against "usual"; efficiency, breathing, disturbances, cycles.
3. Tap "4 weeks", then "12 weeks". → Asleep-against-need bars with a need tick per night; Bed and wake chart over the usual window with usual bedtime/wake "give or take"; hover or tap a night reads it out.
4. → Sleep debt for the last 7 nights; Sleep and recovery comparisons (or "Shows once there are 5 nights each way"); Evenings section; no horizontal scroll at 390.
5. Open `/trends`. → A "Sleep, last 2 weeks" row (a night, needed, short this week) that opens `/sleep`.

## 9. Evening log
1. On Today between 18:00 and 12:00, scroll to "Tonight" (or "Last night" after 04:00). → Six chips and "Nothing tonight", every row the same height.
2. Tap two chips. → Each toggles and saves ("Logged"); reload keeps them.
3. "Nothing tonight" is disabled while any chip is ticked (a stray tap mustn't wipe the evening). Untick both, then tap it. → Logged as a clear evening ("Logged: nothing").
4. Open `/sleep`. → Evenings section counts logged evenings; items with 8 each way show a with/without table, the rest a "Still gathering" line.

## 10. Bedtime and wake times
1. On Today between 16:00 and 04:00. → "Bed by HH:MM to wake at HH:MM", why, and sleep/time in bed; after the bedtime has passed, "Gone by …" and the time left before waking.
2. Open `/settings`, Wake times: each blank day shows "Usual" and a time under it. Set Monday to 06:15 and Save. → "Saved."; Monday's note is gone; `GET /v1/wake-times` has mon 06:15; clearing it and saving removes it and the note returns.

## 11. AMRAP circuit
1. Open `/workouts`, open a workout, edit it so two adjacent exercises are linked as a circuit (link button between them). → Circuit header with Rounds and Rest between rounds steppers and an "As many rounds as possible (AMRAP)" checkbox.
2. Tick AMRAP. → A "Time cap, min" stepper (None) takes the Rounds stepper's place; each exercise in the circuit drops to one set; Rest between rounds stays. Untick → the earlier rounds come back as they were. Tick again and save.
3. → `/workouts` card for it reads "N sets + AMRAP · M+ min" (just "AMRAP" when the whole workout is the circuit).
4. Start it and reach the circuit. → Plate shows the round number with "AMRAP" beside it (no "of N"); position line on the round's last exercise reads "then rest" (or "then round N" with no round rest).
5. Finish every exercise of a round. → The next round lines up on its own (no "Add round" button); rest screen offers "End Circuit X after N rounds".
6. Tap it. → The session moves on to what follows the circuit; finishing the session shows no "Ended early" for the AMRAP; the summary lists "Circuit X · Round N" with no total.
7. Give the AMRAP a time cap (Time cap stepper, e.g. 3 min) and save. → Its card reads "N sets + AMRAP 3 min · about M min".
8. Start it and reach the circuit. → Before its first set, "Time cap 3:00 from the first set"; once a set starts, "Time left" counts down.
9. Let the cap run out mid-set. → "Time · finish this set" with a buzz; on Finish set the circuit ends ("Time: Circuit X ended." with Undo). Undo → the circuit is back, with no clock, until it's ended by hand; its score then shows the time it really took.
10. Finish. → "N rounds of Circuit X in 3:00" under "All sets in."; the summary reads "Circuit X · AMRAP 3:00 · N rounds in 3:00".

## 12. Ride on a Zwift route
1. On Today, tap "Plan a ride", then "Choose a route". → Search is focused; a list of routes, each with distance, climbing and about how long; the rest of the form waits until it closes. It opens on "Fits N min" (Length), with loops given the laps that fit; routes planned in the last two months come first, marked "planned lately"; event-only routes come last. Flattest and Hilliest put routes near that length first. Escape closes the list, not the sheet.
2. Search "jungle", tap Jungle Circuit. → The ride is named "Jungle Circuit in Watopia", the card shows distance and climbing, Length follows the estimate, focus is on "Change route".
3. Laps "+" twice. → 3 laps; distance, climbing and Length go up; the sheet stays open.
4. Type a Length, then change laps. → Length stays as typed, and "Use N min" offers the estimate.
5. Tap Outdoor, then Indoor. → The route goes and comes back with its laps. "Remove route" puts back the name and 60 min.
6. Plan it for a later day. → "Rides coming up" shows the route's line in full under the name, with no horizontal scroll at 320.
7. Plan a route for today, before riding. → Today shows distance, climbing and time as large figures.
8. Open a ride planned on a route and ridden that day. → Distance and Climbing read "34.0 of 29.5 km" and "250 of 266 m"; the line under "Planned" gives both. A ride with far less climbing than the route, or short of its distance, isn't "Ridden as planned".
