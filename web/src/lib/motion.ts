// Timing for motion that runs in script (Svelte's transitions), where the
// CSS custom properties and the reduced-motion rule in base.css can't reach.

/** Milliseconds in a CSS time ('150ms', '0.2s', '0ms'); the fallback when it
 * isn't one (no theme loaded, or a value this can't read). */
export function parseTime(value: string, fallback: number): number {
  const m = /^\s*(-?\d*\.?\d+)(ms|s)\s*$/.exec(value);
  if (!m) return fallback;
  const n = Number(m[1]) * (m[2] === 's' ? 1000 : 1);
  return Number.isFinite(n) && n >= 0 ? n : fallback;
}

/** How long a transition timed by a token takes, as tokens.css resolves it
 * (the Outpost theme's when there is one), and 0 for a viewer who asked for
 * reduced motion. */
export function duration(prop: '--dur-state' | '--dur-enter', fallback: number): number {
  if (typeof window === 'undefined') return fallback;
  if (window.matchMedia?.('(prefers-reduced-motion: reduce)').matches) return 0;
  return parseTime(getComputedStyle(document.documentElement).getPropertyValue(prop), fallback);
}
