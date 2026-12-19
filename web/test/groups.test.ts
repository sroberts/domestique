// Run with `npm test` (Node's own test runner; Node strips the types).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { groupLine, groupTotals, keyLine, weeklyAvg } from '../src/lib/groups.ts';

const groups = [
  { key: 'legs', label: 'Legs' },
  { key: 'posterior', label: 'Posterior chain' },
  { key: 'push', label: 'Push' },
  { key: 'pull', label: 'Pull' },
  { key: 'core', label: 'Core' },
] as const;

test('a session’s sets by group read in the groups’ order', () => {
  assert.equal(groupLine({ pull: 1, legs: 7, core: 0 }, [...groups]), 'Legs 7 · Pull 1');
  assert.equal(groupLine({}, [...groups]), '');
});

test('weeks add up by group', () => {
  const t = { groups: [...groups], weeks: [{ start: 'a', sets: { legs: 3 } }, { start: 'b', sets: { legs: 4, push: 2 } }], key_rides: { after_leg_day: { rides: 0 }, other: { rides: 0 } } };
  assert.deepEqual(groupTotals(t), { legs: 7, push: 2 });
  assert.equal(weeklyAvg(t, 'legs'), 3.5);
  assert.equal(weeklyAvg(t, 'legs', 1), 4);
  assert.equal(weeklyAvg(t, 'core'), 0);
});

test('key rides compare only with a ride on each side', () => {
  const t = (a: number, o: number) => ({ groups: [...groups], weeks: [], key_rides: { after_leg_day: { rides: a, median_if: a ? 0.8 : undefined }, other: { rides: o, median_if: o ? 0.88 : undefined } } });
  assert.equal(keyLine(t(0, 4)), '');
  assert.equal(keyLine(t(1, 4)), 'Threshold and VO2 max rides the day after a leg day: median IF 0.80 over 1 ride, against 0.88 over 4 rides otherwise.');
});
