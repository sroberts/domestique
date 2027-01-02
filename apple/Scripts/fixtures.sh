#!/bin/sh
# Captures the demo server's JSON into DomestiqueCore's test fixtures, so the
# native models are checked against what Go really sends. Run from the repo
# root: apple/Scripts/fixtures.sh. Needs Go, Node (for `make build`), curl, jq
# and sqlite3.
#
# The demo fills recovery, plans and templates only, so before capturing this
# seeds the rest through the API the apps use: two lifting sessions on one day,
# a ride recorded twice (so it merges and has versions), gear, ride plans, an
# evening log, a check-in and wake times. Sleep has no write API (it comes from
# Whoop), so a fortnight of nights goes straight into the database. Everything
# is generated: nothing personal ends up in the repo.
set -eu

root=$(cd "$(dirname "$0")/../.." && pwd)
out="$root/apple/DomestiqueKit/Tests/DomestiqueCoreTests/Fixtures"
port=${PORT:-8099}
base="http://127.0.0.1:$port"

cd "$root"
make build

data=$(mktemp -d)
OUTPOST_STORAGE_DIR="$data" DOMESTIQUE_DEMO=1 DOMESTIQUE_DEMO_HR_DELAY=0 \
    ./bin/domestique --port "$port" >"$data/server.log" 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; rm -rf "$data"' EXIT INT TERM

i=0
until curl -fsS "$base/up" >/dev/null 2>&1; do
    i=$((i + 1))
    if [ "$i" -gt 100 ]; then
        echo "server did not come up; log follows" >&2
        cat "$data/server.log" >&2
        exit 1
    fi
    sleep 0.2
done

# at DAYS_AGO HOUR: epoch seconds of that local hour, BSD or GNU date.
at() {
    date -v-"$1"d -v"$2"H -v0M -v0S +%s 2>/dev/null || date -d "$1 days ago $2:00" +%s
}
day() {
    date -v-"$1"d +%Y-%m-%d 2>/dev/null || date -d "$1 days ago" +%Y-%m-%d
}

# send METHOD PATH JSON: a write the apps make; fails loudly on a 4xx.
send() {
    curl -fsS -X "$1" -H 'Content-Type: application/json' --data "$3" "$base$2" >/dev/null
}

today=$(day 0)
yesterday=$(day 1)
now_ms=$(($(date +%s) * 1000))

# ---- Seed ---------------------------------------------------------------------

# A ride, recorded by two head units: 75 minutes at 1 Hz with power, heart
# rate, cadence and a loop of GPS.
ride_start=$(at 1 7)
tcx() { # tcx START_EPOCH DEVICE POWER_OFFSET > file
    awk -v start="$1" -v device="$2" -v off="$3" '
    function utc(t,  s, z, era, doe, yoe, y, doy, mp, d, m) {
        s = t % 86400; z = int(t / 86400) + 719468; era = int(z / 146097); doe = z - era * 146097
        yoe = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365)
        y = yoe + era * 400; doy = doe - (365 * yoe + int(yoe / 4) - int(yoe / 100))
        mp = int((5 * doy + 2) / 153); d = doy - int((153 * mp + 2) / 5) + 1
        m = mp < 10 ? mp + 3 : mp - 9; if (m <= 2) y++
        return sprintf("%04d-%02d-%02dT%02d:%02d:%02dZ", y, m, d, int(s / 3600), int(s % 3600 / 60), s % 60)
    }
    BEGIN {
        pi = 3.14159265; n = 4500; dist = 0
        printf "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        printf "<TrainingCenterDatabase xmlns=\"http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2\">"
        printf "<Activities><Activity Sport=\"Biking\"><Id>%s</Id><Lap StartTime=\"%s\"><Track>\n", utc(start), utc(start)
        for (i = 0; i < n; i++) {
            a = 2 * pi * i / n
            speed = 8 + 1.5 * sin(a * 7)
            dist += speed
            power = int(185 + off + 45 * sin(a * 11) + 20 * sin(a * 3))
            hr = int(128 + 14 * (i / n) + 8 * sin(a * 11))
            printf "<Trackpoint><Time>%s</Time><Position><LatitudeDegrees>%.6f</LatitudeDegrees>", utc(start + i), 46.2 + 0.05 * sin(a)
            printf "<LongitudeDegrees>%.6f</LongitudeDegrees></Position><AltitudeMeters>%.1f</AltitudeMeters>", 7.3 + 0.07 * cos(a), 420 + 60 * sin(a * 2)
            printf "<DistanceMeters>%.1f</DistanceMeters><HeartRateBpm><Value>%d</Value></HeartRateBpm><Cadence>%d</Cadence>", dist, hr, 86 + 4 * sin(a * 5)
            printf "<Extensions><TPX><Speed>%.2f</Speed><Watts>%d</Watts></TPX></Extensions></Trackpoint>\n", speed, power
        }
        printf "</Track></Lap><Creator><Name>%s</Name></Creator></Activity></Activities></TrainingCenterDatabase>\n", device
    }'
}
tcx "$ride_start" "Garmin Edge 530" 0 >"$data/ride-edge.tcx"
tcx $((ride_start + 4)) "Wahoo ELEMNT BOLT" 3 >"$data/ride-bolt.tcx"

# Gear first, so the ride lands on the default bike.
send PUT /v1/gear/bikes/bike-road '{"id":"bike-road","name":"Road bike","aliases":["Road"],"default_ride":true,"default_virtual":false,"start_distance_m":1200000,"retired":false}'
send PUT /v1/gear/components/comp-chain "{\"id\":\"comp-chain\",\"bike_id\":\"bike-road\",\"kind\":\"chain\",\"name\":\"\",\"installed_at\":$((now_ms - 60 * 86400000)),\"removed_at\":null,\"replace_at_m\":3000000,\"start_distance_m\":0,\"replaced_by\":null,\"replaces\":\"\"}"
send PUT /v1/gear/sensors/sensor-strap "{\"id\":\"sensor-strap\",\"name\":\"Chest strap\",\"kind\":\"hr_strap\",\"device_match\":\"\",\"battery_at\":$((now_ms - 90 * 86400000)),\"battery_life_h\":300,\"retired\":false}"

# Plans: yesterday's ride (met by the recording), and one today.
send PUT "/v1/ride-plans/$yesterday" '{"date":"","name":"Endurance spin","kind":"outdoor","duration_min":75,"tss":60,"intensity":"endurance","notes":"Keep it steady."}'
send PUT "/v1/ride-plans/$today" '{"date":"","name":"Tempo","kind":"indoor","duration_min":60,"tss":70,"intensity":"tempo","notes":""}'

curl -fsS -F "file=@$data/ride-edge.tcx;filename=ride-edge.tcx" -F "file=@$data/ride-bolt.tcx;filename=ride-bolt.tcx" \
    "$base/v1/imports" >"$data/upload.json"

# A workout with a circuit of rounds and an AMRAP with a time cap.
send PUT /v1/templates/circuit-a '{"id":"circuit-a","name":"Circuit A","exercises":[
    {"name":"Kettlebell swing","sets":[{"reps":15,"weight_kg":24}],"rest_seconds":0,"circuit":"a"},
    {"name":"Push-up","sets":[{"reps":12,"weight_kg":0}],"rest_seconds":90,"circuit":"a"},
    {"name":"Goblet squat","sets":[{"reps":10,"weight_kg":20}],"rest_seconds":0,"circuit":"b","amrap":true,"cap_seconds":600},
    {"name":"Plank","sets":[{"reps":1,"weight_kg":0}],"rest_seconds":30,"circuit":"b","amrap":true,"cap_seconds":600}],
    "circuits":[{"key":"a","rounds":3,"round_rest_seconds":90}],"updated_at":0}'

# Two lifting sessions on one day, from the demo's Lower A; the second
# is short, so the summary offers to merge them.
tid=lower-a
plan=$(curl -fsS "$base/v1/templates/$tid" | jq -c .exercises)
lift() { # lift ID START_EPOCH EXERCISES_TO_LOG
    started=$(($2 * 1000))
    sets=$(printf '%s' "$plan" | jq -c --arg sid "$1" --argjson t0 "$started" --argjson n "$3" '
        [to_entries[:$n][] | .key as $ei | .value as $ex | $ex.sets | to_entries[] |
         {exercise_index: $ei, exercise_name: $ex.name, set_index: .key,
          target_reps: .value.reps, target_weight_kg: .value.weight_kg,
          reps: .value.reps, weight_kg: .value.weight_kg}] |
        to_entries | map(.value + {id: ($sid + "-s" + (.key | tostring)), session_id: $sid,
          started_at: ($t0 + 60000 + .key * 180000), ended_at: ($t0 + 60000 + .key * 180000 + 40000),
          updated_at: ($t0 + 60000 + .key * 180000 + 40000)})')
    count=$(printf '%s' "$sets" | jq length)
    finished=$((started + 60000 + count * 180000))
    send PUT "/v1/sessions/$1" "{\"id\":\"$1\",\"template_id\":\"$tid\",\"name\":\"Lower A\",\"plan\":$plan,\"started_at\":$started,\"finished_at\":null,\"strain\":null,\"updated_at\":$started,\"clock_offset_ms\":120}"
    printf '%s' "$sets" | jq -c '.[]' | while read -r s; do
        send PUT "/v1/sets/$(printf '%s' "$s" | jq -r .id)" "$s"
    done
    send PUT "/v1/sessions/$1" "{\"id\":\"$1\",\"template_id\":\"$tid\",\"name\":\"Lower A\",\"plan\":$plan,\"started_at\":$started,\"finished_at\":$finished,\"strain\":null,\"updated_at\":$finished,\"clock_offset_ms\":120,\"hr_shift_ms\":null}"
}
lift sess-demo-a "$(at 1 17)" 3
lift sess-demo-b "$(at 1 19)" 1

ride=$(jq -r '.results[0].result.activity_id' "$data/upload.json")
send PUT "/v1/activities/$ride/checkin" '{"effort":"moderate","legs":"normal","plan":"as_planned","pain":"niggle","where":["knee"],"fuel":"good","notes":"Felt fine."}'
send PUT "/v1/evenings/$yesterday" '{"items":["caffeine","screens"]}'
send PUT "/v1/evenings/$today" '{"items":["late_meal"]}'
send PUT /v1/wake-times '{"wake_times":{"mon":"06:30","tue":"06:30","wed":"06:30","thu":"06:30","fri":"06:30"}}'
send PUT "/v1/exercise-groups/Back%20squat" '{"group":"legs"}'
send PUT /v1/notifications '{"call":true,"bedtime":true,"checkin":false,"evening":true,"evening_at":"21:30"}'

# A fortnight of nights, the way the Whoop importer stores them.
db="$data/db/domestique.sqlite"
n=1
while [ "$n" -le 14 ]; do
    wake=$(at $((n - 1)) 6)
    bed=$((wake - 28800 - (n % 3) * 900))
    asleep=$((25200 - (n % 4) * 1200))
    sqlite3 "$db" "INSERT INTO sleep (id, date, start_at, end_at, asleep_s, performance, source, nap, in_bed_s, awake_s,
        light_s, deep_s, rem_s, no_data_s, disturbances, cycles, respiratory_rate, efficiency, consistency,
        need_baseline_s, need_debt_s, need_strain_s, need_nap_s)
        VALUES ('whoop:night-$n', '$(day $((n - 1)))', $((bed * 1000)), $((wake * 1000)), $asleep, $((70 + n)), 'whoop', 0,
        $((wake - bed)), $((wake - bed - asleep)), $((asleep / 2)), $((asleep / 5)), $((asleep - asleep / 2 - asleep / 5)), 0,
        $((8 + n % 5)), 4, 14.6, $((88 + n % 6)), $((70 + n)), 27000, 1200, 600, 0);"
    n=$((n + 1))
done
nap=$(at 1 14)
sqlite3 "$db" "INSERT INTO sleep (id, date, start_at, end_at, asleep_s, performance, source, nap, in_bed_s, awake_s,
    light_s, deep_s, rem_s, no_data_s) VALUES ('whoop:nap-1', '$yesterday', $((nap * 1000)), $(((nap + 1800) * 1000)),
    1500, NULL, 'whoop', 1, 1800, 300, 900, 300, 300, 0);"
sqlite3 "$db" "INSERT INTO steps (id, date, start_at, end_at, steps, source, updated_at)
    VALUES ('whoop:cycle-1', '$today', $(($(at 0 6) * 1000)), NULL, 6420, 'whoop', $now_ms);"

# The demo's heart rate arrives on the next read of each summary.
curl -fsS "$base/v1/sessions/sess-demo-a/summary" >/dev/null
curl -fsS "$base/v1/sessions/sess-demo-b/summary" >/dev/null
sleep 3 # training load recalculates two seconds after the last import

# ---- Capture ------------------------------------------------------------------

mkdir -p "$out"
rm -f "$out"/*.json

# get NAME PATH [-c]: saves the answer as NAME.json, pretty-printed unless -c
# (the streams run to thousands of numbers). Tokens are random per run; a
# fixed stand-in keeps the fixtures stable.
get() {
    curl -fsS "$base$2" | jq ${3:-} '(.. | objects | select(has("webhook_token")) | .webhook_token) |= "demo-webhook-token"
        | (.. | objects | select(has("redirect_base")) | .redirect_base) |= "https://domestique.example.ts.net"' >"$out/$1.json"
    echo "captured $1 <- $2"
}

get today "/v1/today?date=$today"
get me /v1/me
get notifications /v1/notifications
get athlete /v1/athlete
get recovery /v1/recovery
get connections /v1/connections
get imports /v1/imports
get load "/v1/load?days=42"
get trends /v1/trends
get week-note /v1/week-note
get sleep /v1/sleep
get sleep-trends "/v1/sleep/trends?weeks=4"
get bedtime "/v1/bedtime?date=$today"
get wake-times /v1/wake-times
get evening "/v1/evenings/$yesterday"
get checkin-pending /v1/checkin/pending
get templates /v1/templates
get exercises /v1/exercises
get exercise-aliases /v1/exercise-aliases
get exercise-groups /v1/exercise-groups
get plan "/v1/plans/$today"
get ride-plans "/v1/ride-plans?from=$(day 6)"
get ride-plan "/v1/ride-plans/$today"
get sessions /v1/sessions
get merges "/v1/sessions/merged?since=0"
get gear /v1/gear
get gear-suggestions /v1/gear/suggestions
get activities /v1/activities
get summary /v1/sessions/sess-demo-a/summary -c
get session-checkin /v1/sessions/sess-demo-a/checkin
get activity-ride "/v1/activities/$ride" -c
get activity-checkin "/v1/activities/$ride/checkin"
get activity-bike "/v1/activities/$ride/bike"
lift=$(jq -r '[.activities[] | select(.sport == "strength")][0].id' "$out/activities.json")
get activity-strength "/v1/activities/$lift" -c
get template /v1/templates/lower-a
get template-circuit /v1/templates/circuit-a
get prescribed "/v1/templates/lower-a/prescribed?date=$today"

# Answers to writes, which the apps read back.
curl -fsS -X POST -H 'Content-Type: application/json' --data '{"with":"sess-demo-b"}' \
    "$base/v1/sessions/sess-demo-a/merge?dry_run=1" | jq . >"$out/merge-preview.json"
echo "captured merge-preview"
jq . "$data/upload.json" >"$out/upload.json"
echo "captured upload"

rm -f "$out/.gitkeep"
