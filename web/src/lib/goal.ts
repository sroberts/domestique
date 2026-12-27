// Words for the goal event: how far off it is, and the form it comes to.
import type { GoalView } from './types';

/** "in 12 days", "tomorrow", "today", "2 days ago". */
export function goalWhen(days: number): string {
  if (days === 0) return 'today';
  if (days === 1) return 'tomorrow';
  if (days === -1) return 'yesterday';
  return days > 1 ? `in ${days} days` : `${-days} days ago`;
}

/** A form number with its sign, as the server writes it: "+8", "-4", "0". */
export function signed(n: number): string {
  const r = Math.round(n);
  return r > 0 ? `+${r}` : String(r);
}

/** "+5 to +15". */
export function formRange(g: { form_min: number; form_max: number }): string {
  return `${signed(g.form_min)} to ${signed(g.form_max)}`;
}

/** The phase as a short tag, or '' while still building. */
export function phaseTag(g: GoalView): string {
  switch (g.phase) {
    case 'taper':
      return 'Taper';
    case 'final_week':
      return 'Final week';
    case 'day':
      return 'Race day';
    case 'past':
      return 'Done';
  }
  return '';
}

/** What the big number means. */
export function formCaption(g: GoalView): string {
  if (g.phase === 'past') return 'Form on the day';
  return g.phase === 'day' ? 'Form today' : 'Form on the day, from the plan';
}
