// Mirrors internal/store and internal/strength on the Go side.

export interface TargetSet {
  reps: number;
  weight_kg: number;
}

export interface Exercise {
  name: string;
  sets: TargetSet[];
  /** Rest after each set; in a circuit, rest after this exercise (the last one's is the rest between rounds). */
  rest_seconds: number;
  notes?: string;
  change?: string;
  /** Adjacent exercises sharing a key form a circuit: one set of each in turn, a round per set. */
  circuit?: string;
  /** As many rounds as possible: every exercise of the circuit carries it, with one set, the target for every round. */
  amrap?: boolean;
  /** An AMRAP circuit's time cap: it ends this long after its first set starts. Every exercise of the circuit carries it. */
  cap_seconds?: number;
}

/** A circuit's rounds and rest between rounds (the last exercise's rest). */
export interface CircuitSpec {
  key: string;
  /** Left out for an AMRAP circuit. */
  rounds?: number;
  amrap?: boolean;
  round_rest_seconds?: number;
  /** An AMRAP circuit's time cap; 0 takes it off. */
  cap_seconds?: number;
}

export interface Template {
  id: string;
  name: string;
  exercises: Exercise[];
  /** Filled on read; optional on write, where it expands each exercise's one set. */
  circuits?: CircuitSpec[];
  updated_at: number;
}

export interface Recovery {
  date: string;
  score: number;
  hrv_ms: number;
  resting_hr: number;
  source: string;
}

export interface Session {
  id: string;
  template_id: string;
  name: string;
  plan: Exercise[];
  started_at: number;
  finished_at: number | null;
  strain?: number | null;
  updated_at: number;
  /** How much of the plan was lifted. Server-side lists only. */
  progress?: Progress;
  /** Server clock minus the phone's, sent with each upload. */
  clock_offset_ms?: number;
  /** Manual heart rate alignment; null means automatic. */
  hr_shift_ms?: number | null;
}

export interface Alignment {
  clock_offset_ms: number;
  /** How far heart rate was moved earlier to meet the sets, in ms. */
  hr_shift_ms: number;
  source: 'auto' | 'manual' | 'none';
  confidence: number;
}

export interface Progress {
  /** Every set logged. */
  done: number;
  /** Of those, timed under 5 s (or 2 s a rep): noted, still counted. */
  short: number;
  planned: number;
}

export type Phase = 'ready' | 'active' | 'rest' | 'last';

/** Where the athlete is in a session. Lives on the device only. */
export interface Cursor {
  /** Index into the flattened list of planned sets. */
  index: number;
  phase: Phase;
  /** Epoch ms when the current phase began. */
  phase_started_at: number;
  /** Rest target for the current rest, in seconds. */
  rest_s: number;
  /** Weight carried forward per exercise after an adjustment. */
  weight_override: Record<number, number>;
  /** Indices of planned sets that were skipped. */
  skipped: number[];
  /** The set just logged, editable during rest. */
  last_set_id: string | null;
  /** Plan index of each circuit the athlete ended early, which isn't then
   * offered another round. */
  ended?: number[];
}

export interface LocalSession extends Session {
  cursor: Cursor;
}

export interface SetRecord {
  id: string;
  session_id: string;
  exercise_index: number;
  exercise_name: string;
  set_index: number;
  target_reps: number;
  target_weight_kg: number;
  reps: number;
  weight_kg: number;
  started_at: number;
  ended_at: number;
  updated_at: number;
}

export interface HRSample {
  t: number;
  bpm: number;
}

export interface SetStat {
  set_id: string;
  has_hr: boolean;
  peak_bpm: number;
  avg_bpm: number;
  zone: number;
  recovery_drop: number;
  recovery_window_s: number;
  rest_s: number;
}

export interface Summary {
  session: Session;
  sets: SetRecord[];
  hr: HRSample[];
  hr_status: 'ready' | 'pending' | 'none';
  max_hr: number;
  zones: [number, number, number, number, number];
  duration_s: number;
  volume_kg: number;
  total_reps: number;
  peak_bpm: number;
  avg_bpm: number;
  zone_seconds: [number, number, number, number, number, number];
  set_stats: SetStat[];
  progress: Progress;
  alignment?: Alignment;
  /** System 1's reading of how hard each set was, by set id (Outpost AI). */
  efforts?: Record<string, { level: EffortLevel; score: number }>;
  efforts_pending?: boolean;
  /** The LLM's debrief of the session (Outpost AI). */
  note?: AINote;
  /** Other finished sessions the same day, which this one can be merged with. */
  same_day?: SessionRef[];
  /** One of same_day that looks like this session's first part. */
  suggest_merge?: string;
}

export interface SessionRef {
  id: string;
  name: string;
  started_at: number;
  finished_at: number;
  sets: number;
}

/** POST /v1/sessions/{id}/merge?dry_run=1: what a merge would make. */
export interface MergePreview {
  /** The session kept (the earlier one), and the one merged into it. */
  id: string;
  merged: string;
  name: string;
  plan: Exercise[];
  sets: number;
  started_at: number;
  finished_at: number;
}

/** One session merged into another (GET /v1/sessions/merged). */
export interface Merge {
  from: string;
  into: string;
  merged_at: number;
}

export type EffortLevel = 'easy' | 'working' | 'hard' | 'limit';

/** Prose from Outpost's LLM, or the promise of it. */
export interface AINote {
  text?: string;
  pending?: boolean;
}

export interface Today {
  date: string;
  recovery: Recovery | null;
  sleep: SleepRecord | null;
  /** Whoop steps for the day: the whole day, not only workouts. */
  steps: DaySteps | null;
  plan: Template | null;
  /** The day's planned ride. */
  ride?: RideView | null;
  /** A leg day and a hard ride too close together. */
  interference?: Interference;
  /** The event being trained for, until three days after it. */
  goal?: GoalView;
  /** A recent workout the athlete hasn't said how it went. */
  checkin?: PendingCheckIn | null;
  template: Template | null;
  readiness: Readiness;
  load: LoadDay | null;
  ramp_ctl: number;
  week: LoadDay[] | null;
  recent: Session[];
  latest: ActivityRow[];
  athlete: Athlete;
  /** An easier session the LLM proposes on a hold-back day. */
  ease?: EaseView;
  /** The plan is the eased one the athlete took. */
  eased?: boolean;
  /** System 1 thinks the last mornings look like an illness coming on. */
  run_down?: boolean;
}

export interface EaseView {
  reason: string;
  exercises: Exercise[];
  model?: string;
}

// ---- Activities, load, trends (v1/activities, v1/load, v1/trends) ----

export type Sport = 'ride' | 'virtual_ride' | 'run' | 'walk' | 'hike' | 'swim' | 'strength' | 'other';

export interface Badge {
  source: string;
  has_power: boolean;
  has_hr: boolean;
  has_gps: boolean;
}

export interface Activity {
  id: string;
  sport: Sport;
  name: string;
  start_at: number;
  elapsed_s: number;
  moving_s: number;
  distance_m: number;
  route: string;
  strain: number | null;
  session_id: string | null;
  ftp: number;
  tss: number;
  intensity: number;
  load_method: 'power' | 'hr' | 'strain' | 'none';
}

export interface ActivityRow extends Activity {
  sources: Badge[];
  summary: { avg_power: number; np: number; avg_hr: number; max_hr: number; ascent_m: number; kj: number };
  progress?: Progress;
}

export interface Metrics {
  avg_power: number;
  np: number;
  max_power: number;
  kj: number;
  avg_hr: number;
  max_hr: number;
  avg_cadence: number;
  ascent_m: number;
  power_curve: number[];
  power_seconds: number;
  /** On a long steady ride with power and heart rate. */
  durability?: Durability;
}

/** How well heart rate held to power on one ride. */
export interface Durability {
  /** Normalised power per beat. */
  ef: number;
  /** How far power per beat fell from the first half to the second, %. */
  decoupling_pct: number;
  seconds: number;
}

export interface DurabilitySpan {
  rides: number;
  ef?: number;
  decoupling_pct?: number;
}

/** Endurance rides over the last 12 weeks. */
export interface DurabilityTrend {
  rides: { activity_id: string; at: number; ef: number; decoupling_pct: number }[];
  last_4_weeks: DurabilitySpan;
  weeks_5_to_12: DurabilitySpan;
}

export interface SourceRecord {
  id: string;
  source: string;
  external_id: string;
  sport: Sport;
  name: string;
  start_at: number;
  elapsed_s: number;
  distance_m: number;
  device: string;
  has_power: boolean;
  has_hr: boolean;
  has_gps: boolean;
  extra: Record<string, unknown>;
}

export interface ChartStream {
  t: number[];
  power?: number[];
  hr?: number[];
  cadence?: number[];
  speed?: number[];
  altitude?: number[];
  distance?: number[];
  route?: [number, number][];
  /** The Zwift world the route is in; real = it sits on the place it copies. */
  world?: ZwiftWorld;
}

export interface ZwiftWorld {
  name: string;
  slug: string;
  real: boolean;
  /** [lat, lng] of Zwift's map image's top-left, top-right, bottom-right and
   * bottom-left corners; absent when there's no image that lines up. */
  map_corners?: [[number, number], [number, number], [number, number], [number, number]];
  /** Colour at the image's edges, to fill the map beyond it. */
  background?: string;
}

export interface ActivityDetail {
  activity: Activity;
  /** How the athlete said it went. */
  checkin?: CheckInResp;
  metrics: Metrics;
  sources: SourceRecord[];
  channels: Record<string, string>;
  stream: ChartStream;
  power_zones: number[];
  hr_zones: number[];
  hr_zones_from?: 'whoop';
  max_hr: number;
  hr_zone_bounds?: number[];
  curve_durations: number[];
  best_curve: number[] | null;
  strength?: Summary;
  /** Each recording's own numbers, when more than one recorded this. */
  versions?: Version[];
  /** The source shown alone, or absent for the merged view. */
  view?: string;
  /** From Outpost's models, merged view only. */
  note?: AINote;
  tags?: string[];
  tag_note?: string;
  /** System 1 judged this a stray entry; it carries no load until kept. */
  stray?: boolean;
  /** Channels System 1 judged broken and left out ("hr", "power"), with why. */
  bad_data?: Record<string, string>;
  /** What kind of ride: endurance, tempo, intervals, race, commute, recovery. */
  ride_type?: string;
  /** A name the LLM suggests for one still called "Afternoon Ride". */
  name_suggestion?: AINote;
  /** The ride planned that day against this one, the day's longest ride. */
  planned?: PlanCheck;
  /** A strength session's working sets by muscle group. */
  muscle_groups?: Record<string, number>;
}

export interface WeekNote {
  week: string;
  ai: boolean;
  note: AINote | null;
  /** What the athlete kept writing about: "knee, 4 times in 3 weeks". */
  keeps_coming_up?: string[];
}

/** POST /v1/ask: an answer from Outpost's LLM, looked up in the athlete's data. */
export interface AskResult {
  answer: string;
  model?: string;
  /** The read-only tools it called, e.g. "get_training_load". */
  tools: string[];
  /** False when the model's answer failed the number check and answer is the fallback. */
  checked: boolean;
}

/** One recording's own account of a workout, before merging. */
export interface Version {
  id: string;
  source: string;
  device: string;
  file: boolean;
  start_at: number;
  elapsed_s: number;
  moving_s: number;
  distance_m: number;
  avg_hr: number;
  max_hr: number;
  avg_power: number;
  np: number;
  avg_cadence: number;
  strain: number | null;
  tss: number;
  load_method: Activity['load_method'];
  has_power: boolean;
  has_hr: boolean;
  has_gps: boolean;
  sets?: number;
  volume_kg?: number;
}

export interface Athlete {
  ftp: number;
  ftp_source: 'override' | 'detected' | 'none';
  max_hr: number;
  max_hr_source: string;
  rest_hr: number;
  lthr: number;
}

export interface LoadDay {
  date: string;
  tss: number;
  ride_tss: number;
  strength_tss: number;
  other_tss: number;
  ctl: number;
  atl: number;
  tsb: number;
  hours: number;
}

export interface Readiness {
  level: 'push' | 'normal' | 'hold' | 'easy';
  title: string;
  detail: string;
  /** "llm" when the operator's model wrote title and detail; the level is always the rules'. */
  source?: 'llm';
  /** The model is writing today's call now; ask again shortly. */
  pending?: boolean;
}

export interface DaySteps {
  date: string;
  steps: number;
  /** Still being counted (today). */
  partial?: boolean;
  /** When Whoop last counted (epoch ms). */
  as_of?: number;
}

export interface SleepRecord {
  date: string;
  start_at: number;
  end_at: number;
  asleep_s: number;
  performance: number | null;
}

/** A night or nap as stored, with everything Whoop scored. */
export interface Sleep extends SleepRecord {
  id: string;
  nap: boolean;
  in_bed_s: number;
  awake_s: number;
  light_s: number;
  deep_s: number;
  rem_s: number;
  no_data_s: number;
  disturbances?: number;
  cycles?: number;
  respiratory_rate?: number;
  efficiency?: number;
  consistency?: number;
  need?: { baseline_s: number; debt_s: number; strain_s: number; nap_s: number };
}

export interface SleepNight {
  date: string;
  asleep_s: number;
  need_s?: number;
  baseline_s?: number;
  bed: string;
  wake: string;
  efficiency?: number;
}

export interface SleepSide {
  nights: number;
  median: number;
}

export interface SleepCompare {
  with: SleepSide;
  without: SleepSide;
  ready: boolean;
}

export interface EveningItem {
  key: string;
  label: string;
}

/** One evening's log. logged false is unknown, not the same as clear. */
export interface Evening {
  date: string;
  logged: boolean;
  items: string[];
  choices: EveningItem[];
}

export interface EveningSide {
  nights: number;
  asleep_h: number;
  efficiency?: number;
  recovery?: number;
}

export interface EveningCompare extends EveningItem {
  with: EveningSide;
  without: EveningSide;
  ready: boolean;
}

/** Tonight's bedtime advice. */
export interface Bedtime {
  date: string;
  bed_by: string;
  wake: string;
  wake_from: 'set' | 'usual';
  need_s: number;
  in_bed_s: number;
  baseline_s: number;
  debt_s: number;
  heavy_s: number;
  why: string;
  full_bed_by: string;
  usual_bed?: string;
  stepped: boolean;
  step_week?: number;
}

export interface SleepTrends {
  weeks: number;
  last: Sleep | null;
  last_naps: Sleep[];
  norms: { nights: number; respiratory_rate?: number; deep_s: number; rem_s: number; efficiency?: number };
  nights: SleepNight[];
  avg_asleep_s: number;
  avg_need_s?: number;
  avg_baseline_s?: number;
  bed: { median: string; spread_min: number; nights: number };
  wake: { median: string; spread_min: number; nights: number };
  debt: { s: number; nights: number };
  short_nights: SleepCompare;
  heavy_days: SleepCompare;
  short_night_s: number;
  heavy_day_load: number;
  evenings: EveningCompare[];
  evenings_logged: number;
  min_evening: number;
  estimates: { nights: number; off_s: number };
}

export interface CurvePoint {
  duration: number;
  watts: number;
  activity_id?: string;
  at?: number;
}

export interface Week {
  start: string;
  ride_tss: number;
  strength_tss: number;
  other_tss: number;
  hours: number;
  ride_km: number;
  count: number;
}

export interface LiftPR {
  exercise: string;
  best_e1rm: number;
  best_set: string;
  best_at: number;
  latest_e1rm: number;
  latest_at: number;
  sessions: number;
  history: [number, number][];
}

export interface Trends {
  curve_all_time: CurvePoint[];
  curve_90d: CurvePoint[];
  weeks: Week[];
  ftp_history: { month: string; ftp: number }[];
  lifts: LiftPR[];
  /** Absent from a cached answer saved before durability was read. */
  durability?: DurabilityTrend;
  /** Absent from a cached answer saved before plans were compared. */
  plans?: PlanTrend;
  /** Absent from a cached answer saved before lifts had groups. */
  muscle_groups?: MuscleTrend;
  athlete: Athlete;
}

export interface ProviderStatus {
  provider: 'whoop' | 'wahoo';
  configured: boolean;
  connected: boolean;
  last_sync: number;
  /** When the provider last sent a verified webhook (Whoop only). */
  last_webhook?: number;
  last_error?: string;
  syncing: boolean;
  /** Where the app credentials came from; the secret itself is never sent. */
  credentials_from: '' | 'manifest' | 'settings';
  client_id?: string;
  /** Token to give Wahoo for its webhooks. */
  webhook_token?: string;
}

/** A finished workout read from text, for the athlete to check before saving. */
export interface LoggedDraft {
  name: string;
  started_at: number;
  minutes: number;
  exercises: Exercise[];
  /** What the text mentioned that isn't lifting; never saved. */
  not_logged?: string[];
}

/** An exercise name counted as another, from System 1. */
export interface ExerciseAlias {
  name: string;
  to: string;
  p?: number;
  at: number;
}

export type RideIntensity = 'recovery' | 'endurance' | 'tempo' | 'threshold' | 'vo2';

/** A bike ride planned for a day (one per day, beside any lift). */
export interface RidePlan {
  /** Stays with the ride when it moves to another day; set by the server. */
  id?: string;
  date: string;
  name: string;
  kind: 'indoor' | 'outdoor';
  duration_min: number;
  /** 0: no target. */
  tss: number;
  intensity: RideIntensity | '';
  notes: string;
  /** The slug of the Zwift route to ride; "" or missing: none. */
  route?: string;
  laps?: number;
  /** That route over those laps, lead-in included; set by the server. */
  route_info?: RouteInfo;
  updated_at?: number;
}

export interface RouteInfo {
  name: string;
  world: string;
  distance_km: number;
  climb_m: number;
  event_only?: boolean;
}

/** A Zwift route, and about how long its lead-in and each lap take. */
export interface ZwiftRoute {
  slug: string;
  name: string;
  world: string;
  lap_km: number;
  lap_climb_m: number;
  lead_in_km: number;
  lead_in_climb_m: number;
  /** Can be ridden for laps. */
  loop: boolean;
  event_only: boolean;
  lead_in_min: number;
  lap_min: number;
}

/** How to ride the plan on a hold-back morning. */
export interface RideEase {
  intensity: RideIntensity | '';
  duration_min: number;
  tss?: number;
  reason: string;
}

export interface RideView extends RidePlan {
  /** A ride recorded that day. */
  done?: ActivityRow;
  /** The plan against done: how long and how hard it was ridden. */
  check?: PlanCheck;
  ease?: RideEase;
}

/** A planned ride set against the ride recorded that day. */
export interface PlanCheck {
  plan: RidePlan;
  activity_id: string;
  duration_min: number;
  tss: number;
  intensity_factor?: number;
  /** The plan intensity it came out at; absent with no power or heart rate. */
  ridden_as?: RideIntensity;
  by?: 'power' | 'heart_rate';
  /** The planned intensity's zone (1-5) and seconds in it; Ride Detail only. */
  zone?: number;
  zone_seconds?: number;
  /** Ridden, on a planned Zwift route, when recorded; off_route when they don't match it. */
  distance_km?: number;
  climb_m?: number;
  off_route?: boolean;
  /** Absent when how hard it was ridden can't be told. */
  as_planned?: boolean;
  line: string;
}

/** Planned rides over a run of weeks, and how they came out. */
export interface PlanSpan {
  planned: number;
  ridden: number;
  as_planned: number;
  harder: number;
  easier: number;
  short: number;
  off_route: number;
  unknown: number;
}

export interface PlanTrend {
  last_4_weeks: PlanSpan;
  last_12_weeks: PlanSpan;
  rides: { date: string; intensity?: RideIntensity; activity_id?: string; ridden_as?: RideIntensity; as_planned?: boolean }[];
}

export type Question = 'effort' | 'legs' | 'plan' | 'pain' | 'fuel';

/** The athlete's check-in after a workout; "" or missing is unanswered. */
export interface CheckIn {
  effort?: string;
  legs?: string;
  plan?: string;
  pain?: string;
  where?: string[];
  fuel?: string;
  notes?: string;
  skipped?: boolean;
  workout_at?: number;
  updated_at?: number;
}

export interface CheckInResp {
  questions: Question[];
  checkin: CheckIn | null;
  minutes: number;
  /** Session RPE load: CR-10 effort × minutes. */
  srpe?: number;
}

export interface PendingCheckIn {
  activity: ActivityRow;
  questions: Question[];
}

/** Phone nudges, sent through Outpost's push service. */
export interface NotificationSettings {
  call: boolean;
  bedtime: boolean;
  checkin: boolean;
  evening: boolean;
  /** "HH:MM", 18:00 to 23:59. */
  evening_at: string;
  /** False when Outpost can't send: no gateway, or push not set up. */
  available: boolean;
}

export type MuscleGroup = 'legs' | 'posterior' | 'push' | 'pull' | 'core';

export interface GroupLabel {
  key: MuscleGroup;
  label: string;
}

/** Every lift the athlete uses, with its muscle group ("" for none). */
export interface ExerciseGroups {
  groups: GroupLabel[];
  exercises: { name: string; group: MuscleGroup | ''; chosen: boolean }[];
}

/** Hard planned rides' intensity factor, as a median with its count. */
export interface KeySpan {
  rides: number;
  median_if?: number;
}

export interface MuscleTrend {
  groups: GroupLabel[];
  /** 12 weeks, oldest first: working sets by group. */
  weeks: { start: string; sets: Partial<Record<MuscleGroup, number>> }[];
  key_rides: { after_leg_day: KeySpan; other: KeySpan };
}

/** A leg day and a hard ride too close together, and a day to move one to. */
export interface Interference {
  text: string;
  move?: { kind: 'ride' | 'strength'; from: string; to: string };
}

/** The one event the athlete is training for, with the plan run forward to it. */
export interface Goal {
  date: string;
  name: string;
  /** The form (TSB) wanted on the day. */
  form_min: number;
  form_max: number;
  /** Form projected for the day, recorded 14, 7 and 1 days out. */
  forecasts?: Record<string, { days_out: number; tsb: number }>;
}

export type GoalPhase = 'build' | 'taper' | 'final_week' | 'day' | 'past';

export interface GoalView extends Goal {
  /** Negative once past. */
  days_out: number;
  phase: GoalPhase;
  /** The model on the day: projected until past, then what it was. */
  on_the_day?: LoadDay;
  form?: 'under' | 'in' | 'over';
  planned_to?: string;
  rest_days: number;
  max_ramp: number;
  ramp_week?: string;
  steep: boolean;
  lift_tss: number;
  days?: LoadDay[];
  lines: string[];
}
