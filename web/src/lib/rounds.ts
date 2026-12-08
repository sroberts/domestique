// The order of a session's sets, and how a circuit's rounds change once it
// has started. Kept apart from the live session (runes, IndexedDB) so the
// rules can be tested without a browser.
import type { Cursor, Exercise, LocalSession, SetRecord, TargetSet } from './types';

/** Most rounds a circuit can have: store.MaxSetsPerLift. */
export const MAX_ROUNDS = 20;
/** Most rounds an AMRAP circuit can run to in a session. */
export const MAX_AMRAP_ROUNDS = 100;

/** A circuit's letter by its place in the plan: A, B, C. */
export const circuitLetter = (n: number) => String.fromCharCode(65 + (n % 26));

/** A run of adjacent exercises sharing a circuit key: plan[start, end). */
export interface Circuit {
  key: string;
  start: number;
  end: number;
  /** Rounds planned; in an AMRAP circuit, rounds so far (one is always next). */
  rounds: number;
  /** As many rounds as possible: rounds keep coming until it is ended. */
  amrap: boolean;
  /** An AMRAP's time cap in seconds, 0 for none. */
  cap: number;
}

export interface Slot {
  index: number;
  exerciseIndex: number;
  /** Set number within the exercise; in a circuit, also the round. */
  setIndex: number;
  exercise: Exercise;
  target: TargetSet;
  circuit?: Circuit;
}

/** Mirrors store.Circuits on the server. */
export function circuitsOf(plan: Exercise[]): Circuit[] {
  const out: Circuit[] = [];
  for (let i = 0; i < plan.length; ) {
    const key = plan[i]!.circuit;
    if (!key) {
      i++;
      continue;
    }
    let j = i + 1;
    while (j < plan.length && plan[j]!.circuit === key) j++;
    out.push({ key, start: i, end: j, rounds: plan[i]!.sets.length, amrap: !!plan[i]!.amrap, cap: plan[i]!.amrap ? (plan[i]!.cap_seconds ?? 0) : 0 });
    i = j;
  }
  return out;
}

/** The planned sets in the order they're done: straight sets exercise by
 * exercise, circuits round by round (A1 B1 C1, A2 B2 C2). */
export function slotsOf(plan: Exercise[]): Slot[] {
  const out: Slot[] = [];
  const push = (exerciseIndex: number, setIndex: number, circuit?: Circuit) => {
    const exercise = plan[exerciseIndex]!;
    const target = exercise.sets[setIndex];
    if (target) out.push({ index: out.length, exerciseIndex, setIndex, exercise, target, circuit });
  };
  const circuits = circuitsOf(plan);
  for (let i = 0; i < plan.length; ) {
    const c = circuits.find((x) => x.start === i);
    if (c) {
      // Rounds from the longest member, so a plan cut short on an easy day
      // (or an older plan) still covers every set.
      const rounds = Math.max(...plan.slice(c.start, c.end).map((e) => e.sets.length));
      for (let r = 0; r < rounds; r++) for (let e = c.start; e < c.end; e++) push(e, r, c);
      i = c.end;
    } else {
      plan[i]!.sets.forEach((_, setIndex) => push(i, setIndex));
      i++;
    }
  }
  return out;
}

/** A changed plan, with the cursor moved to match. */
export interface Replanned {
  plan: Exercise[];
  cursor: Cursor;
}

/** A replan, and whether the cursor ended up past the last set. */
type Remapped = Replanned & { past: boolean };

const keyOf = (s: { exerciseIndex: number; setIndex: number }) => `${s.exerciseIndex}:${s.setIndex}`;
const inCircuit = (c: Circuit, exerciseIndex: number) => exerciseIndex >= c.start && exerciseIndex < c.end;

/** The exercises of a circuit not skipped in round r. */
function liveIn(slots: Slot[], skipped: number[], c: Circuit, r: number): number[] {
  return slots.filter((s) => s.circuit?.start === c.start && s.setIndex === r && !skipped.includes(s.index)).map((s) => s.exerciseIndex);
}

/** Moves the cursor's place and skips from the old slots onto a new plan's,
 * by exercise and set (slot indexes shift when a circuit gains or loses
 * rounds), skipping `skip` too and putting the cursor on `at`, or past the
 * end without one. Then steps past anything skipped. */
function remap(old: Slot[], cursor: Cursor, plan: Exercise[], skip: (s: Slot) => boolean, at: string): Remapped {
  const was = new Set(cursor.skipped.map((i) => old[i] && keyOf(old[i])));
  const next = slotsOf(plan);
  const skipped = next.filter((s) => was.has(keyOf(s)) || skip(s)).map((s) => s.index);
  let index = next.findIndex((s) => keyOf(s) === at);
  if (index < 0) index = next.length;
  while (index < next.length && skipped.includes(index)) index++;
  return { plan, cursor: { ...cursor, skipped, index }, past: index >= next.length };
}

/** The circuit whose last planned round was just done, before anything
 * after it has started: it can take another round. */
export function anotherRound(s: LocalSession, sets: SetRecord[], slots = slotsOf(s.plan)): Circuit | null {
  const c = s.cursor;
  const last = sets.find((x) => x.id === c.last_set_id);
  if (!last || c.phase === 'active') return null;
  const circ = slots.find((x) => x.exerciseIndex === last.exercise_index)?.circuit;
  if (!circ || last.set_index !== circ.rounds - 1 || circ.rounds >= (circ.amrap ? MAX_AMRAP_ROUNDS : MAX_ROUNDS) || c.ended?.includes(circ.start)) return null;
  if (slots[c.index]?.circuit?.start === circ.start) return null;
  return liveIn(slots, c.skipped, circ, circ.rounds - 1).length > 0 ? circ : null;
}

/** The circuit under way, once a round has started: it can end, keeping
 * the rounds started. */
export function endableCircuit(s: LocalSession, sets: SetRecord[], slots = slotsOf(s.plan)): { circuit: Circuit; rounds: number } | null {
  const slot = slots[s.cursor.index];
  if (!slot?.circuit || s.cursor.phase === 'active') return null;
  const circ = slot.circuit;
  const done = sets.filter((x) => inCircuit(circ, x.exercise_index));
  if (done.length === 0) return null;
  return { circuit: circ, rounds: Math.max(...done.map((x) => x.set_index)) + 1 };
}

/** One more round of the circuit just finished: each exercise repeats its
 * last set, one skipped in the last round stays skipped, and the round rest
 * runs before it. `now` starts that rest when none was running. */
export function withAnotherRound(s: LocalSession, sets: SetRecord[], now: number): Replanned | null {
  const old = slotsOf(s.plan);
  const circ = anotherRound(s, sets, old);
  if (!circ) return null;
  const r = circ.rounds;
  const live = liveIn(old, s.cursor.skipped, circ, r - 1);
  const plan = structuredClone(s.plan);
  for (let e = circ.start; e < circ.end; e++) {
    const xs = plan[e]!.sets;
    xs.push({ ...xs[xs.length - 1]! });
  }
  const out = remap(old, s.cursor, plan, (x) => x.setIndex === r && inCircuit(circ, x.exerciseIndex) && !live.includes(x.exerciseIndex), `${live[0]}:${r}`);
  const c = out.cursor;
  if (c.phase === 'last' || c.phase === 'ready') {
    // No rest was running (the circuit ended the session, or a round rest
    // of 0): the round rest runs now, from the last set.
    c.rest_s = plan[circ.end - 1]!.rest_seconds;
    c.phase = c.rest_s > 0 ? 'rest' : 'ready';
    c.phase_started_at = c.phase === 'rest' ? (sets.find((x) => x.id === c.last_set_id)?.ended_at ?? now) : now;
  }
  return out;
}

/** End the circuit under way: the plan keeps the rounds started, what's
 * left of the last one is skipped, and the session moves on to whatever
 * follows the circuit (any rest running carries on). */
export function withCircuitEnded(s: LocalSession, sets: SetRecord[], now: number): Replanned | null {
  const old = slotsOf(s.plan);
  const end = endableCircuit(s, sets, old);
  if (!end) return null;
  const { circuit: circ, rounds } = end;
  const plan = structuredClone(s.plan);
  for (let e = circ.start; e < circ.end; e++) plan[e]!.sets.splice(rounds);
  const done = new Set(sets.map((x) => `${x.exercise_index}:${x.set_index}`));
  const after = old.find((x) => x.exerciseIndex >= circ.end);
  const out = remap(old, s.cursor, plan, (x) => inCircuit(circ, x.exerciseIndex) && !done.has(keyOf(x)), after ? keyOf(after) : '');
  const c = out.cursor;
  c.ended = [...(c.ended ?? []), circ.start];
  if (out.past) c.phase = 'last';
  else if (c.phase === 'ready') c.phase_started_at = now;
  return out;
}

/** After a round of an AMRAP circuit, the next round: it comes on its own,
 * until the circuit is ended. */
export function withAmrapRound(s: LocalSession, sets: SetRecord[], now: number): Replanned | null {
  return anotherRound(s, sets)?.amrap ? withAnotherRound(s, sets, now) : null;
}

/** An AMRAP circuit's plan cut, exercise by exercise, to the rounds each
 * was done in, for a finished session. An AMRAP stops wherever the athlete
 * ran out (mid-round, or an exercise skipped from some round on), so what
 * wasn't reached was never planned. An exercise not done at all in a
 * circuit that was keeps one round: skipping it outright is a miss. */
export function amrapTrimmed(plan: Exercise[], sets: SetRecord[]): Exercise[] {
  const out = structuredClone(plan);
  for (const c of circuitsOf(plan)) {
    if (!c.amrap || !sets.some((x) => inCircuit(c, x.exercise_index))) continue;
    for (let e = c.start; e < c.end; e++) {
      const done = sets.filter((x) => x.exercise_index === e).map((x) => x.set_index);
      out[e]!.sets.splice(done.length ? Math.max(...done) + 1 : 1);
    }
  }
  return out;
}

/** A capped AMRAP's clock: the circuit under way (or whose round just
 * ended), when its first set started (null before then), and when its
 * time is up. Null when no capped AMRAP is running. */
export interface CapClock {
  circuit: Circuit;
  started: number | null;
  deadline: number | null;
}

export function capClock(s: LocalSession, sets: SetRecord[], slots = slotsOf(s.plan)): CapClock | null {
  const c = s.cursor;
  const last = sets.find((x) => x.id === c.last_set_id);
  const lastCirc = last ? slots.find((x) => x.exerciseIndex === last.exercise_index)?.circuit : undefined;
  const circ = [lastCirc, slots[c.index]?.circuit].find(
    (x) => x?.amrap && x.cap > 0 && !c.ended?.includes(x.start),
  );
  if (!circ) return null;
  const starts = sets.filter((x) => inCircuit(circ, x.exercise_index)).map((x) => x.started_at);
  if (c.phase === 'active' && slots[c.index]?.circuit?.start === circ.start) starts.push(c.phase_started_at);
  const started = starts.length ? Math.min(...starts) : null;
  return { circuit: circ, started, deadline: started === null ? null : started + circ.cap * 1000 };
}

/** Whether a capped AMRAP's time is up: it ends then, though a set under
 * way is finished and logged first. */
export function capDue(s: LocalSession, sets: SetRecord[], now: number, slots = slotsOf(s.plan)): boolean {
  const k = capClock(s, sets, slots);
  return !!k?.deadline && now >= k.deadline && s.cursor.phase !== 'active';
}

/** A capped AMRAP ended at its cap, as if ended by hand: the rounds
 * started stand. One whose round had just finished, with no next round
 * lined up, ends where it stands. */
export function withCapReached(s: LocalSession, sets: SetRecord[], now: number): Replanned | null {
  const slots = slotsOf(s.plan);
  if (!capDue(s, sets, now, slots)) return null;
  const k = capClock(s, sets, slots)!;
  const r = withCircuitEnded(s, sets, now);
  if (r) return r;
  const cursor = structuredClone(s.cursor);
  cursor.ended = [...(cursor.ended ?? []), k.circuit.start];
  return { plan: s.plan, cursor };
}

/** A plan whose capped AMRAPs stopped short of their cap (ended by hand,
 * the session finished, or kept going past it) lose the cap: in a session's
 * plan, a cap says the circuit ran its clock out. Ones not started, or
 * still running with time left, keep it. */
export function withCapsSettled(plan: Exercise[], sets: SetRecord[], now: number, keep: (c: Circuit) => boolean = () => false): Exercise[] {
  const out = structuredClone(plan);
  for (const c of circuitsOf(plan)) {
    if (!c.cap || keep(c)) continue;
    const starts = sets.filter((x) => inCircuit(c, x.exercise_index)).map((x) => x.started_at);
    if (starts.length === 0 || now >= Math.min(...starts) + c.cap * 1000) continue;
    for (let e = c.start; e < c.end; e++) delete out[e]!.cap_seconds;
  }
  return out;
}

/** Each AMRAP circuit's score: rounds reached, and the time they took. A
 * capped one in a session's plan ran its clock out (see withCapsSettled),
 * so its time is the cap. Circuits not started are left out. */
export interface AmrapScore {
  circuit: Circuit;
  letter: string;
  rounds: number;
  seconds: number;
}

export function amrapScores(plan: Exercise[], sets: Pick<SetRecord, 'exercise_index' | 'set_index' | 'started_at' | 'ended_at'>[]): AmrapScore[] {
  return circuitsOf(plan).flatMap((c, n) => {
    const done = sets.filter((x) => inCircuit(c, x.exercise_index));
    if (!c.amrap || done.length === 0) return [];
    const ms = Math.max(...done.map((x) => x.ended_at)) - Math.min(...done.map((x) => x.started_at));
    const seconds = c.cap > 0 ? c.cap : ms / 1000;
    return [{ circuit: c, letter: circuitLetter(n), rounds: new Set(done.map((x) => x.set_index)).size, seconds }];
  });
}
