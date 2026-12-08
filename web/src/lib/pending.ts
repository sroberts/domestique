// What the sync line calls the queue. Sessions and sets share it, but the
// athlete counts sets: a session record riding along with its own sets isn't
// another set, nor a change of its own. Anything else waiting (an edit to a
// session with no sets waiting, a delete) is a "change", named beside the sets
// rather than hidden by them.

export interface Waiting {
  sets: number;
  others: number;
}

/** Count live outbox entries. `sessionOf` gives a waiting set's session id. */
export function countWaiting(
  entries: { kind: string; id: string }[],
  sessionOf: (setId: string) => string | undefined,
): Waiting {
  const withSets = new Set<string>();
  let sets = 0;
  for (const e of entries) {
    if (e.kind !== 'set') continue;
    sets++;
    const s = sessionOf(e.id);
    if (s) withSets.add(s);
  }
  const others = entries.filter((e) => e.kind !== 'set' && !(e.kind === 'session' && withSets.has(e.id))).length;
  return { sets, others };
}

export function waitingNoun(sets: number, others: number): string {
  const setText = sets === 1 ? '1 set' : `${sets} sets`;
  const otherText = others === 1 ? '1 change' : `${others} changes`;
  if (sets > 0 && others > 0) return `${setText}, ${otherText}`;
  if (sets > 0) return setText;
  if (others > 0) return otherText;
  return '';
}
