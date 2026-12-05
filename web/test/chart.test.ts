// Run with `npm test` (Node's own test runner; Node strips the types).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { slotAt } from '../src/lib/chart.ts';

test('a drag picks the slot under the finger, clamped to the ends', () => {
  assert.equal(slotAt(0, 20, 14), 0);
  assert.equal(slotAt(39.9, 20, 14), 1);
  assert.equal(slotAt(40, 20, 14), 2);
  assert.equal(slotAt(-30, 20, 14), 0);
  assert.equal(slotAt(10_000, 20, 14), 13);
  assert.equal(slotAt(50, 0, 14), 0);
  assert.equal(slotAt(50, 20, 0), 0);
});
