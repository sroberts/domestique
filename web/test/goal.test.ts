// Run with `npm test` (Node's own test runner; Node strips the types).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { formCaption, formRange, goalWhen, phaseTag, signed } from '../src/lib/goal.ts';
import type { GoalView } from '../src/lib/types.ts';

test('how far off the goal is', () => {
  assert.equal(goalWhen(12), 'in 12 days');
  assert.equal(goalWhen(1), 'tomorrow');
  assert.equal(goalWhen(0), 'today');
  assert.equal(goalWhen(-1), 'yesterday');
  assert.equal(goalWhen(-3), '3 days ago');
});

test('form keeps its sign', () => {
  assert.equal(signed(7.6), '+8');
  assert.equal(signed(-4.2), '-4');
  assert.equal(signed(0.3), '0');
  assert.equal(formRange({ form_min: 5, form_max: 15 }), '+5 to +15');
  assert.equal(formRange({ form_min: -5, form_max: 10 }), '-5 to +10');
});

test('the phase reads as a tag, and the number says what it is', () => {
  const g = (phase: GoalView['phase']) => ({ phase }) as GoalView;
  assert.equal(phaseTag(g('build')), '');
  assert.equal(phaseTag(g('final_week')), 'Final week');
  assert.equal(formCaption(g('build')), 'Form on the day, from the plan');
  assert.equal(formCaption(g('day')), 'Form today');
  assert.equal(formCaption(g('past')), 'Form on the day');
});
