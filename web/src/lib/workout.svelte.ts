// The live session: where the athlete is, and what one tap does next.
// Every transition is persisted to IndexedDB before the UI moves on, so a
// reload, a crash or a dead battery resumes exactly where it stopped.
import { discardSession, getSession, saveCursor, saveSession, saveSet, sessionSets } from './db';
import { sync } from './sync.svelte';
import type { Exercise, LocalSession, Progress, SetRecord, TargetSet, Template } from './types';
import { correctionCarries, loggedAt, stepNext, targetWith } from './weights';
import {
  amrapTrimmed,
  anotherRound,
  capClock,
  capDue,
  circuitLetter,
  circuitsOf,
  endableCircuit,
  slotsOf,
  withAmrapRound,
  withAnotherRound,
  withCapReached,
  withCapsSettled,
  withCircuitEnded,
  type Circuit,
  type Replanned,
  type Slot,
} from './rounds';

export { circuitsOf, slotsOf, type Circuit, type Slot } from './rounds';

/** Where a logged set sits in a circuit: "A2", round 3 of 4. */
export interface CircuitPlace {
  letter: string;
  pos: string;
  round: number;
  rounds: number;
  /** As many rounds as possible: there's no "of 4". */
  amrap: boolean;
}

/** One round of a circuit as it was done: from its first set's start to its
 * last set's end. */
export interface Round {
  letter: string;
  round: number;
  rounds: number;
  amrap: boolean;
  from: number;
  to: number;
  ids: string[];
}

/** Places each logged set in its circuit and groups circuit sets into the
 * rounds actually done, in time order. Straight sets are left out. */
export function roundsOf(plan: Exercise[], sets: SetRecord[]): { places: Map<string, CircuitPlace>; rounds: Round[] } {
  const circuits = circuitsOf(plan);
  const places = new Map<string, CircuitPlace>();
  const byKey = new Map<string, Round>();
  const rounds: Round[] = [];
  for (const s of [...sets].sort((a, b) => a.started_at - b.started_at)) {
    const ci = circuits.findIndex((c) => s.exercise_index >= c.start && s.exercise_index < c.end);
    const c = circuits[ci];
    if (!c) continue;
    const letter = circuitLetter(ci);
    places.set(s.id, { letter, pos: `${letter}${s.exercise_index - c.start + 1}`, round: s.set_index + 1, rounds: c.rounds, amrap: c.amrap });
    const key = `${ci}:${s.set_index}`;
    let r = byKey.get(key);
    if (!r) {
      r = { letter, round: s.set_index + 1, rounds: c.rounds, amrap: c.amrap, from: s.started_at, to: s.ended_at, ids: [] };
      byKey.set(key, r);
      rounds.push(r);
    }
    r.from = Math.min(r.from, s.started_at);
    r.to = Math.max(r.to, s.ended_at);
    r.ids.push(s.id);
  }
  return { places, rounds };
}

/** True when b follows a in the same round of the same circuit. */
const sameRound = (a: Slot, b: Slot) => !!a.circuit && b.circuit?.start === a.circuit.start && b.setIndex === a.setIndex;

export function newId(): string {
  if (typeof crypto.randomUUID === 'function') return crypto.randomUUID();
  const b = crypto.getRandomValues(new Uint8Array(16));
  return Array.from(b, (x) => x.toString(16).padStart(2, '0')).join('');
}

/** Estimated minutes for a plan: ~40s per set, the planned rest between
 * sets of an exercise or circuit, and 90s to move on to the next. */
export function estimateMinutes(plan: Exercise[]): number {
  const slots = slotsOf(plan);
  let s = slots.length * 40 + 90;
  for (let i = 1; i < slots.length; i++) {
    const a = slots[i - 1]!;
    const b = slots[i]!;
    const together = a.exerciseIndex === b.exerciseIndex || (!!a.circuit && b.circuit?.start === a.circuit.start);
    s += together ? a.exercise.rest_seconds : 90;
  }
  return Math.round(s / 60 / 5) * 5;
}

/** A plan's size for a card: planned sets, whether an AMRAP circuit adds
 * rounds beyond them, and minutes. An open AMRAP counts one round, so the
 * minutes are a floor (open: true); a capped one counts its cap. */
export function sizeOf(plan: Exercise[]): { sets: number; amrap: boolean; open: boolean; cap: number; minutes: number } {
  const amraps = circuitsOf(plan).filter((c) => c.amrap);
  // A capped AMRAP stands in for its cap: its one round's estimate out,
  // the cap in.
  const capped = amraps.filter((c) => c.cap > 0);
  const rest = plan.filter((_, i) => !capped.some((c) => i >= c.start && i < c.end));
  const capMinutes = capped.reduce((t, c) => t + c.cap / 60, 0);
  return {
    sets: plan.reduce((t, e) => t + (e.circuit && e.amrap ? 0 : e.sets.length), 0),
    amrap: amraps.length > 0,
    open: amraps.some((c) => c.cap === 0),
    /** The one AMRAP's cap in minutes, to name it; 0 when there's none or several. */
    cap: amraps.length === 1 ? amraps[0]!.cap / 60 : 0,
    minutes: capped.length ? Math.round((estimateMinutes(rest) + capMinutes) / 5) * 5 || 5 : estimateMinutes(plan),
  };
}

/** "12 sets · about 45 min"; with an AMRAP circuit "8 sets + AMRAP · 30+ min",
 * or with a capped one "8 sets + AMRAP 10 min · about 40 min". */
export function sizeText(plan: Exercise[]): string {
  const { sets: n, amrap, open, cap, minutes: m } = sizeOf(plan);
  if (!amrap) return `${n} ${n === 1 ? 'set' : 'sets'} · about ${m} min`;
  const a = cap ? `AMRAP ${cap} min` : 'AMRAP';
  return `${n ? `${n} ${n === 1 ? 'set' : 'sets'} + ${a}` : a} · ${open ? `${m}+ min` : `about ${m} min`}`;
}

export async function beginSession(t: Template): Promise<LocalSession> {
  const now = Date.now();
  const s: LocalSession = {
    id: newId(),
    template_id: t.id,
    name: t.name,
    plan: structuredClone($state.snapshot(t.exercises)) as Exercise[],
    started_at: now,
    finished_at: null,
    updated_at: now,
    cursor: { index: 0, phase: 'ready', phase_started_at: now, rest_s: 0, weight_override: {}, skipped: [], last_set_id: null },
  };
  await saveSession(s);
  sync.kick();
  return s;
}

export class Workout {
  session = $state() as LocalSession;
  sets = $state<SetRecord[]>([]);
  slots = $derived(slotsOf(this.session.plan));

  current = $derived(this.slots[this.session.cursor.index] ?? null);
  lastSet = $derived(this.sets.find((s) => s.id === this.session.cursor.last_set_id) ?? null);
  /** Planned sets that are neither done nor skipped. */
  remaining = $derived(this.slots.length - this.session.cursor.index);

  constructor(session: LocalSession, sets: SetRecord[]) {
    this.session = session;
    this.sets = sets;
  }

  static async load(id: string): Promise<Workout | null> {
    const s = await getSession(id);
    if (!s) return null;
    return new Workout(s, await sessionSets(id));
  }

  /** The next planned set after index that wasn't skipped. */
  nextAfter(index: number): Slot | null {
    const skipped = this.session.cursor.skipped;
    for (let i = index + 1; i < this.slots.length; i++) if (!skipped.includes(i)) return this.slots[i]!;
    return null;
  }

  /** Move the cursor past skipped sets. */
  private skipForward(): void {
    const c = this.session.cursor;
    while (c.index < this.slots.length && c.skipped.includes(c.index)) c.index += 1;
  }

  /** Target for a slot, with any carried-forward weight applied. */
  target(slot: Slot): TargetSet {
    return targetWith(slot, this.session.cursor.weight_override);
  }

  /** Sets done in the current exercise, for the set ladder. */
  doneIn(exerciseIndex: number): SetRecord[] {
    return this.sets.filter((s) => s.exercise_index === exerciseIndex);
  }

  async startSet(): Promise<void> {
    const c = this.session.cursor;
    if (!this.current || c.phase === 'active' || c.phase === 'last') return;
    this.unended = null;
    c.phase = 'active';
    c.phase_started_at = Date.now();
    await saveCursor(this.snap());
  }

  /** Finish the active set: it's logged at target and can be adjusted during rest. */
  async finishSet(): Promise<void> {
    const c = this.session.cursor;
    const slot = this.current;
    if (!slot || c.phase !== 'active') return;
    const now = Date.now();
    const rec: SetRecord = {
      id: newId(),
      session_id: this.session.id,
      exercise_index: slot.exerciseIndex,
      exercise_name: slot.exercise.name,
      set_index: slot.setIndex,
      ...loggedAt(slot, c.weight_override),
      started_at: c.phase_started_at,
      ended_at: now,
      updated_at: now,
    };
    await saveSet(rec);
    this.sets.push(rec);
    c.last_set_id = rec.id;
    c.index += 1;
    this.skipForward();
    c.phase_started_at = now;
    const next = this.slots[c.index];
    if (next) {
      // In a circuit the rest is this exercise's, until the round ends (even
      // when the rest of it was skipped): then it's the circuit's last
      // exercise's, the rest between rounds.
      let rest = slot.exercise.rest_seconds;
      if (slot.circuit && !sameRound(slot, next)) rest = this.session.plan[slot.circuit.end - 1]!.rest_seconds;
      c.rest_s = rest;
      // No rest means straight on to the next exercise of the round.
      c.phase = rest > 0 ? 'rest' : 'ready';
    } else {
      c.phase = 'last';
    }
    await this.saveOrContinue();
    sync.kick();
  }

  /** Correct the set just logged. Weight changes carry forward to the rest
   * of that exercise, unless its next set's weight was chosen separately. */
  async adjustLast(field: 'reps' | 'weight_kg', delta: number): Promise<void> {
    const last = this.lastSet;
    if (!last) return;
    const next = field === 'reps' ? Math.max(0, Math.min(100, last.reps + delta)) : Math.max(0, Math.min(1000, last.weight_kg + delta));
    if (next === last[field]) return;
    const override = this.session.cursor.weight_override;
    if (field === 'weight_kg' && correctionCarries(override[last.exercise_index], last.weight_kg)) override[last.exercise_index] = next;
    last[field] = next;
    last.updated_at = Date.now();
    await saveSet($state.snapshot(last) as SetRecord);
    await saveCursor(this.snap());
    sync.kick();
  }

  /** Change the next set's weight before starting it. It carries to the
   * rest of that exercise; the set just logged keeps the weight it has. */
  async adjustNext(dir: -1 | 1): Promise<void> {
    const c = this.session.cursor;
    const slot = this.current;
    const kg = stepNext(c, slot, dir);
    if (kg === null || !slot) return;
    c.weight_override[slot.exerciseIndex] = kg;
    await saveCursor(this.snap());
  }

  /** Whether the logged weight of this set is carrying to its exercise's next sets. */
  carries(s: SetRecord): boolean {
    return this.session.cursor.weight_override[s.exercise_index] === s.weight_kg;
  }

  /** Edit any logged set after the fact (from the summary). */
  async editSet(id: string, reps: number, weightKg: number): Promise<void> {
    const s = this.sets.find((x) => x.id === id);
    if (!s) return;
    s.reps = Math.max(0, Math.min(100, reps));
    s.weight_kg = Math.max(0, Math.min(1000, weightKg));
    s.updated_at = Date.now();
    await saveSet($state.snapshot(s) as SetRecord);
    sync.kick();
  }

  async addRest(seconds: number): Promise<void> {
    const c = this.session.cursor;
    if (c.phase !== 'rest') return;
    c.rest_s = Math.max(15, c.rest_s + seconds);
    await saveCursor(this.snap());
  }

  /** Skip what's left of the current exercise. In a circuit the rounds
   * carry on without it. */
  async skipExercise(): Promise<void> {
    const c = this.session.cursor;
    const slot = this.current;
    if (!slot || c.phase === 'active') return;
    this.unended = null; // a later change to the plan: no going back past it
    for (const s of this.slots.slice(c.index)) {
      if (s.exerciseIndex === slot.exerciseIndex && !c.skipped.includes(s.index)) c.skipped.push(s.index);
    }
    this.skipForward();
    if (c.index >= this.slots.length) {
      if (this.sets.length > 0) c.phase = 'last';
      else return this.finish();
    } else {
      c.phase = 'ready';
    }
    c.phase_started_at = Date.now();
    // An AMRAP circuit goes on with the exercises left, wherever the one
    // skipped sat in the round; ending the circuit is how it stops.
    await this.saveOrContinue();
  }

  /** Save the cursor; at the end of an AMRAP circuit's round, line up the
   * next round in the same save, so the screen never shows the circuit
   * as over. */
  private async saveOrContinue(): Promise<void> {
    if (await this.endAtCap()) return;
    const r = withAmrapRound(this.snap(), $state.snapshot(this.sets) as SetRecord[], Date.now());
    if (r) await this.replan(r);
    else await saveCursor(this.snap());
  }

  /** The capped AMRAP running, if any: its clock. */
  get capClock() {
    return capClock(this.session, this.sets, this.slots);
  }

  /** Whether a capped AMRAP's time is up and it's waiting to end. */
  capDue(now: number): boolean {
    return capDue(this.session, this.sets, now, this.slots);
  }

  /** The capped AMRAP just ended at its cap, for the screen to say so. */
  capEnded = $state<Circuit | null>(null);
  /** Plan index of the circuit `unended` would bring back, when it was
   * ended by its cap: brought back, it runs on past the cap, uncapped. */
  private unendedCap: number | null = null;

  /** End a capped AMRAP whose time is up. Like ending it by hand, it can
   * be undone until the next set starts. */
  async endAtCap(): Promise<boolean> {
    const before = this.snap();
    const sets = $state.snapshot(this.sets) as SetRecord[];
    const k = capClock(before, sets);
    const r = withCapReached(before, sets, Date.now());
    if (!r || !k) return false;
    await this.replan(r);
    this.unended = { plan: before.plan, cursor: before.cursor };
    this.unendedCap = k.circuit.start;
    this.capEnded = k.circuit;
    return true;
  }

  /** The circuit whose last planned round was just done: it can take
   * another round. */
  roundsDone = $derived(anotherRound(this.session, this.sets, this.slots));
  /** The circuit under way, once a round has started: it can end. */
  endable = $derived(endableCircuit(this.session, this.sets, this.slots));

  /** One more round of the circuit just finished. */
  async addRound(): Promise<void> {
    await this.replan(withAnotherRound(this.snap(), $state.snapshot(this.sets) as SetRecord[], Date.now()));
  }

  /** The plan and place before a circuit was ended, until the next set
   * starts: ending is one tap, so it can be taken back. */
  unended = $state<Replanned | null>(null);

  /** End the circuit under way, keeping the rounds started. */
  async endCircuit(): Promise<void> {
    const before = this.snap();
    const sets = $state.snapshot(this.sets) as SetRecord[];
    const r = withCircuitEnded(before, sets, Date.now());
    if (!r) return;
    // Ended by hand before its cap, a capped AMRAP's score is the time it
    // took, not the cap: only the circuit ended loses it.
    const ended = endableCircuit(before, sets)!.circuit.start;
    r.plan = withCapsSettled(r.plan, sets, Date.now(), (c) => c.start !== ended);
    await this.replan(r);
    this.unended = { plan: before.plan, cursor: before.cursor };
    this.unendedCap = null;
  }

  /** Take back the circuit just ended: the plan and place come back as
   * they were, a rest running carries on. */
  async undoEndCircuit(): Promise<void> {
    const r = this.unended;
    this.unended = null;
    if (!r) return;
    // Weights chosen and rest added since the end still stand.
    const now = this.session.cursor;
    const cursor = { ...r.cursor, weight_override: { ...now.weight_override }, rest_s: r.cursor.phase === now.phase ? now.rest_s : r.cursor.rest_s };
    // Ended by its cap, it now runs past it, until it's ended by hand: this
    // session's plan drops the cap, so the score is the time it really
    // took. A round that had just finished gets its next one lined up.
    const capped = this.unendedCap;
    this.unendedCap = null;
    const plan = $state.snapshot(r.plan) as Exercise[]; // r is state: a proxy, which can't be cloned
    const circ = capped === null ? undefined : circuitsOf(plan).find((x) => x.start === capped);
    if (circ) for (let e = circ.start; e < circ.end; e++) delete plan[e]!.cap_seconds;
    await this.replan({ plan, cursor });
    if (capped !== null) await this.saveOrContinue();
  }

  /** Save a changed plan: it syncs, so the Mac Mini's copy has the rounds
   * actually done. */
  private async replan(r: Replanned | null): Promise<void> {
    if (!r) return;
    this.session.plan = r.plan;
    this.session.cursor = r.cursor;
    this.session.updated_at = Date.now();
    await saveSession(this.snap());
    sync.kick();
  }

  private snap(): LocalSession {
    return $state.snapshot(this.session) as LocalSession;
  }

  /** Throw the session away entirely: it was started by mistake. */
  async discard(): Promise<void> {
    await discardSession(this.session.id);
    sync.kick();
  }

  /** End the session. An unfinished active set is discarded, not logged. */
  async finish(): Promise<void> {
    const now = Date.now();
    const sets = $state.snapshot(this.sets) as SetRecord[];
    // A capped AMRAP stopped short by finishing keeps no cap: its score is
    // the time it took.
    this.session.plan = withCapsSettled(amrapTrimmed(this.snap().plan, sets), sets, now);
    this.session.finished_at = now;
    this.session.updated_at = now;
    await saveSession(this.snap());
    sync.kick();
  }
}

/** Mirrors strength.Real on the server: a set logged faster than 5 s, or
 * 2 s a rep, looks tapped through rather than lifted. */
export function isReal(s: SetRecord): boolean {
  return s.ended_at - s.started_at >= Math.max(5, 2 * s.reps) * 1000;
}

/** Every logged set counts; quick ones are tallied, not dropped. */
export function progressOf(plan: Exercise[], sets: SetRecord[]): Progress {
  return { done: sets.length, short: sets.filter((s) => !isReal(s)).length, planned: plan.reduce((n, e) => n + e.sets.length, 0) };
}

// Each piece stays whole when a row wraps; only the separators may break.
const keep = (t: string) => t.replaceAll(' ', '\u00a0');

/** "Ended early · 9 of 12 sets", for a row or a header. */
export function earlyText(p: Progress): string {
  return [keep('Ended early'), keep(`${p.done} of ${p.planned} sets`)].join(' · ');
}

/** "Nothing lifted · 3 sets too quick", for a session tapped through. */
export function emptyText(p: Progress): string {
  return [keep('Nothing lifted'), p.done ? keep(`${p.done} ${p.done === 1 ? 'set' : 'sets'} too quick`) : ''].filter(Boolean).join(' · ');
}

/** "1 set timed short": a note, not a verdict. */
export function shortText(p: Progress): string {
  return `${p.short} ${p.short === 1 ? 'set' : 'sets'} timed short`;
}

/** A finished session with nothing lifted (no sets, or only taps): worth discarding. */
export const emptySession = (p: Progress | undefined) => !!p && (p.done === 0 || p.short === p.done);

/** True when sets were left undone: shown as "Ended early". */
export const endedEarly = (p: Progress | undefined) => !!p && p.planned > 0 && p.done < p.planned;

