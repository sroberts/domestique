// Muscle groups: the words Trends and Ride Detail show. No imports beyond
// types, so Node's test runner can load it.
import type { GroupLabel, MuscleTrend } from './types';

/** A group's sets a week over the last n weeks, to one decimal. */
export function weeklyAvg(t: MuscleTrend, key: string, n = 4): number {
  const ws = t.weeks.slice(-n);
  if (!ws.length) return 0;
  const sum = ws.reduce((a, w) => a + ((w.sets as Record<string, number | undefined>)[key] ?? 0), 0);
  return Math.round((sum / ws.length) * 10) / 10;
}

/** "Legs 7 · Pull 1", in the groups' order, leaving out the empty ones. */
export function groupLine(sets: Record<string, number | undefined>, groups: GroupLabel[]): string {
  return groups
    .filter((g) => (sets[g.key] ?? 0) > 0)
    .map((g) => `${g.label} ${sets[g.key]}`)
    .join(' · ');
}

/** Every group's sets summed over the weeks. */
export function groupTotals(t: MuscleTrend): Record<string, number> {
  const out: Record<string, number> = {};
  for (const w of t.weeks) for (const [k, n] of Object.entries(w.sets)) out[k] = (out[k] ?? 0) + (n ?? 0);
  return out;
}

/** The key rides after a leg day against the rest, once both have one. */
export function keyLine(t: MuscleTrend): string {
  const { after_leg_day: a, other: o } = t.key_rides;
  if (!a.rides || !o.rides || a.median_if == null || o.median_if == null) return '';
  const n = (k: number) => `${k} ${k === 1 ? 'ride' : 'rides'}`;
  return `Threshold and VO2 max rides the day after a leg day: median IF ${a.median_if.toFixed(2)} over ${n(a.rides)}, against ${o.median_if.toFixed(2)} over ${n(o.rides)} otherwise.`;
}
