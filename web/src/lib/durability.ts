// Aerobic durability, said plainly: how well heart rate held to power on a
// long steady ride, and how that has moved over 12 weeks.
import type { Durability, DurabilityTrend } from './types';

/** Drift under this reads as durable (the usual line for Pw:HR). */
export const DURABLE_PCT = 5;

const pct = (v: number) => `${Math.abs(v).toFixed(1)}%`;

/** One line on a ride's drift, from the first half to the second. */
export function driftLine(d: Durability): string {
  const v = d.decoupling_pct;
  if (v === 0) return 'Power per beat held level from the first half to the second.';
  if (v < 0) return `Power per beat rose ${pct(v)} from the first half to the second.`;
  if (v < DURABLE_PCT) return `Heart rate held to power: power per beat fell ${pct(v)} from the first half to the second.`;
  return `Heart rate drifted up against power: power per beat fell ${pct(v)} from the first half to the second. Under ${DURABLE_PCT}% reads as durable.`;
}

/** The fewest rides on each side before the two spans are set side by side. */
export const COMPARE_MIN = 3;

/** The last four weeks against the eight before, or '' until each side has
 * enough rides to say anything. */
export function compareLine(t: DurabilityTrend): string {
  const a = t.last_4_weeks;
  const b = t.weeks_5_to_12;
  if (a.rides < COMPARE_MIN || b.rides < COMPARE_MIN || a.ef == null || b.ef == null) return '';
  const ef = `efficiency ${a.ef.toFixed(2)}, from ${b.ef.toFixed(2)}`;
  const drift = a.decoupling_pct != null && b.decoupling_pct != null ? `; drift ${pct(a.decoupling_pct)}, from ${pct(b.decoupling_pct)}` : '';
  return `Last 4 weeks against weeks 5 to 12: ${ef}${drift}. Medians of ${a.rides} and ${b.rides} rides.`;
}
