import { test } from 'node:test';
import assert from 'node:assert/strict';
import { waitingNoun } from '../src/lib/pending.ts';

test('one set offline reads as one set, not two', () => {
  assert.equal(waitingNoun(1, 1), '1 set');
  assert.equal(waitingNoun(3, 1), '3 sets');
});

test('a waiting session edit with no sets is a change', () => {
  assert.equal(waitingNoun(0, 1), '1 change');
  assert.equal(waitingNoun(0, 2), '2 changes');
  assert.equal(waitingNoun(0, 0), '');
});
