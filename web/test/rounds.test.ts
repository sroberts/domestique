// Run with `npm test` (Node's own test runner; Node strips the types).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { amrapScores, amrapTrimmed, anotherRound, capClock, capDue, endableCircuit, slotsOf, withAmrapRound, withAnotherRound, withCapReached, withCapsSettled, withCircuitEnded } from '../src/lib/rounds.ts';
import type { Cursor, Exercise, LocalSession, SetRecord } from '../src/lib/types.ts';

// Squat 2 × 5, then circuit a: swing and push-up for 3 rounds with 90 s
// between rounds, then a curl 2 × 10.
const plan = (): Exercise[] => [
  { name: 'Squat', rest_seconds: 120, sets: [{ reps: 5, weight_kg: 100 }, { reps: 5, weight_kg: 100 }] },
  { name: 'Swing', rest_seconds: 0, circuit: 'a', sets: [1, 2, 3].map(() => ({ reps: 15, weight_kg: 24 })) },
  { name: 'Push-up', rest_seconds: 90, circuit: 'a', sets: [1, 2, 3].map(() => ({ reps: 12, weight_kg: 0 })) },
  { name: 'Curl', rest_seconds: 60, sets: [{ reps: 10, weight_kg: 12 }, { reps: 10, weight_kg: 12 }] },
];

/** A session with the first n slots done (or skipped, when listed). */
function at(n: number, phase: Cursor['phase'] = 'rest', skipped: number[] = [], p = plan()) {
  const slots = slotsOf(p);
  const sets: SetRecord[] = slots
    .slice(0, n)
    .filter((s) => !skipped.includes(s.index))
    .map((s, i) => ({
      id: `s${s.index}`, session_id: 'x', exercise_index: s.exerciseIndex, exercise_name: s.exercise.name, set_index: s.setIndex,
      target_reps: s.target.reps, target_weight_kg: s.target.weight_kg, reps: s.target.reps, weight_kg: s.target.weight_kg,
      started_at: i * 60_000, ended_at: i * 60_000 + 30_000, updated_at: 0,
    }));
  const session: LocalSession = {
    id: 'x', template_id: 't', name: 'W', plan: p, started_at: 0, finished_at: null, updated_at: 0,
    cursor: { index: n, phase, phase_started_at: 1, rest_s: 90, weight_override: {}, skipped, last_set_id: sets.at(-1)?.id ?? null },
  };
  return { session, sets };
}

test('another round is offered only once the last planned round is done', () => {
  // Slots: squat 0-1, circuit 2-7 (A1 B1 A2 B2 A3 B3), curl 8-9.
  for (const n of [1, 3, 4, 7, 9]) {
    const { session, sets } = at(n);
    assert.equal(anotherRound(session, sets), null, `after ${n} slots`);
  }
  const { session, sets } = at(8);
  assert.equal(anotherRound(session, sets)?.start, 1);
  assert.equal(anotherRound({ ...session, cursor: { ...session.cursor, phase: 'active' } }, sets), null);
  assert.equal(anotherRound({ ...session, cursor: { ...session.cursor, ended: [1] } }, sets), null);
});

test('adding a round repeats each last set and keeps the place', () => {
  const { session, sets } = at(8, 'rest', [9]);
  const r = withAnotherRound(session, sets, 5)!;
  assert.equal(r.plan[1]!.sets.length, 4);
  assert.equal(r.plan[2]!.sets.length, 4);
  assert.deepEqual(r.plan[2]!.sets[3], { reps: 12, weight_kg: 0 });
  assert.equal(session.plan[1]!.sets.length, 3, 'the old plan is untouched');
  const slots = slotsOf(r.plan);
  // Next up is round 4's swing; the skipped curl set moved along with it.
  assert.equal(slots[r.cursor.index]!.exercise.name, 'Swing');
  assert.equal(slots[r.cursor.index]!.setIndex, 3);
  assert.deepEqual(r.cursor.skipped.map((i) => `${slots[i]!.exercise.name} ${slots[i]!.setIndex}`), ['Curl 1']);
  assert.equal(r.cursor.phase, 'rest', 'the round rest already running carries on');
  assert.equal(r.cursor.phase_started_at, 1);
});

test('a round added at the end of the session starts the round rest', () => {
  const p = plan().slice(0, 3);
  const { session, sets } = at(8, 'last', [], p);
  const r = withAnotherRound(session, sets, 999)!;
  assert.equal(r.cursor.phase, 'rest');
  assert.equal(r.cursor.rest_s, 90);
  assert.equal(r.cursor.phase_started_at, sets.at(-1)!.ended_at);
  assert.equal(r.cursor.index, 8);
});

test('an exercise skipped in the last round stays skipped in the new one', () => {
  // Push-up skipped from round 2 on (slots 5 and 7).
  const { session, sets } = at(8, 'rest', [5, 7]);
  const r = withAnotherRound(session, sets, 5)!;
  const slots = slotsOf(r.plan);
  assert.deepEqual(r.cursor.skipped.map((i) => `${slots[i]!.exercise.name} ${slots[i]!.setIndex}`), ['Push-up 1', 'Push-up 2', 'Push-up 3']);
  assert.equal(slots[r.cursor.index]!.exercise.name, 'Swing');
});

test('ending a circuit keeps the rounds started and moves on', () => {
  assert.equal(endableCircuit(at(2).session, at(2).sets), null, 'nothing of the circuit done yet');
  // Resting after round 1: end with 1 round.
  const between = at(4);
  assert.deepEqual(endableCircuit(between.session, between.sets)?.rounds, 1);
  const r = withCircuitEnded(between.session, between.sets, 5)!;
  assert.equal(r.plan[1]!.sets.length, 1);
  assert.equal(r.plan[2]!.sets.length, 1);
  const slots = slotsOf(r.plan);
  assert.equal(slots[r.cursor.index]!.exercise.name, 'Curl');
  assert.deepEqual(r.cursor.skipped, []);
  assert.deepEqual(r.cursor.ended, [1]);
  assert.equal(r.cursor.phase, 'rest');
  // Once ended, it isn't offered another round.
  const after = { ...between.session, plan: r.plan, cursor: r.cursor };
  assert.equal(anotherRound(after, between.sets), null);
});

test('ending mid-round skips what is left of that round', () => {
  // A2 done, B2 next.
  const { session, sets } = at(5, 'ready');
  const r = withCircuitEnded(session, sets, 7)!;
  assert.equal(r.plan[1]!.sets.length, 2);
  const slots = slotsOf(r.plan);
  assert.deepEqual(r.cursor.skipped.map((i) => `${slots[i]!.exercise.name} ${slots[i]!.setIndex}`), ['Push-up 1']);
  assert.equal(slots[r.cursor.index]!.exercise.name, 'Curl');
  assert.equal(r.cursor.phase_started_at, 7);
});

test('ending a circuit that closes the session leaves only Finish', () => {
  const { session, sets } = at(4, 'rest', [], plan().slice(0, 3));
  const r = withCircuitEnded(session, sets, 5)!;
  assert.equal(r.cursor.index, slotsOf(r.plan).length);
  assert.equal(r.cursor.phase, 'last');
});

// The same workout with circuit a as many rounds as possible: one set each.
const amrapPlan = (): Exercise[] =>
  plan().map((e) => (e.circuit ? { ...e, amrap: true, sets: e.sets.slice(0, 1) } : e));

test('an AMRAP circuit lines up the next round on its own', () => {
  // Slots: squat 0-1, circuit 2-3 (A1 B1), curl 4-5.
  const p = amrapPlan();
  assert.equal(withAmrapRound(at(3, 'ready', [], p).session, at(3, 'ready', [], p).sets, 5), null, 'mid-round');
  const { session, sets } = at(4, 'rest', [], p);
  const r = withAmrapRound(session, sets, 5)!;
  assert.equal(r.plan[1]!.sets.length, 2);
  const slots = slotsOf(r.plan);
  assert.equal(slots[r.cursor.index]!.exercise.name, 'Swing');
  assert.equal(slots[r.cursor.index]!.setIndex, 1);
  // A circuit with a set number of rounds waits for Add round instead.
  const fixed = at(8);
  assert.equal(withAmrapRound(fixed.session, fixed.sets, 5), null);
});

test('an AMRAP circuit that ends the plan still goes round again', () => {
  const p = amrapPlan().slice(0, 3);
  const { session, sets } = at(4, 'last', [], p);
  const r = withAmrapRound(session, sets, 5)!;
  assert.equal(r.cursor.phase, 'rest', 'the round rest runs');
  assert.equal(r.cursor.rest_s, 90);
});

test('ending an AMRAP circuit keeps the rounds started', () => {
  let s = at(4, 'rest', [], amrapPlan());
  let r = withAmrapRound(s.session, s.sets, 5)!;
  // Round 2 waiting: End offers to stop after 1 round.
  const e = endableCircuit({ ...s.session, plan: r.plan, cursor: r.cursor }, s.sets);
  assert.equal(e?.rounds, 1);
  assert.equal(e?.circuit.amrap, true);
  const ended = withCircuitEnded({ ...s.session, plan: r.plan, cursor: r.cursor }, s.sets, 6)!;
  assert.equal(ended.plan[1]!.sets.length, 1);
  assert.equal(slotsOf(ended.plan)[ended.cursor.index]!.exercise.name, 'Curl');
  assert.equal(withAmrapRound({ ...s.session, plan: ended.plan, cursor: ended.cursor }, s.sets, 7), null, 'ended stays ended');
});

test('finishing with an AMRAP round waiting drops it from the plan', () => {
  const s = at(4, 'rest', [], amrapPlan());
  const r = withAmrapRound(s.session, s.sets, 5)!;
  const trimmed = amrapTrimmed(r.plan, s.sets);
  assert.equal(trimmed[1]!.sets.length, 1);
  assert.equal(trimmed[2]!.sets.length, 1);
  assert.equal(r.plan[1]!.sets.length, 2, 'the plan passed in is untouched');
  // Never reached: left as planned.
  assert.equal(amrapTrimmed(amrapPlan(), [])[1]!.sets.length, 1);
});

test('an AMRAP stopped mid-round, or with an exercise dropped, misses nothing', () => {
  // Rounds 1 and 2 in full, then round 3's swing only.
  const s = at(4, 'rest', [], amrapPlan());
  let r = withAmrapRound(s.session, s.sets, 5)!;
  const p = r.plan;
  // s.sets: squat 1-2, then round 1's swing and push-up.
  const [swing, push] = [s.sets[2]!, s.sets[3]!];
  const sets = [...s.sets, { ...swing, id: 'r2a', set_index: 1 }, { ...push, id: 'r2b', set_index: 1 }, { ...swing, id: 'r3a', set_index: 2 }];
  p[1]!.sets.push({ ...p[1]!.sets[0]! }, { ...p[1]!.sets[0]! });
  p[2]!.sets.push({ ...p[2]!.sets[0]! }, { ...p[2]!.sets[0]! });
  const trimmed = amrapTrimmed(p, sets);
  assert.equal(trimmed[1]!.sets.length, 3, 'swing: 3 rounds');
  assert.equal(trimmed[2]!.sets.length, 2, 'push-up: 2 rounds');
  // Push-up never done at all: it keeps a round, a miss.
  assert.equal(amrapTrimmed(p, sets.filter((x) => x.exercise_index === 1))[2]!.sets.length, 1);
});

// The AMRAP plan with a 2 minute cap. Slots: squat 0-1, A1 swing 2, B1
// push-up 3, curl 4-5; slot i's set starts at i minutes.
const cappedPlan = (cap = 120): Exercise[] => amrapPlan().map((e) => (e.circuit ? { ...e, cap_seconds: cap } : e));

test("a capped AMRAP's clock starts with its first set", () => {
  const p = cappedPlan();
  const before = at(2, 'ready', [], p);
  const k = capClock(before.session, before.sets)!;
  assert.equal(k.circuit.cap, 120);
  assert.equal(k.deadline, null, 'not started');
  assert.equal(capDue(before.session, before.sets, 10_000_000), false);
  // The first set under way starts it.
  const active = { ...before.session, cursor: { ...before.session.cursor, phase: 'active' as const, phase_started_at: 125_000 } };
  assert.equal(capClock(active, before.sets)!.deadline, 245_000);

  const { session, sets } = at(3, 'ready', [], p);
  assert.equal(capClock(session, sets)!.deadline, 240_000);
  assert.equal(capDue(session, sets, 239_999), false);
  assert.equal(capDue(session, sets, 240_000), true);
  // A set under way is finished first.
  assert.equal(capDue({ ...session, cursor: { ...session.cursor, phase: 'active' } }, sets, 300_000), false);
  // Ended: no clock.
  assert.equal(capClock({ ...session, cursor: { ...session.cursor, ended: [1] } }, sets), null);
  // Uncapped (or its cap taken off, kept going past it): no clock.
  const open = at(3, 'ready', [], amrapPlan());
  assert.equal(capClock(open.session, open.sets), null);
});

test('at its cap an AMRAP ends mid-round, keeping the round started', () => {
  const { session, sets } = at(3, 'ready', [], cappedPlan());
  assert.equal(withCapReached(session, sets, 239_999), null);
  const r = withCapReached(session, sets, 240_000)!;
  assert.deepEqual(r.cursor.ended, [1]);
  assert.equal(r.plan[1]!.sets.length, 1);
  const slots = slotsOf(r.plan);
  assert.equal(slots[r.cursor.index]!.exercise.name, 'Curl');
  assert.deepEqual(r.cursor.skipped.map((i) => slots[i]!.exercise.name), ['Push-up']);
});

test('at its cap after a round, no next round lines up', () => {
  const { session, sets } = at(4, 'rest', [], cappedPlan());
  const r = withCapReached(session, sets, 300_000)!;
  assert.deepEqual(r.cursor.ended, [1]);
  assert.equal(r.cursor.index, session.cursor.index, 'the place stays: the curl is next');
  assert.equal(withAmrapRound({ ...session, cursor: r.cursor }, sets, 300_000), null);
  // Before the cap the next round comes as ever.
  assert.equal(withCapReached(session, sets, 200_000), null);
  assert.ok(withAmrapRound(session, sets, 200_000));
});

test("an AMRAP's score is its rounds and their time, to the cap", () => {
  const { sets } = at(4, 'rest', [], amrapPlan());
  // Swing from 2:00, push-up done at 3:30.
  assert.deepEqual(amrapScores(amrapPlan(), sets).map((x) => [x.letter, x.rounds, x.seconds]), [['A', 1, 90]]);
  // Capped, in a session's plan it ran its clock out: the cap is the time.
  assert.deepEqual(amrapScores(cappedPlan(60), sets).map((x) => x.seconds), [60]);
  assert.deepEqual(amrapScores(cappedPlan(600), sets).map((x) => x.seconds), [600]);
  assert.deepEqual(amrapScores(plan(), sets), [], 'not AMRAP');
});

test('a capped AMRAP stopped short of its cap loses it', () => {
  const { sets } = at(4, 'rest', [], cappedPlan());
  // Started at 2:00 with a 2 minute cap: before 4:00 it's short of it.
  assert.equal(withCapsSettled(cappedPlan(), sets, 200_000)[1]!.cap_seconds, undefined);
  assert.equal(withCapsSettled(cappedPlan(), sets, 200_000)[2]!.cap_seconds, undefined);
  assert.equal(withCapsSettled(cappedPlan(), sets, 240_000)[1]!.cap_seconds, 120, 'ran it out');
  assert.equal(withCapsSettled(cappedPlan(), sets, 200_000, () => true)[1]!.cap_seconds, 120, 'kept');
  const none = at(2, 'ready', [], cappedPlan());
  assert.equal(withCapsSettled(cappedPlan(), none.sets, 0)[1]!.cap_seconds, 120, 'not started');
  assert.equal(cappedPlan()[1]!.cap_seconds, 120, 'the plan given is untouched');
});
