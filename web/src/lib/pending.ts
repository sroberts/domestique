// What the sync line calls the queue. Sessions and sets share it, but the
// athlete counts sets: a session record riding along isn't another set.
// Anything waiting that isn't a set (a session edit, a delete) is a "change".
export function waitingNoun(sets: number, others: number): string {
  if (sets > 0) return sets === 1 ? '1 set' : `${sets} sets`;
  if (others > 0) return others === 1 ? '1 change' : `${others} changes`;
  return '';
}
