// Run with `npm test` (Node's own test runner; Node strips the types).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { compareLine, driftLine } from '../src/lib/durability.ts';

const d = (decoupling_pct: number) => ({ ef: 1.6, decoupling_pct, seconds: 4000 });

test('a ride’s drift reads in words, by how far it moved', () => {
  assert.equal(driftLine(d(0)), 'Power per beat held level from the first half to the second.');
  assert.equal(driftLine(d(-1.2)), 'Power per beat rose 1.2% from the first half to the second.');
  assert.equal(driftLine(d(3)), 'Heart rate held to power: power per beat fell 3.0% from the first half to the second.');
  assert.match(driftLine(d(7.4)), /^Heart rate drifted up against power: power per beat fell 7\.4% .* Under 5% reads as durable\.$/);
});

const span = (rides: number, ef?: number, decoupling_pct?: number) => ({ rides, ef, decoupling_pct });

test('the two spans are compared only once each has three rides', () => {
  assert.equal(compareLine({ rides: [], last_4_weeks: span(2, 1.6, 3), weeks_5_to_12: span(5, 1.4, 7) }), '');
  assert.equal(compareLine({ rides: [], last_4_weeks: span(4, 1.6, 3), weeks_5_to_12: span(0) }), '');
  assert.equal(
    compareLine({ rides: [], last_4_weeks: span(3, 1.6, 3), weeks_5_to_12: span(5, 1.42, 7) }),
    'Last 4 weeks against weeks 5 to 12: efficiency 1.60, from 1.42; drift 3.0%, from 7.0%. Medians of 3 and 5 rides.',
  );
});
