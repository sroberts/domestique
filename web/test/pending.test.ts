import { test } from 'node:test';
import assert from 'node:assert/strict';
import { countWaiting, waitingNoun } from '../src/lib/pending.ts';

const sessionOf = (id: string) => ({ s1: 'A', s2: 'A', s3: 'B' })[id];

test('one set offline reads as one set, not two', () => {
  const w = countWaiting(
    [
      { kind: 'session', id: 'A' },
      { kind: 'set', id: 's1' },
    ],
    sessionOf,
  );
  assert.deepEqual(w, { sets: 1, others: 0 });
  assert.equal(waitingNoun(w.sets, w.others), '1 set');
});

test('a delete waiting beside sets is still named', () => {
  // Discarded session X offline, then logged two sets in session A.
  const w = countWaiting(
    [
      { kind: 'session-delete', id: 'X' },
      { kind: 'session', id: 'A' },
      { kind: 'set', id: 's1' },
      { kind: 'set', id: 's2' },
    ],
    sessionOf,
  );
  assert.deepEqual(w, { sets: 2, others: 1 });
  assert.equal(waitingNoun(w.sets, w.others), '2 sets, 1 change');
});

test('an edit to a session with no sets waiting is a change', () => {
  const w = countWaiting(
    [
      { kind: 'session', id: 'C' },
      { kind: 'session', id: 'B' },
      { kind: 'set', id: 's3' },
    ],
    sessionOf,
  );
  assert.deepEqual(w, { sets: 1, others: 1 });
  assert.equal(waitingNoun(0, 1), '1 change');
  assert.equal(waitingNoun(0, 2), '2 changes');
  assert.equal(waitingNoun(3, 2), '3 sets, 2 changes');
  assert.equal(waitingNoun(0, 0), '');
});
