package store

import (
	"context"
	"errors"
	"fmt"
)

// migrations are applied in order; the schema version lives in SQLite's
// user_version, inside the database itself, so a restored older directory is
// simply migrated forward again on next start.
var migrations = []string{
	// 1: strength MVP
	`
	CREATE TABLE templates (
		id         TEXT PRIMARY KEY,
		name       TEXT NOT NULL,
		exercises  TEXT NOT NULL,           -- JSON []Exercise
		updated_at INTEGER NOT NULL
	);
	CREATE TABLE plans (
		date        TEXT PRIMARY KEY,       -- YYYY-MM-DD, athlete's local date
		template_id TEXT NOT NULL REFERENCES templates(id)
	);
	CREATE TABLE recovery (
		date       TEXT PRIMARY KEY,
		score      INTEGER NOT NULL,
		hrv_ms     REAL NOT NULL,
		resting_hr INTEGER NOT NULL,
		source     TEXT NOT NULL
	);
	CREATE TABLE sessions (
		id          TEXT PRIMARY KEY,       -- client-generated UUID
		template_id TEXT NOT NULL,
		name        TEXT NOT NULL,
		plan        TEXT NOT NULL,          -- JSON []Exercise snapshot at start
		started_at  INTEGER NOT NULL,       -- epoch ms, device clock
		finished_at INTEGER,
		strain      REAL,
		updated_at  INTEGER NOT NULL
	);
	CREATE INDEX sessions_started ON sessions(started_at);
	CREATE TABLE sets (
		id               TEXT PRIMARY KEY,  -- client-generated UUID
		session_id       TEXT NOT NULL,
		exercise_index   INTEGER NOT NULL,
		exercise_name    TEXT NOT NULL,
		set_index        INTEGER NOT NULL,
		target_reps      INTEGER NOT NULL,
		target_weight_kg REAL NOT NULL,
		reps             INTEGER NOT NULL,
		weight_kg        REAL NOT NULL,
		started_at       INTEGER NOT NULL,
		ended_at         INTEGER NOT NULL,
		updated_at       INTEGER NOT NULL
	);
	CREATE INDEX sets_session ON sets(session_id, started_at);
	CREATE TABLE hr_samples (
		source TEXT NOT NULL,
		ts     INTEGER NOT NULL,            -- epoch ms
		bpm    INTEGER NOT NULL,
		PRIMARY KEY (source, ts)
	) WITHOUT ROWID;
	CREATE INDEX hr_ts ON hr_samples(ts);
	`,
	// 2: all activities, multi-source, with streams and raw file archive
	`
	CREATE TABLE raw_files (
		sha256      TEXT PRIMARY KEY,
		path        TEXT NOT NULL,          -- relative to the storage dir
		size        INTEGER NOT NULL,
		format      TEXT NOT NULL,          -- fit, gpx, tcx, json
		origin      TEXT NOT NULL,          -- where it came from (strava-export, watch:<dir>, wahoo-api, ...)
		imported_at INTEGER NOT NULL
	);
	CREATE TABLE activities (
		id             TEXT PRIMARY KEY,
		sport          TEXT NOT NULL,
		name           TEXT NOT NULL,
		start_at       INTEGER NOT NULL,    -- epoch ms
		elapsed_s      INTEGER NOT NULL,
		moving_s       INTEGER NOT NULL,
		distance_m     REAL NOT NULL DEFAULT 0,
		metrics        TEXT NOT NULL,       -- JSON activity.Metrics of the merged stream
		route          TEXT NOT NULL DEFAULT '',
		strain         REAL,
		session_id     TEXT,                -- strength session logged in the app
		ftp            INTEGER NOT NULL DEFAULT 0, -- FTP in force on the day (derived)
		tss            REAL NOT NULL DEFAULT 0,
		intensity      REAL NOT NULL DEFAULT 0,
		load_method    TEXT NOT NULL DEFAULT 'none', -- power | hr | strain | none
		updated_at     INTEGER NOT NULL
	);
	CREATE INDEX activities_start ON activities(start_at);
	CREATE UNIQUE INDEX activities_session ON activities(session_id) WHERE session_id IS NOT NULL;
	CREATE TABLE activity_sources (
		id           TEXT PRIMARY KEY,      -- e.g. strava:123456, fit:<sha256>, whoop:<uuid>
		activity_id  TEXT NOT NULL REFERENCES activities(id),
		source       TEXT NOT NULL,         -- wahoo, zwift, garmin, whoop, strava, app, device
		external_id  TEXT NOT NULL DEFAULT '',
		raw_sha256   TEXT,
		sport        TEXT NOT NULL,
		name         TEXT NOT NULL DEFAULT '',
		start_at     INTEGER NOT NULL,
		elapsed_s    INTEGER NOT NULL,
		moving_s     INTEGER NOT NULL DEFAULT 0,
		distance_m   REAL NOT NULL DEFAULT 0,
		device       TEXT NOT NULL DEFAULT '',
		has_power    INTEGER NOT NULL DEFAULT 0,
		has_hr       INTEGER NOT NULL DEFAULT 0,
		has_gps      INTEGER NOT NULL DEFAULT 0,
		extra        TEXT NOT NULL DEFAULT '{}', -- JSON: strain, route, description, ...
		imported_at  INTEGER NOT NULL
	);
	CREATE INDEX sources_activity ON activity_sources(activity_id);
	CREATE INDEX sources_start ON activity_sources(start_at);
	CREATE TABLE streams (
		source_id TEXT PRIMARY KEY REFERENCES activity_sources(id),
		data      BLOB NOT NULL             -- gzip JSON activity.Stream
	);
	CREATE TABLE athlete (
		key   TEXT PRIMARY KEY,             -- ftp_override, max_hr_override, rest_hr, ...
		value TEXT NOT NULL
	);
	CREATE TABLE sleep (
		id          TEXT PRIMARY KEY,
		date        TEXT NOT NULL,          -- wake-up date
		start_at    INTEGER NOT NULL,
		end_at      INTEGER NOT NULL,
		asleep_s    INTEGER NOT NULL,
		performance INTEGER,                -- Whoop sleep performance %
		source      TEXT NOT NULL
	);
	CREATE INDEX sleep_date ON sleep(date);
	CREATE TABLE sync_state (
		key   TEXT PRIMARY KEY,             -- e.g. whoop:cursor, watch:/path
		value TEXT NOT NULL
	);
	CREATE TABLE oauth_tokens (
		provider      TEXT PRIMARY KEY,     -- whoop, wahoo
		access_token  TEXT NOT NULL,
		refresh_token TEXT NOT NULL,
		expires_at    INTEGER NOT NULL,
		scope         TEXT NOT NULL DEFAULT ''
	);
	`,
	// 3: clock alignment between the phone's set timestamps and heart rate
	`
	ALTER TABLE sessions ADD COLUMN clock_offset_ms INTEGER NOT NULL DEFAULT 0; -- server minus device clock, measured on the phone
	ALTER TABLE sessions ADD COLUMN hr_shift_ms INTEGER;                       -- manual HR alignment; NULL = automatic
	`,
	// 4: gear. Distances and hours are computed from activities, never stored,
	// so reassigning a ride recomputes everything.
	`
	CREATE TABLE bikes (
		id               TEXT PRIMARY KEY,
		name             TEXT NOT NULL,
		aliases          TEXT NOT NULL DEFAULT '[]', -- JSON []string: names other apps use (Strava's gear name)
		default_ride     INTEGER NOT NULL DEFAULT 0, -- default bike for outdoor rides
		default_virtual  INTEGER NOT NULL DEFAULT 0, -- default bike for indoor and virtual rides
		start_distance_m REAL NOT NULL DEFAULT 0,    -- distance before Domestique knew of it
		retired          INTEGER NOT NULL DEFAULT 0,
		created_at       INTEGER NOT NULL,
		updated_at       INTEGER NOT NULL
	);
	CREATE TABLE components (
		id               TEXT PRIMARY KEY,
		bike_id          TEXT NOT NULL REFERENCES bikes(id),
		kind             TEXT NOT NULL,              -- chain, tyres, cassette, brake_pads, other
		name             TEXT NOT NULL DEFAULT '',
		installed_at     INTEGER NOT NULL,           -- epoch ms; rides from then on count
		removed_at       INTEGER,                    -- epoch ms; NULL while fitted
		replace_at_m     REAL NOT NULL DEFAULT 0,    -- 0 = no target
		start_distance_m REAL NOT NULL DEFAULT 0,
		replaced_by      TEXT,                       -- the component fitted in its place
		created_at       INTEGER NOT NULL,
		updated_at       INTEGER NOT NULL
	);
	CREATE INDEX components_bike ON components(bike_id);
	CREATE TABLE sensors (
		id             TEXT PRIMARY KEY,
		name           TEXT NOT NULL,
		kind           TEXT NOT NULL DEFAULT 'hr_strap',
		device_match   TEXT NOT NULL DEFAULT '',     -- device name substring; '' = any non-Whoop heart rate
		battery_at     INTEGER NOT NULL,             -- epoch ms the battery was replaced
		battery_life_h REAL NOT NULL,
		retired        INTEGER NOT NULL DEFAULT 0,
		created_at     INTEGER NOT NULL,
		updated_at     INTEGER NOT NULL
	);
	-- A manual choice of bike for one ride. No foreign key to activities: an
	-- activity can be merged away, and that must not fail on this table.
	CREATE TABLE activity_bikes (
		activity_id TEXT PRIMARY KEY,
		bike_id     TEXT,                            -- NULL = no bike (a hire bike, a spin class)
		updated_at  INTEGER NOT NULL
	);
	`,
	// 5: sessions merged into another (one workout saved as two). A phone
	// that still holds the merged-away session uploads to it; this sends
	// those uploads to the session it became, and tells phones to drop it.
	`
	CREATE TABLE merged_sessions (
		from_id   TEXT PRIMARY KEY,
		into_id   TEXT NOT NULL,
		merged_at INTEGER NOT NULL
	);
	`,
	// 6: planned rides, one per day beside the lifting plan.
	`
	CREATE TABLE ride_plans (
		date         TEXT PRIMARY KEY,           -- YYYY-MM-DD, athlete's local date
		name         TEXT NOT NULL,
		kind         TEXT NOT NULL,              -- indoor | outdoor
		duration_min INTEGER NOT NULL,
		tss          INTEGER NOT NULL DEFAULT 0, -- 0 = no target
		intensity    TEXT NOT NULL DEFAULT '',   -- recovery | endurance | tempo | threshold | vo2; '' = unsaid
		notes        TEXT NOT NULL DEFAULT '',
		updated_at   INTEGER NOT NULL
	);
	`,
	// 7: the athlete's check-in after a workout: how it felt, as fixed
	// values, so the questions can be reworded. Keyed by "session:<id>" for
	// sessions logged in the app (they exist before their activity does),
	// else by activity ID; activity and session merges move it along.
	`
	CREATE TABLE checkins (
		key        TEXT PRIMARY KEY,
		effort     TEXT NOT NULL DEFAULT '',  -- easy | moderate | hard | very_hard | all_out
		legs       TEXT NOT NULL DEFAULT '',  -- fresh | normal | heavy | dead
		plan       TEXT NOT NULL DEFAULT '',  -- more | as_planned | cut_short | couldnt
		pain       TEXT NOT NULL DEFAULT '',  -- none | niggle | pain
		pain_where TEXT NOT NULL DEFAULT '[]',-- JSON []string of body parts
		fuel       TEXT NOT NULL DEFAULT '',  -- good | low_energy | fuelled_badly
		notes      TEXT NOT NULL DEFAULT '',
		skipped    INTEGER NOT NULL DEFAULT 0,-- asked, and the athlete skipped it
		workout_at INTEGER NOT NULL,          -- epoch ms the workout started
		updated_at INTEGER NOT NULL
	);
	CREATE INDEX checkins_workout ON checkins(workout_at);
	`,
	// Everything Whoop scores for a sleep, and naps (kept, but not a night).
	`
	ALTER TABLE sleep ADD COLUMN nap              INTEGER NOT NULL DEFAULT 0;
	ALTER TABLE sleep ADD COLUMN in_bed_s         INTEGER NOT NULL DEFAULT 0;
	ALTER TABLE sleep ADD COLUMN awake_s          INTEGER NOT NULL DEFAULT 0;
	ALTER TABLE sleep ADD COLUMN light_s          INTEGER NOT NULL DEFAULT 0;
	ALTER TABLE sleep ADD COLUMN deep_s           INTEGER NOT NULL DEFAULT 0;
	ALTER TABLE sleep ADD COLUMN rem_s            INTEGER NOT NULL DEFAULT 0;
	ALTER TABLE sleep ADD COLUMN no_data_s        INTEGER NOT NULL DEFAULT 0;
	ALTER TABLE sleep ADD COLUMN disturbances     INTEGER;
	ALTER TABLE sleep ADD COLUMN cycles           INTEGER;
	ALTER TABLE sleep ADD COLUMN respiratory_rate REAL;   -- breaths a minute
	ALTER TABLE sleep ADD COLUMN efficiency       INTEGER; -- % of time in bed asleep
	ALTER TABLE sleep ADD COLUMN consistency      INTEGER; -- Whoop sleep consistency %
	ALTER TABLE sleep ADD COLUMN need_baseline_s  INTEGER; -- Whoop sleep need, by part
	ALTER TABLE sleep ADD COLUMN need_debt_s      INTEGER;
	ALTER TABLE sleep ADD COLUMN need_strain_s    INTEGER;
	ALTER TABLE sleep ADD COLUMN need_nap_s       INTEGER;
	`,
	// The evening log: what the athlete did before a night, one tap each.
	`
	CREATE TABLE evenings (
		date       TEXT PRIMARY KEY,           -- the evening; its night ends the next day
		items      TEXT NOT NULL DEFAULT '[]', -- JSON []string: caffeine, alcohol, late_meal, screens, stressed, ill
		updated_at INTEGER NOT NULL
	);
	`,
	// 10: the Outpost event bus (docs/bus.md). Plans get ids that survive a
	// move, assigned by trigger so every insert gets one. Triggers note
	// each plan whose card may have changed in card_dirty, and the start of
	// each workout added, moved or removed in activity_dirty (the day it
	// counts for depends on DOMESTIQUE_TZ, so Go works it out). The bus
	// loop turns both into outbox events. The triggers skip rows already
	// noted with NOT EXISTS, not INSERT OR IGNORE: an upsert's conflict
	// policy overrides the one in a trigger it fires.
	`
	ALTER TABLE ride_plans ADD COLUMN id TEXT NOT NULL DEFAULT '';
	UPDATE ride_plans SET id = 'ride-' || lower(hex(randomblob(8)));
	CREATE UNIQUE INDEX ride_plans_id ON ride_plans(id);
	ALTER TABLE plans ADD COLUMN id TEXT NOT NULL DEFAULT '';
	UPDATE plans SET id = 'lift-' || lower(hex(randomblob(8)));
	CREATE UNIQUE INDEX plans_id ON plans(id);

	CREATE TRIGGER ride_plans_new_id AFTER INSERT ON ride_plans WHEN NEW.id = ''
	BEGIN
		UPDATE ride_plans SET id = 'ride-' || lower(hex(randomblob(8))) WHERE date = NEW.date;
	END;
	CREATE TRIGGER plans_new_id AFTER INSERT ON plans WHEN NEW.id = ''
	BEGIN
		UPDATE plans SET id = 'lift-' || lower(hex(randomblob(8))) WHERE date = NEW.date;
	END;

	CREATE TABLE card_dirty (id TEXT PRIMARY KEY) WITHOUT ROWID;
	CREATE TABLE activity_dirty (at INTEGER PRIMARY KEY); -- epoch ms

	CREATE TRIGGER ride_plans_card_ins AFTER INSERT ON ride_plans WHEN NEW.id <> ''
	BEGIN INSERT INTO card_dirty (id) SELECT NEW.id WHERE NOT EXISTS (SELECT 1 FROM card_dirty WHERE id = NEW.id); END;
	CREATE TRIGGER ride_plans_card_upd AFTER UPDATE OF id, date, name ON ride_plans
	BEGIN INSERT INTO card_dirty (id) SELECT NEW.id WHERE NOT EXISTS (SELECT 1 FROM card_dirty WHERE id = NEW.id); END;
	CREATE TRIGGER ride_plans_card_del AFTER DELETE ON ride_plans
	BEGIN INSERT INTO card_dirty (id) SELECT OLD.id WHERE NOT EXISTS (SELECT 1 FROM card_dirty WHERE id = OLD.id); END;

	CREATE TRIGGER plans_card_ins AFTER INSERT ON plans WHEN NEW.id <> ''
	BEGIN INSERT INTO card_dirty (id) SELECT NEW.id WHERE NOT EXISTS (SELECT 1 FROM card_dirty WHERE id = NEW.id); END;
	CREATE TRIGGER plans_card_upd AFTER UPDATE OF id, date, template_id ON plans
	BEGIN INSERT INTO card_dirty (id) SELECT NEW.id WHERE NOT EXISTS (SELECT 1 FROM card_dirty WHERE id = NEW.id); END;
	CREATE TRIGGER plans_card_del AFTER DELETE ON plans
	BEGIN INSERT INTO card_dirty (id) SELECT OLD.id WHERE NOT EXISTS (SELECT 1 FROM card_dirty WHERE id = OLD.id); END;

	CREATE TRIGGER templates_card_name AFTER UPDATE OF name ON templates
	BEGIN INSERT INTO card_dirty (id) SELECT id FROM plans WHERE template_id = NEW.id AND id NOT IN (SELECT id FROM card_dirty); END;

	CREATE TRIGGER activities_card_ins AFTER INSERT ON activities
	BEGIN INSERT INTO activity_dirty (at) SELECT NEW.start_at WHERE NOT EXISTS (SELECT 1 FROM activity_dirty WHERE at = NEW.start_at); END;
	CREATE TRIGGER activities_card_upd AFTER UPDATE OF start_at, sport ON activities
	BEGIN
		INSERT INTO activity_dirty (at) SELECT OLD.start_at WHERE NOT EXISTS (SELECT 1 FROM activity_dirty WHERE at = OLD.start_at);
		INSERT INTO activity_dirty (at) SELECT NEW.start_at WHERE NOT EXISTS (SELECT 1 FROM activity_dirty WHERE at = NEW.start_at);
	END;
	CREATE TRIGGER activities_card_del AFTER DELETE ON activities
	BEGIN INSERT INTO activity_dirty (at) SELECT OLD.start_at WHERE NOT EXISTS (SELECT 1 FROM activity_dirty WHERE at = OLD.start_at); END;

	CREATE TRIGGER sessions_card_ins AFTER INSERT ON sessions
	BEGIN INSERT INTO activity_dirty (at) SELECT NEW.started_at WHERE NOT EXISTS (SELECT 1 FROM activity_dirty WHERE at = NEW.started_at); END;
	CREATE TRIGGER sessions_card_upd AFTER UPDATE OF started_at, finished_at ON sessions
	BEGIN
		INSERT INTO activity_dirty (at) SELECT OLD.started_at WHERE NOT EXISTS (SELECT 1 FROM activity_dirty WHERE at = OLD.started_at);
		INSERT INTO activity_dirty (at) SELECT NEW.started_at WHERE NOT EXISTS (SELECT 1 FROM activity_dirty WHERE at = NEW.started_at);
	END;
	CREATE TRIGGER sessions_card_del AFTER DELETE ON sessions
	BEGIN INSERT INTO activity_dirty (at) SELECT OLD.started_at WHERE NOT EXISTS (SELECT 1 FROM activity_dirty WHERE at = OLD.started_at); END;

	-- The last card published for each plan: an unchanged card isn't sent
	-- again, and version keeps rising. Outlives the plan.
	CREATE TABLE cards (
		id         TEXT PRIMARY KEY,
		version    INTEGER NOT NULL,
		body       TEXT NOT NULL,      -- the card's JSON without version; '' once deleted
		updated_at INTEGER NOT NULL
	);
	-- Events waiting for the bus, oldest first. event_id is the CloudEvents
	-- id, fixed when queued, so a resend is the same event.
	CREATE TABLE outbox (
		seq      INTEGER PRIMARY KEY AUTOINCREMENT,
		event_id TEXT NOT NULL UNIQUE,
		at       INTEGER NOT NULL,     -- epoch ms
		name     TEXT NOT NULL,        -- card.changed | card.deleted
		object   TEXT NOT NULL,        -- the plan id
		data     TEXT NOT NULL,
		sent     INTEGER
	);
	CREATE INDEX outbox_unsent ON outbox(seq) WHERE sent IS NULL;
	-- Events consumed, by publishing app and id, so a redelivery isn't acted on twice.
	CREATE TABLE bus_seen (
		app      TEXT NOT NULL,
		event_id TEXT NOT NULL,
		at       INTEGER NOT NULL,
		PRIMARY KEY (app, event_id)
	) WITHOUT ROWID;
	`,
	// 11: cards carry a workout's length (docs/bus.md: minutes asks a
	// calendar for that much time), so a new ride length or a template's
	// exercises send a new card.
	`
	DROP TRIGGER ride_plans_card_upd;
	CREATE TRIGGER ride_plans_card_upd AFTER UPDATE OF id, date, name, duration_min ON ride_plans
	BEGIN INSERT INTO card_dirty (id) SELECT NEW.id WHERE NOT EXISTS (SELECT 1 FROM card_dirty WHERE id = NEW.id); END;
	DROP TRIGGER templates_card_name;
	CREATE TRIGGER templates_card_name AFTER UPDATE OF name, exercises ON templates
	BEGIN INSERT INTO card_dirty (id) SELECT id FROM plans WHERE template_id = NEW.id AND id NOT IN (SELECT id FROM card_dirty); END;
	`,
	// 12: steps, one row per Whoop cycle (sleep onset to sleep onset), filed
	// under the day the cycle covers. A day's steps are the sum of its rows.
	`
	CREATE TABLE steps (
		id         TEXT PRIMARY KEY,  -- source:cycle id
		date       TEXT NOT NULL,     -- YYYY-MM-DD, athlete's local date
		start_at   INTEGER NOT NULL,  -- epoch ms
		end_at     INTEGER,           -- epoch ms; NULL while the cycle is running
		steps      INTEGER NOT NULL,
		source     TEXT NOT NULL,
		updated_at INTEGER NOT NULL   -- epoch ms: when the source last counted
	);
	CREATE INDEX steps_date ON steps(date);
	`,
	// 13: a planned ride can point at a Zwift route (internal/zwift) and how
	// many laps of it.
	`
	ALTER TABLE ride_plans ADD COLUMN route TEXT NOT NULL DEFAULT '';
	ALTER TABLE ride_plans ADD COLUMN laps INTEGER NOT NULL DEFAULT 0;
	`,
}

func (s *Store) migrate(ctx context.Context) error {
	var version int
	if err := s.db.QueryRowContext(ctx, `PRAGMA user_version`).Scan(&version); err != nil {
		return fmt.Errorf("read schema version: %w", err)
	}
	if version > len(migrations) {
		// A newer release wrote this database. Refuse rather than misread it.
		return fmt.Errorf("database schema v%d is newer than this binary (v%d)", version, len(migrations))
	}
	for i := version; i < len(migrations); i++ {
		tx, err := s.db.BeginTx(ctx, nil)
		if err != nil {
			return err
		}
		if _, err := tx.ExecContext(ctx, migrations[i]); err != nil {
			return errors.Join(fmt.Errorf("migration %d: %w", i+1, err), tx.Rollback())
		}
		if _, err := tx.ExecContext(ctx, fmt.Sprintf(`PRAGMA user_version = %d`, i+1)); err != nil {
			return errors.Join(fmt.Errorf("migration %d version: %w", i+1, err), tx.Rollback())
		}
		if err := tx.Commit(); err != nil {
			return fmt.Errorf("migration %d commit: %w", i+1, err)
		}
	}
	return nil
}
