<script lang="ts">
  import { tick, untrack } from 'svelte';
  import { SvelteSet } from 'svelte/reactivity';
  import ChevronDown from '@lucide/svelte/icons/chevron-down';
  import ArrowDown from '@lucide/svelte/icons/arrow-down';
  import ArrowUp from '@lucide/svelte/icons/arrow-up';
  import ChevronLeft from '@lucide/svelte/icons/chevron-left';
  import Link2 from '@lucide/svelte/icons/link-2';
  import Unlink2 from '@lucide/svelte/icons/unlink-2';
  import Plus from '@lucide/svelte/icons/plus';
  import X from '@lucide/svelte/icons/x';
  import ActionBar from '../components/ActionBar.svelte';
  import Stepper from '../components/Stepper.svelte';
  import { AuthError, HTTPError, OfflineError, getJSON, localDate, postForJSON } from '../lib/api';
  import { roundsText, setText } from '../lib/format';
  import { link, router } from '../lib/router.svelte';
  import { sync } from '../lib/sync.svelte';
  import {
    clearToday,
    deleteTemplate,
    fetchExercises,
    fetchPlan,
    fetchTemplate,
    fetchTemplates,
    planToday,
    saveTemplate,
    shapeText,
    startTemplate,
    type ExerciseSuggestion,
  } from '../lib/templates';
  import { MAX_ROUNDS, circuitLetter } from '../lib/rounds';
  import { newId, sizeText } from '../lib/workout.svelte';
  import { activeSession } from '../lib/db';
  import type { LocalSession, Template } from '../lib/types';

  let { id }: { id: string } = $props();

  // Field values are kept as typed; they become numbers on save.
  interface DraftSet {
    key: number;
    reps: string;
    weight: string; // '' is bodyweight
  }
  interface DraftEx {
    key: number;
    name: string;
    rest: number;
    notes: string;
    sets: DraftSet[];
    /** Untouched since it was added: picking a known name may fill it in. */
    fresh: boolean;
    /** Circuit token shared with adjacent exercises; '' is straight sets.
     * Tokens are internal; saving renames them a, b, c in order. */
    circuit: string;
    /** As many rounds as possible: shared by every exercise of its circuit,
     * each then with one set, the target for every round. */
    amrap: boolean;
    /** An AMRAP's time cap in seconds, shared by its circuit; 0 for none. */
    cap: number;
  }
  /** A run of adjacent drafts sharing a circuit token: exercises[start, end). */
  interface Group {
    token: string;
    letter: string;
    start: number;
    end: number;
  }
  type Load = 'loading' | 'ready' | 'offline' | 'auth' | 'missing' | 'error';

  // The screen is keyed on the route id, so it never changes under us.
  const routeId = untrack(() => id);
  const isNew = routeId === 'new';
  const fromId = isNew ? new URLSearchParams(location.search).get('from') : null;

  let load = $state<Load>('loading');
  let tid = $state(isNew ? newId() : routeId);
  let onServer = $state(!isNew);
  let name = $state('');
  let exercises = $state<DraftEx[]>([]);
  let suggestions = $state<ExerciseSuggestion[]>([]);
  let initial = $state('');
  let showErrors = $state(false);
  let saving = $state(false);
  let saveError = $state('');
  let announce = $state('');
  let removed = $state<{ ex: DraftEx; index: number; before: Map<number, [string, number, boolean, number]> } | null>(null);
  let leaving = false;
  let pendingTo = '/workouts';
  let keySeq = 0;
  // The workout as last saved, for the heading and for Revert; null until
  // it's on the server.
  let saved = $state<Template | null>(null);
  let saveNote = $state('');
  // Exercises open for editing, by key. A saved workout opens as a list of
  // summaries; tap one to edit it.
  const open = new SvelteSet<number>();

  let summaryEl = $state<HTMLDivElement | null>(null);
  let guardDialog = $state<HTMLDialogElement | null>(null);
  let deleteDialog = $state<HTMLDialogElement | null>(null);
  let dialogBusy = $state(false);
  let dialogError = $state('');
  let deletePlanned = $state('');
  let deleteToday = $state(false);

  const kgText = (kg: number) => (kg === 0 ? '' : String(kg));

  // "Write it out": Outpost's LLM turns "5x5 squat at 100, 3x8 RDL 80" into
  // exercises, shown only when Outpost provides a model. Nothing is saved
  // until the athlete has looked it over and pressed Save.
  let aiOn = $state(false);
  let typed = $state('');
  let reading = $state(false);
  let readError = $state('');
  $effect(() => {
    getJSON<{ ai?: boolean }>('/v1/me').then(
      (m) => (aiOn = !!m.ai),
      () => (aiOn = false),
    );
  });

  async function fillFromText() {
    if (!typed.trim() || reading) return;
    reading = true;
    readError = '';
    try {
      const t = await postForJSON<{ name: string; exercises: Template['exercises'] }>('/v1/templates/parse', { text: typed });
      const read = t.exercises.map(draftOf);
      // Empty, untouched exercises give way; anything typed in is kept.
      const keep = exercises.filter((e) => !(e.fresh && !e.name.trim()));
      exercises = [...keep, ...read];
      for (const e of read) open.add(e.key);
      if (!name.trim() && t.name) name = t.name;
      typed = '';
      say(`${read.length} ${read.length === 1 ? 'exercise' : 'exercises'} added from your text. Check them, then save.`);
      if (read[0]) void focus(`ex${read[0].key}-name`);
    } catch (err) {
      readError =
        err instanceof HTTPError ? err.message
        : err instanceof OfflineError ? 'No connection. Reading a workout needs the Mac Mini.'
        : "Couldn't read that. Try again, or add the exercises below.";
    } finally {
      reading = false;
    }
  }

  function draftOf(e: Template['exercises'][number]): DraftEx {
    return {
      key: ++keySeq,
      name: e.name,
      rest: e.rest_seconds,
      notes: e.notes ?? '',
      sets: e.sets.map((s) => ({ key: ++keySeq, reps: String(s.reps), weight: kgText(s.weight_kg) })),
      fresh: false,
      circuit: e.circuit ? `c${e.circuit}` : '',
      amrap: !!e.circuit && !!e.amrap,
      cap: e.circuit && e.amrap ? (e.cap_seconds ?? 0) : 0,
    };
  }

  function blank(): DraftEx {
    const key = ++keySeq;
    open.add(key);
    return {
      key,
      name: '',
      rest: 120,
      notes: '',
      sets: [0, 1, 2].map(() => ({ key: ++keySeq, reps: '8', weight: '' })),
      fresh: true,
      circuit: '',
      amrap: false,
      cap: 0,
    };
  }

  function snapshot(): string {
    return JSON.stringify([name, exercises.map((e) => [e.name, e.rest, e.notes, e.circuit, e.amrap, e.cap, e.sets.map((s) => [s.reps, s.weight])])]);
  }

  let dirty = $derived(load === 'ready' && snapshot() !== initial);

  $effect(() => {
    void loadDraft();
  });

  async function loadDraft() {
    load = 'loading';
    try {
      const source = isNew ? fromId : routeId;
      const [sug, t] = await Promise.all([fetchExercises(), source ? fetchTemplate(source) : Promise.resolve(null)]);
      suggestions = sug;
      if (t) {
        name = isNew ? `${t.name} copy` : t.name;
        exercises = t.exercises.map(draftOf);
        if (!isNew) saved = t;
      } else {
        name = '';
        exercises = [blank()];
      }
      // A duplicate isn't saved yet, so leaving it asks first.
      initial = fromId ? '' : snapshot();
      load = 'ready';
      if (isNew) {
        await tick();
        document.getElementById('wk-name')?.focus();
      }
    } catch (err) {
      load =
        err instanceof OfflineError ? 'offline'
        : err instanceof AuthError ? 'auth'
        : err instanceof HTTPError && err.status === 404 ? 'missing'
        : 'error';
    }
  }

  // Today's plan, for a saved workout: whether it's this one, and the toggle
  // that sets or clears it. null until known (or offline).
  let planned = $state<boolean | null>(null);
  // Another workout that's today's plan, by name, so planning this one
  // never replaces it unannounced; and the one it replaced, once it has.
  let otherPlan = $state<string | null>(null);
  let replaced = $state('');
  let planBusy = $state(false);
  let planMsg = $state('');
  let planError = $state(false);
  $effect(() => {
    if (load !== 'ready' || !onServer) return;
    void untrack(() => refreshPlan());
  });
  async function refreshPlan() {
    const p = await fetchPlan(localDate());
    planned = p.stale || p.error ? null : p.data?.template_id === tid;
    const other = planned === false ? p.data?.template_id : null;
    otherPlan = other ? ((await fetchTemplates()).data?.find((t) => t.id === other)?.name ?? 'another workout') : null;
  }
  async function togglePlan() {
    if (planBusy) return;
    planBusy = true;
    planError = false;
    const was = planned;
    try {
      if (was) await clearToday();
      else await planToday(tid);
      // The write succeeded, so we know the answer; a refresh that failed
      // now would hide the button under the athlete's finger.
      planned = !was;
      replaced = was ? '' : (otherPlan ?? '');
      otherPlan = null;
      void fetchPlan(localDate()); // refresh the offline copy
    } catch (err) {
      planMsg =
        err instanceof OfflineError ? "Couldn't reach the Mac Mini. Today's plan hasn't changed."
        : err instanceof AuthError ? 'Your Outpost sign-in has expired. Reload to sign in again.'
        : failText(err);
      planError = true;
    } finally {
      planBusy = false;
    }
  }

  // Opened just to look: until something is edited, the one action is to
  // start it (or to resume the session already running). Editing turns it
  // into Save.
  let running = $state<LocalSession | null>(null);
  let starting = $state(false);
  $effect(() => {
    activeSession().then(
      (s) => (running = s ?? null),
      () => (running = null),
    );
  });
  let canStart = $derived(onServer && !dirty && !removed);
  async function startHere() {
    if (starting) return;
    starting = true;
    saveError = '';
    try {
      const s = await startTemplate(toTemplate());
      leaving = true;
      router.go(`/session/${s.id}`);
    } catch (err) {
      console.error(err);
      saveError = "Couldn't start this workout. Try again.";
      starting = false;
    }
  }

  // Unsaved changes hold navigation (in-app, Back, and closing the page).
  $effect(() => {
    router.leaveGuard = (to) => {
      if (!dirty || leaving) return true;
      pendingTo = to;
      guardDialog?.showModal();
      return false;
    };
    const onUnload = (e: BeforeUnloadEvent) => {
      if (dirty && !leaving) e.preventDefault();
    };
    window.addEventListener('beforeunload', onUnload);
    return () => {
      router.leaveGuard = null;
      window.removeEventListener('beforeunload', onUnload);
    };
  });

  function leave(to: string) {
    leaving = true;
    if (to === '/workouts' && router.prev === '/workouts') history.back();
    else router.go(to, { replace: true });
  }

  function discardAndLeave() {
    guardDialog?.close();
    leaving = true;
    router.go(pendingTo);
  }

  function flash(msg: string) {
    try {
      sessionStorage.setItem('domestique:flash', msg);
    } catch {
      /* ignore */
    }
  }

  // ---- Parsing and validation ----

  function parseReps(v: string): number | null {
    const t = v.trim();
    if (!/^\d+$/.test(t)) return null;
    const n = Number(t);
    return n >= 1 && n <= 100 ? n : null;
  }

  /** kg, 0 for bodyweight; null when not a weight we accept. */
  function parseWeight(v: string): number | null {
    const t = v.trim().replace(',', '.').toLowerCase();
    if (t === '' || t === 'bw') return 0;
    if (!/^\d+(\.\d+)?$/.test(t)) return null;
    const n = Number(t);
    if (n > 1000) return null;
    return Math.abs(n * 4 - Math.round(n * 4)) < 1e-9 ? n : null;
  }

  function weightError(v: string): string {
    const t = v.trim().replace(',', '.');
    if (/^\d+(\.\d+)?$/.test(t) && Number(t) > 1000) return 'Weight must be 1000 kg or less.';
    if (/^\d+(\.\d+)?$/.test(t)) return 'Use steps of 0.25 kg.';
    return 'Enter kg, or leave empty for bodyweight.';
  }

  const exLabel = (e: DraftEx, i: number) => e.name.trim() || `Exercise ${i + 1}`;

  const restText = (s: number) => (s % 60 === 0 ? `${s / 60} min` : s > 60 ? `${Math.floor(s / 60)} min ${s % 60} s` : `${s} s`);

  /** One line for a closed exercise: "3 sets of 8 × 60 kg · 2 min rest". */
  function summary(e: DraftEx, i: number): string {
    const sets = e.sets.map((x) => {
      const r = parseReps(x.reps);
      const w = parseWeight(x.weight);
      return r === null || w === null ? '?' : setText(r, w);
    });
    const one = new Set(sets).size === 1;
    const g = groupAt(i);
    const body = g ? (one ? `${sets[0]} each round` : sets.join(', ')) : one ? `${sets.length} ${sets.length === 1 ? 'set' : 'sets'} of ${sets[0]}` : sets.join(', ');
    const rest = g ? (g.end - 1 === i ? '' : e.rest > 0 ? `${restText(e.rest)} rest after` : '') : e.rest > 0 ? `${restText(e.rest)} rest` : '';
    return rest ? `${body} · ${rest}` : body;
  }

  const hasError = (e: DraftEx) => Object.keys(errors).some((k) => k.startsWith(`ex${e.key}-`));

  async function openEx(e: DraftEx) {
    open.add(e.key);
    await tick();
    document.getElementById(`ex${e.key}-name`)?.focus();
  }
  async function closeEx(e: DraftEx) {
    open.delete(e.key);
    await tick();
    document.getElementById(`ex${e.key}-toggle`)?.focus();
  }

  /** Grow a textarea with what's typed in it. */
  function autosize(node: HTMLTextAreaElement) {
    const fit = () => {
      node.style.height = 'auto';
      node.style.height = `${node.scrollHeight}px`;
    };
    fit();
    node.addEventListener('input', fit);
    return { destroy: () => node.removeEventListener('input', fit) };
  }

  // ---- Circuits ----

  /** The circuits in order, lettered A, B, C. */
  let groups = $derived.by(() => {
    const out: Group[] = [];
    for (let i = 0; i < exercises.length; ) {
      const token = exercises[i]!.circuit;
      let j = i + 1;
      while (token && j < exercises.length && exercises[j]!.circuit === token) j++;
      if (token) out.push({ token, letter: circuitLetter(out.length), start: i, end: j });
      i = j;
    }
    return out;
  });
  const groupAt = (i: number) => groups.find((g) => i >= g.start && i < g.end);
  /** "A2" in a circuit, else the plain position. */
  const posOf = (i: number) => {
    const g = groupAt(i);
    return g ? `${g.letter}${i - g.start + 1}` : String(i + 1);
  };
  const linked = (i: number) => !!exercises[i]?.circuit && exercises[i]!.circuit === exercises[i + 1]?.circuit;

  let tokenSeq = 0;
  const newToken = () => `n${++tokenSeq}`;

  /** Pad (copying the last set) or trim an exercise to n sets. */
  function resize(e: DraftEx, n: number) {
    while (e.sets.length < n) {
      const last = e.sets.at(-1);
      e.sets.push({ key: ++keySeq, reps: last?.reps ?? '8', weight: last?.weight ?? '' });
    }
    if (e.sets.length > n) e.sets.splice(n);
  }

  /** Repair circuits after a move or removal: a token split into two runs
   * becomes two circuits, and a circuit of one goes back to straight sets
   * (with a real rest, if it had none as a link in the chain). */
  function normalize() {
    const seen = new Set<string>();
    for (let i = 0; i < exercises.length; ) {
      const token = exercises[i]!.circuit;
      let j = i + 1;
      while (token && j < exercises.length && exercises[j]!.circuit === token) j++;
      if (token) {
        const fresh = seen.has(token) ? newToken() : token;
        seen.add(fresh);
        for (let k = i; k < j; k++) exercises[k]!.circuit = j - i > 1 ? fresh : '';
        if (j - i === 1 && exercises[i]!.rest === 0) exercises[i]!.rest = 120;
      }
      i = j;
    }
    // AMRAP belongs to circuits: straight sets lose it.
    for (const e of exercises) {
      if (!e.circuit) e.amrap = false;
      if (!e.amrap) e.cap = 0;
    }
  }

  /** Join exercise i and the one after it into a circuit, or into the
   * circuit either is already in. The newcomer takes the circuit's rounds
   * (or AMRAP); the rest between rounds stays with whichever exercise ends
   * the circuit. */
  function linkNext(i: number) {
    const a = exercises[i];
    const b = exercises[i + 1];
    if (!a || !b || linked(i)) return;
    const ga = groupAt(i);
    const gb = groupAt(i + 1);
    const rounds = ga ? a.sets.length : gb ? b.sets.length : a.sets.length;
    const amrap = ga ? a.amrap : gb ? b.amrap : false;
    const cap = ga ? a.cap : gb ? b.cap : 0;
    const token = a.circuit || b.circuit || newToken();
    const roundRest = a.rest;
    // Merge b's circuit (or b alone) into a's.
    const end = gb ? gb.end : i + 2;
    const start = ga ? ga.start : i;
    for (let k = start; k < end; k++) exercises[k]!.circuit = token;
    a.rest = 0;
    if (ga && !gb) b.rest = roundRest; // extending a circuit: its round rest moves to the new end
    const changed: string[] = [];
    for (let k = start; k < end; k++) {
      const e = exercises[k]!;
      e.amrap = amrap;
      e.cap = cap;
      if (e.sets.length !== rounds) {
        resize(e, rounds);
        changed.push(exLabel(e, k));
      }
      e.fresh = false;
    }
    const letter = circuitLetter(groups.filter((g) => g.start < start).length);
    const count = amrap ? 'as many rounds as possible' : roundsText(rounds);
    say(
      `${exLabel(a, i)} and ${exLabel(b, i + 1)} linked in circuit ${letter}, ${count}.` +
        (changed.length ? ` ${changed.join(' and ')} now ${amrap ? 'one set a round' : roundsText(rounds)}, to match.` : ''),
    );
    void focus(`ex${a.key}-join`);
  }

  /** Split the circuit between exercise i and the next. */
  function unlink(i: number) {
    const g = groupAt(i);
    if (!g || !linked(i)) return;
    const roundRest = exercises[g.end - 1]!.rest;
    const token = newToken();
    for (let k = i + 1; k < g.end; k++) exercises[k]!.circuit = token;
    exercises[i]!.rest = roundRest; // the left part now ends here
    normalize();
    say(`Unlinked ${exLabel(exercises[i]!, i)} from ${exLabel(exercises[i + 1]!, i + 1)}.`);
    void focus(`ex${exercises[i]!.key}-join`);
  }

  /** Rest in 15 s steps, 0 to 900 (store.MaxRestSeconds). */
  const stepRest = (e: DraftEx, d: -1 | 1) => (e.rest = Math.max(0, Math.min(900, e.rest + d * 15)));

  function setRounds(g: Group, n: number) {
    if (n < 1 || n > MAX_ROUNDS) return;
    for (let k = g.start; k < g.end; k++) {
      resize(exercises[k]!, n);
      exercises[k]!.fresh = false;
    }
    say(`Circuit ${g.letter}: ${roundsText(n)}.`);
  }

  /** Each circuit's rounds before it went AMRAP, by token, then exercise
   * key, to go back to. Forgotten once the circuit's members change. */
  const roundsBefore = new Map<string, { members: string; sets: Map<number, DraftSet[]> }>();
  const membersOf = (g: Group) => exercises.slice(g.start, g.end).map((e) => e.key).join(',');

  /** Make a circuit as many rounds as possible, or a set number again. AMRAP
   * keeps one set per exercise: the target for every round. Going back
   * restores the rounds as they were, unless that target was changed. */
  function setAmrap(g: Group, on: boolean) {
    const members = exercises.slice(g.start, g.end);
    if (on) roundsBefore.set(g.token, { members: membersOf(g), sets: new Map(members.map((e) => [e.key, e.sets.map((s) => ({ ...s }))])) });
    const saved = roundsBefore.get(g.token);
    const before = !on && saved?.members === membersOf(g) ? saved.sets : null;
    const n = on ? 1 : (before?.get(members[0]!.key)?.length ?? 3);
    if (!on) roundsBefore.delete(g.token);
    for (const e of members) {
      const was = before?.get(e.key);
      const same = was && was.length === n && was[0]!.reps === e.sets[0]?.reps && was[0]!.weight === e.sets[0]?.weight;
      e.amrap = on;
      if (!on) e.cap = 0;
      if (!on && same) e.sets = was.map((s) => ({ ...s, key: ++keySeq }));
      else resize(e, n);
      e.fresh = false;
    }
    say(`Circuit ${g.letter}: ${on ? 'as many rounds as possible' : roundsText(n)}.`);
  }

  /** The time caps an AMRAP steps through, in minutes; 0 is none. */
  const CAPS = [0, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 15, 16, 18, 20, 25, 30, 35, 40, 45, 50, 60];
  /** Step an AMRAP's time cap to the next one in CAPS, up or down. */
  function stepCap(g: Group, dir: -1 | 1) {
    const m = exercises[g.start]!.cap / 60;
    const next = dir > 0 ? CAPS.find((x) => x > m) : [...CAPS].reverse().find((x) => x < m);
    if (next === undefined) return;
    for (const e of exercises.slice(g.start, g.end)) {
      e.cap = next * 60;
      e.fresh = false;
    }
    say(`Circuit ${g.letter}: ${next ? `${next} minute cap` : 'no time cap, until you end it'}.`);
  }

  function validate(): Record<string, string> {
    const err: Record<string, string> = {};
    if (!name.trim()) err['wk-name'] = 'Give the workout a name.';
    else if (name.trim().length > 80) err['wk-name'] = 'Keep the name to 80 characters.';
    if (exercises.length === 0) err['add-ex'] = 'Add at least one exercise.';
    exercises.forEach((e) => {
      if (!e.name.trim()) err[`ex${e.key}-name`] = 'Name this exercise.';
      else if (e.name.trim().length > 80) err[`ex${e.key}-name`] = 'Keep the name to 80 characters.';
      e.sets.forEach((s) => {
        if (parseReps(s.reps) === null) err[`ex${e.key}-s${s.key}-reps`] = 'Reps must be a whole number from 1 to 100.';
        if (parseWeight(s.weight) === null) err[`ex${e.key}-s${s.key}-kg`] = weightError(s.weight);
      });
    });
    return err;
  }

  let errors = $derived(showErrors ? validate() : {});
  let errorList = $derived(Object.entries(errors));

  /** Error text for a field: the reps and weight of one set share a line. */
  function setErrors(e: DraftEx, s: DraftSet): string {
    return [errors[`ex${e.key}-s${s.key}-reps`], errors[`ex${e.key}-s${s.key}-kg`]].filter(Boolean).join(' ');
  }

  function fieldName(fid: string): string {
    if (fid === 'wk-name') return 'Name';
    if (fid === 'add-ex') return 'Exercises';
    const m = /^ex(\d+)(?:-s(\d+)-(reps|kg))?/.exec(fid);
    const i = exercises.findIndex((e) => e.key === Number(m?.[1]));
    const e = exercises[i];
    if (!e) return 'Field';
    if (!m?.[2]) return `Exercise ${i + 1} name`;
    const n = e.sets.findIndex((s) => s.key === Number(m[2])) + 1;
    return `${exLabel(e, i)}, set ${n} ${m[3] === 'reps' ? 'reps' : 'weight'}`;
  }

  function toTemplate(): Template {
    return {
      id: tid,
      name: name.trim(),
      updated_at: 0,
      exercises: exercises.map((e, i) => ({
        name: e.name.trim(),
        rest_seconds: e.rest,
        ...(e.notes.trim() ? { notes: e.notes.trim() } : {}),
        ...(groupAt(i) ? { circuit: groupAt(i)!.letter.toLowerCase(), ...(e.amrap ? { amrap: true, ...(e.cap ? { cap_seconds: e.cap } : {}) } : {}) } : {}),
        sets: e.sets.map((s) => ({ reps: parseReps(s.reps) ?? 0, weight_kg: parseWeight(s.weight) ?? 0 })),
      })),
    };
  }

  function failText(err: unknown): string {
    if (err instanceof OfflineError) return "Couldn't reach the Mac Mini. Your edits are still here; try again when you're connected.";
    if (err instanceof AuthError) return 'Your Outpost sign-in has expired. Sign in again, then save.';
    return err instanceof Error ? err.message : 'Something went wrong.';
  }

  async function save() {
    if (saving) return;
    showErrors = true;
    saveError = '';
    const bad = validate();
    if (Object.keys(bad).length > 0) {
      for (const e of exercises) if (Object.keys(bad).some((k) => k.startsWith(`ex${e.key}-`))) open.add(e.key);
      await tick();
      summaryEl?.focus();
      return;
    }
    saving = true;
    try {
      await saveTemplate(toTemplate());
    } catch (err) {
      saveError = failText(err);
      saving = false;
      return;
    }
    saving = false;
    saved = $state.snapshot(toTemplate()) as Template;
    initial = snapshot();
    showErrors = false;
    open.clear();
    void fetchTemplates(); // refresh the offline copy
    if (!onServer) {
      onServer = true;
      history.replaceState(null, '', `/workouts/${tid}`);
    }
    // Stay here: the bar turns back to Start, so "change a weight, then
    // start" is two taps.
    saveNote = `Saved ${name.trim()}.`;
    say(saveNote);
  }

  // Back to the workout as last saved.
  function revert() {
    if (!saved) return;
    name = saved.name;
    exercises = saved.exercises.map(draftOf);
    initial = snapshot();
    showErrors = false;
    removed = null;
    open.clear();
    say('Changes undone. Back to the saved workout.');
  }

  // Editing again clears the "Saved" note.
  $effect(() => {
    if (dirty) saveNote = '';
  });

  // ---- Editing ----

  function say(msg: string) {
    announce = '';
    void tick().then(() => (announce = msg));
  }

  async function focus(fid: string) {
    await tick();
    document.getElementById(fid)?.focus();
  }

  function setField(e: DraftEx, i: number, field: 'reps' | 'weight', value: string) {
    e.fresh = false;
    const first = e.sets[0];
    // While every set matches, set 1 speaks for all of them.
    if (i === 0 && first && e.sets.length > 1 && e.sets.every((s) => s[field] === first[field])) {
      for (const s of e.sets) s[field] = value;
    } else {
      const s = e.sets[i];
      if (s) s[field] = value;
    }
  }

  function tidyWeight(s: DraftSet) {
    const w = parseWeight(s.weight);
    if (w === 0) s.weight = '';
    else if (w !== null) s.weight = String(w);
  }

  function pickName(e: DraftEx) {
    if (!e.fresh) return;
    const sug = suggestions.find((x) => x.name.toLowerCase() === e.name.trim().toLowerCase());
    if (!sug || sug.sets.length === 0) return;
    e.sets = sug.sets.map((s) => ({ key: ++keySeq, reps: String(s.reps), weight: kgText(s.weight_kg) }));
    e.fresh = false;
    const i = exercises.indexOf(e);
    const g = groupAt(i);
    if (g) {
      // In a circuit the rounds and rest belong to the circuit.
      resize(e, exercises[g.start === i ? i + 1 : g.start]!.sets.length);
    } else {
      e.rest = sug.rest_seconds;
    }
    const s0 = sug.sets[0]!;
    say(`Filled in from ${sug.last_at ? 'last time' : 'your other workouts'}: ${sug.sets.length} × ${setText(s0.reps, s0.weight_kg).replace(/^\d+ × /, `${s0.reps} at `)}.`);
  }

  function addSet(e: DraftEx) {
    const last = e.sets.at(-1);
    e.sets.push({ key: ++keySeq, reps: last?.reps ?? '8', weight: last?.weight ?? '' });
    e.fresh = false;
    say(`Set ${e.sets.length} added.`);
  }

  function removeSet(e: DraftEx, i: number) {
    if (e.sets.length <= 1) return;
    e.sets.splice(i, 1);
    e.fresh = false;
    say(`Set ${i + 1} removed. ${e.sets.length} left.`);
    void focus(`ex${e.key}-add`);
  }

  function addExercise() {
    const e = blank();
    exercises.push(e);
    removed = null;
    void focus(`ex${e.key}-name`);
  }

  /** Move an exercise one place. Inside a circuit it swaps with its
   * neighbour; at the circuit's edge it steps out to straight sets. A
   * straight exercise hops over a whole circuit rather than into it. */
  function move(i: number, dir: -1 | 1) {
    const a = exercises[i];
    if (!a) return;
    const g = groupAt(i);
    const edge = g && (dir === -1 ? i === g.start : i === g.end - 1);
    let j = i;
    if (g && edge) {
      // Leaving: the round rest stays with the circuit's end.
      if (i === g.end - 1 && g.end - g.start > 2) exercises[i - 1]!.rest = a.rest;
      a.circuit = '';
      if (a.rest === 0) a.rest = 120;
      normalize();
      say(`${exLabel(a, i)} moved out of circuit ${g.letter}.`);
    } else if (g) {
      j = i + dir;
      const b = exercises[j]!;
      // The last exercise's rest is the circuit's round rest: it stays put.
      if (j === g.end - 1 || i === g.end - 1) [a.rest, b.rest] = [b.rest, a.rest];
      exercises[i] = b;
      exercises[j] = a;
      say(`${exLabel(a, j)} moved to ${posOf(j)}.`);
    } else {
      const ng = groupAt(i + dir);
      if (!exercises[i + dir]) return;
      j = ng ? (dir === -1 ? ng.start : ng.end - 1) : i + dir;
      exercises.splice(i, 1);
      exercises.splice(j, 0, a);
      say(`${exLabel(a, j)} moved to ${j + 1} of ${exercises.length}.`);
    }
    const canKeep = dir === -1 ? j > 0 : j < exercises.length - 1;
    void focus(`ex${a.key}-${(dir === -1) === canKeep ? 'up' : 'down'}`);
  }

  function removeExercise(i: number) {
    const e = exercises[i];
    if (!e) return;
    // Removing can dissolve a circuit; undo puts every link back as it was.
    const before = new Map(exercises.map((x) => [x.key, [x.circuit, x.rest, x.amrap, x.cap] as [string, number, boolean, number]]));
    const g = groupAt(i);
    if (g && i === g.end - 1 && g.end - g.start > 2) exercises[i - 1]!.rest = e.rest;
    exercises.splice(i, 1);
    normalize();
    removed = { ex: e, index: i, before };
    say(`${exLabel(e, i)} removed.`);
    const next = exercises[i] ?? exercises[i - 1];
    void focus(next ? (open.has(next.key) ? `ex${next.key}-name` : `ex${next.key}-toggle`) : 'add-ex');
  }

  function undoRemove() {
    if (!removed) return;
    const { ex, index, before } = removed;
    exercises.splice(Math.min(index, exercises.length), 0, ex);
    for (const x of exercises) {
      const b = before.get(x.key);
      if (b) [x.circuit, x.rest, x.amrap, x.cap] = b;
    }
    removed = null;
    open.add(ex.key);
    say(`${exLabel(ex, index)} is back.`);
    void focus(`ex${ex.key}-name`);
  }

  // ---- After save, duplicate, delete ----

  async function askDelete() {
    dialogError = '';
    deletePlanned = '';
    deleteToday = false;
    const p = await fetchPlan(localDate());
    deleteToday = !p.stale && p.data?.template_id === tid;
    deleteDialog?.showModal();
  }

  async function confirmDelete() {
    dialogBusy = true;
    dialogError = '';
    try {
      const refused = await deleteTemplate(tid, deleteToday || !!deletePlanned);
      if (refused) {
        deletePlanned = refused.planned;
        dialogBusy = false;
        return;
      }
    } catch (err) {
      dialogError = failText(err);
      dialogBusy = false;
      return;
    }
    deleteDialog?.close();
    void fetchTemplates();
    flash(`Deleted ${name.trim() || 'the workout'}.`);
    leave('/workouts');
  }
</script>

<div class="visually-hidden" aria-live="polite">{announce}</div>

<main class="page">
  <header class="top">
    <a class="back" href="/workouts" use:link><ChevronLeft size={20} aria-hidden="true" />Workouts</a>
  </header>

  {#if load === 'loading'}
    <h1>{isNew ? 'New workout' : 'Workout'}</h1>
  {:else if load === 'offline'}
    <section class="state">
      <h1>Editing needs the Mac Mini</h1>
      <p class="muted">You're offline. Saved workouts can still be started from Workouts; changes wait until you're connected.</p>
      <div class="row-btns">
        <button class="btn" onclick={() => loadDraft()}>Try again</button>
        <a class="btn btn-quiet" href="/workouts" use:link>Back to workouts</a>
      </div>
    </section>
  {:else if load === 'auth'}
    <section class="state">
      <h1>Sign in to edit</h1>
      <p class="muted">Your Outpost sign-in has expired.</p>
      <button class="btn" onclick={() => location.reload()}>Sign in again</button>
    </section>
  {:else if load === 'missing'}
    <section class="state">
      <h1>This workout is gone</h1>
      <p class="muted">It may have been deleted. Past sessions of it are still in your history.</p>
      <a class="btn" href="/workouts" use:link>Back to workouts</a>
    </section>
  {:else if load === 'error'}
    <section class="state">
      <h1>Couldn't load this workout</h1>
      <button class="btn" onclick={() => loadDraft()}>Try again</button>
    </section>
  {:else}
    {@const shape = toTemplate().exercises}
    <h1>{saved ? saved.name : fromId ? 'Copy of workout' : 'New workout'}</h1>
    {#if shape.length > 0 && exercises.some((e) => e.name.trim())}
      <p class="shape mono">{sizeText(shape)} · {shapeText(shape)}</p>
    {/if}

    <!-- Today's plan is saved the moment it's changed, apart from Save workout. -->
    {#if onServer && planned !== null}
      <div class="plan-line">
        <p class="plan-state" role="status">
          {planned
            ? replaced ? `Today's plan now, in place of ${replaced}.` : "Today's plan."
            : otherPlan ? `Today's plan is ${otherPlan}.` : 'Nothing planned today.'}
        </p>
        <button class="btn" onclick={togglePlan} disabled={planBusy}>
          {planned ? "Clear today's plan" : otherPlan ? 'Plan this instead' : "Make it today's plan"}
        </button>
        {#if planError}<p class="plan-msg" role="alert">{planMsg}</p>{/if}
      </div>
    {/if}

    {#if sync.status === 'offline'}
      <p class="notice">You're offline. Saving needs the Mac Mini; your edits stay on this screen until then.</p>
    {/if}

    {#if errorList.length > 0}
      <div class="summary" bind:this={summaryEl} tabindex="-1" role="alert" aria-labelledby="sum-h">
        <h2 id="sum-h">{errorList.length === 1 ? 'One thing to fix' : `${errorList.length} things to fix`} before saving</h2>
        <ul>
          {#each errorList as [fid, msg] (fid)}
            <li><button class="linkish" onclick={() => document.getElementById(fid)?.focus()}>{fieldName(fid)}: {msg}</button></li>
          {/each}
        </ul>
      </div>
    {/if}

    <div class="field">
      <label class="fl" for="wk-name">Name</label>
      <input
        id="wk-name"
        class="text"
        bind:value={name}
        maxlength="80"
        autocomplete="off"
        placeholder="Upper B"
        aria-invalid={!!errors['wk-name']}
        aria-describedby={errors['wk-name'] ? 'wk-name-err' : undefined}
      />
      {#if errors['wk-name']}<p id="wk-name-err" class="err">{errors['wk-name']}</p>{/if}
    </div>

    <datalist id="exercise-names">
      {#each suggestions as s (s.name)}<option value={s.name}></option>{/each}
    </datalist>

    {#if aiOn}
      <details class="write-out">
        <summary>Write it out instead</summary>
        <label class="fl" for="wk-text">Type the workout the way you'd jot it down</label>
        <textarea id="wk-text" class="text" rows="3" maxlength="4000" bind:value={typed}
          placeholder="5x5 back squat at 100, 3x8 RDL 80, 3x10 split squat 20s, rest 2 min"></textarea>
        <button class="btn" onclick={fillFromText} disabled={reading || !typed.trim()} aria-busy={reading}>
          {reading ? 'Reading…' : 'Fill in the exercises'}
        </button>
        {#if readError}<p class="err" role="alert">{readError}</p>{/if}
      </details>
    {/if}

    <ol class="exercises" aria-label="Exercises">
      {#each exercises as e, i (e.key)}
        {@const label = exLabel(e, i)}
        {@const g = groupAt(i)}
        {@const inG = !!g}
        <li
          class="ex"
          class:in-circuit={inG}
          class:c-first={g?.start === i}
          class:c-last={g && g.end - 1 === i}
          class:closed={!open.has(e.key)}
          aria-labelledby={open.has(e.key) ? `ex${e.key}-n ex${e.key}-name` : `ex${e.key}-toggle`}
        >
          {#if g && g.start === i}
            {@const rounds = e.sets.length}
            {@const endEx = exercises[g.end - 1]!}
            <div
              class="c-head"
              role="group"
              aria-label={`Circuit ${g.letter}, ${g.end - g.start} exercises, ${e.amrap ? `as many rounds as possible${e.cap ? ` in ${e.cap / 60} minutes` : ''}` : roundsText(rounds)}`}
            >
              <div class="c-title">
                <span class="c-name">Circuit {g.letter}</span>
                <span class="muted c-sub">
                  {g.end - g.start} exercises, one set of each per round{e.amrap ? (e.cap ? `, as many as you can in ${e.cap / 60} min` : ', until you end it') : ''}
                </span>
              </div>
              <!-- The choice comes before the controls it changes. -->
              <label class="amrap">
                <input type="checkbox" id={`ex${e.key}-amrap`} checked={e.amrap} onchange={(ev) => setAmrap(g, ev.currentTarget.checked)} />
                As many rounds as possible (AMRAP)
              </label>
              <div class="c-rounds">
                {#if e.amrap}
                  <!-- Takes the Rounds stepper's place: an AMRAP runs to its cap, or until it's ended. -->
                  <Stepper
                    label="Time cap, minutes"
                    unit="Time cap, min"
                    value={e.cap ? String(e.cap / 60) : 'None'}
                    canDecrease={e.cap > 0}
                    canIncrease={e.cap < CAPS[CAPS.length - 1]! * 60}
                    onstep={(d) => stepCap(g, d)}
                  />
                {:else}
                  <Stepper label="Rounds" value={String(rounds)} canDecrease={rounds > 1} onstep={(d) => setRounds(g, rounds + d)} />
                {/if}
                <!-- One round has nothing between rounds to rest; an AMRAP always has more. -->
                {#if rounds > 1 || e.amrap}
                  <Stepper label="Rest between rounds, seconds" value={String(endEx.rest)} canDecrease={endEx.rest > 0} onstep={(d) => stepRest(endEx, d)} />
                {/if}
              </div>
            </div>
          {/if}
          {#if !open.has(e.key)}
            <button
              class="ex-sum"
              class:invalid={hasError(e)}
              id={`ex${e.key}-toggle`}
              aria-expanded="false"
              aria-label={`Edit ${label}, ${posOf(i)}`}
              aria-describedby={`ex${e.key}-sumsets${e.notes.trim() ? ` ex${e.key}-sumnotes` : ''}${hasError(e) ? ` ex${e.key}-sumerr` : ''}`}
              onclick={() => openEx(e)}
            >
              <span class="num ex-n" aria-hidden="true">{posOf(i)}</span>
              <span class="sum-main">
                <span class="sum-name">{label}</span>
                <span class="sum-sets mono" id={`ex${e.key}-sumsets`}>{summary(e, i)}</span>
                {#if e.notes.trim()}<span class="sum-notes" id={`ex${e.key}-sumnotes`}>{e.notes.trim()}</span>{/if}
                {#if hasError(e)}<span class="sum-err" id={`ex${e.key}-sumerr`}>Needs fixing before saving</span>{/if}
              </span>
              <ChevronDown size={20} aria-hidden="true" />
            </button>
          {:else}
          <div class="ex-head">
            <span class="num ex-n" id={`ex${e.key}-n`} aria-hidden="true">{posOf(i)}</span>
            <div class="ex-name">
              <label class="visually-hidden" for={`ex${e.key}-name`}>Exercise {i + 1} name</label>
              <input
                id={`ex${e.key}-name`}
                class="text"
                list="exercise-names"
                bind:value={e.name}
                onchange={() => pickName(e)}
                maxlength="80"
                autocomplete="off"
                autocapitalize="sentences"
                placeholder="Exercise name"
                aria-invalid={!!errors[`ex${e.key}-name`]}
                aria-describedby={errors[`ex${e.key}-name`] ? `ex${e.key}-name-err` : undefined}
              />
              {#if errors[`ex${e.key}-name`]}<p id={`ex${e.key}-name-err`} class="err">{errors[`ex${e.key}-name`]}</p>{/if}
            </div>
          </div>

          <div class="ex-body">
            <div class="sets" role="group" aria-label={`Sets for ${label}`}>
              <div class="set-row set-head" aria-hidden="true">
                <span class="label">{e.amrap ? '' : inG ? 'Rnd' : 'Set'}</span><span class="label">Reps</span><span></span><span class="label">Kg</span><span></span>
              </div>
              {#each e.sets as s, j (s.key)}
                {@const se = setErrors(e, s)}
                {@const eid = `ex${e.key}-s${s.key}-err`}
                <div class="set-row">
                  <!-- An AMRAP's one set is every round's target, not round 1's. -->
                  <span class="num set-n" aria-hidden="true">{e.amrap ? '' : j + 1}</span>
                  <input
                    id={`ex${e.key}-s${s.key}-reps`}
                    class="text numin"
                    inputmode="numeric"
                    pattern="[0-9]*"
                    autocomplete="off"
                    value={s.reps}
                    oninput={(ev) => setField(e, j, 'reps', ev.currentTarget.value)}
                    aria-label={`${label}, ${e.amrap ? 'every round' : `${inG ? 'round' : 'set'} ${j + 1}`} reps`}
                    aria-invalid={!!errors[`ex${e.key}-s${s.key}-reps`]}
                    aria-describedby={errors[`ex${e.key}-s${s.key}-reps`] ? eid : undefined}
                  />
                  <span class="times" aria-hidden="true">×</span>
                  <input
                    id={`ex${e.key}-s${s.key}-kg`}
                    class="text numin"
                    inputmode="decimal"
                    autocomplete="off"
                    placeholder="BW"
                    value={s.weight}
                    oninput={(ev) => setField(e, j, 'weight', ev.currentTarget.value)}
                    onblur={() => tidyWeight(s)}
                    aria-label={`${label}, ${e.amrap ? 'every round' : `${inG ? 'round' : 'set'} ${j + 1}`} weight in kg, empty for bodyweight`}
                    aria-invalid={!!errors[`ex${e.key}-s${s.key}-kg`]}
                    aria-describedby={errors[`ex${e.key}-s${s.key}-kg`] ? eid : undefined}
                  />
                  {#if !inG}
                    <button class="icon" onclick={() => removeSet(e, j)} disabled={e.sets.length <= 1} aria-label={`Remove set ${j + 1} of ${label}`}>
                      <X size={20} aria-hidden="true" />
                    </button>
                  {/if}
                </div>
                {#if se}<p id={eid} class="err set-err">{se}</p>{/if}
              {/each}
              {#if !inG}
                <button class="btn add-set" id={`ex${e.key}-add`} onclick={() => addSet(e)} aria-label={`Add a set to ${label}`}>
                  <Plus size={18} aria-hidden="true" /> Add set
                </button>
              {/if}
              {#if e.amrap}
                <p class="hint muted">The target for every round.</p>
              {/if}
              {#if e.sets.length > 1 && i === 0}
                <p class="hint muted">While every {inG ? 'round' : 'set'} matches, editing {inG ? 'round' : 'set'} 1 changes them all.</p>
              {/if}
            </div>

            <div class="ex-side">
              {#if g && g.end - 1 === i}
                <!-- The last exercise's rest is the circuit's: set in its header. -->
                {#if e.sets.length > 1}
                  <p class="muted round-end">Then {e.rest > 0 ? `${restText(e.rest)} rest before` : 'straight on to'} the next round.</p>
                {/if}
              {:else if g && e.rest === 0}
                <!-- No rest is the usual inside a circuit: offer it, don't show a stepper at 0. -->
                <button class="btn btn-quiet add-rest" onclick={() => (e.rest = 30)} aria-label={`Add rest after ${label}`}>
                  <Plus size={18} aria-hidden="true" /> Add rest after
                </button>
              {:else}
                <Stepper
                  label={!g ? 'Rest seconds' : 'Rest after, seconds'}
                  value={String(e.rest)}
                  canDecrease={e.rest > 0}
                  onstep={(d) => stepRest(e, d)}
                />
              {/if}
              <div class="field">
                <label class="fl" for={`ex${e.key}-notes`}>Notes <span class="muted">(optional)</span></label>
                <textarea id={`ex${e.key}-notes`} class="text notes" rows="1" bind:value={e.notes} maxlength="500" use:autosize></textarea>
              </div>
            </div>
          </div>

          <div class="ex-tools">
            <button class="btn btn-quiet" id={`ex${e.key}-up`} onclick={() => move(i, -1)} disabled={i === 0} aria-label={g?.start === i ? `Move ${label} up, out of circuit ${g.letter}` : `Move ${label} up`}>
              <ArrowUp size={18} aria-hidden="true" /> Up
            </button>
            <button class="btn btn-quiet" id={`ex${e.key}-down`} onclick={() => move(i, 1)} disabled={i === exercises.length - 1} aria-label={g && g.end - 1 === i ? `Move ${label} down, out of circuit ${g.letter}` : `Move ${label} down`}>
              <ArrowDown size={18} aria-hidden="true" /> Down
            </button>
            <button class="btn btn-quiet remove" onclick={() => removeExercise(i)} aria-label={`Remove ${label}`}>Remove</button>
            <button class="btn done" onclick={() => closeEx(e)} aria-label={`Done with ${label}`}>Done</button>
          </div>

          {#if i < exercises.length - 1}
            {@const next = exLabel(exercises[i + 1]!, i + 1)}
            <div class="join" class:joined={linked(i)}>
              {#if linked(i)}
                <button class="btn btn-quiet join-btn" id={`ex${e.key}-join`} onclick={() => unlink(i)} aria-label={`Unlink ${label} from ${next}, splitting circuit ${g?.letter}`}>
                  <Unlink2 size={18} aria-hidden="true" /> Unlink
                </button>
              {:else}
                <button class="btn btn-quiet join-btn" id={`ex${e.key}-join`} onclick={() => linkNext(i)} aria-label={`Link ${label} with ${next} as a circuit`}>
                  <Link2 size={18} aria-hidden="true" /> Link with next
                </button>
              {/if}
            </div>
          {/if}
          {/if}
        </li>
      {/each}
    </ol>

    <button
      class="btn add-ex"
      id="add-ex"
      onclick={addExercise}
      aria-describedby={errors['add-ex'] ? 'add-ex-err' : undefined}
    ><Plus size={20} aria-hidden="true" /> Add exercise</button>
    {#if errors['add-ex']}<p id="add-ex-err" class="err">{errors['add-ex']}</p>{/if}

    {#if onServer}
      <div class="more">
        <a class="btn" href={`/workouts/new?from=${encodeURIComponent(tid)}`} use:link>Duplicate</a>
        <button class="btn btn-danger" onclick={askDelete}>Delete workout</button>
      </div>
    {/if}
  {/if}
</main>

{#if load === 'ready'}
  <ActionBar>
    {#if removed}
      <div class="undo" role="status">
        <span>{exLabel(removed.ex, removed.index)} removed.</span>
        <button class="btn" onclick={undoRemove}>Undo</button>
      </div>
    {/if}
    {#if saveError}<p class="err bar-err" role="alert">{saveError}</p>{/if}
    {#if saveNote}<p class="bar-note" role="status">{saveNote}</p>{/if}
    {#if canStart && running}
      <a class="btn btn-primary" href={`/session/${running.id}`} use:link>Resume {running.name}</a>
    {:else if canStart}
      <button class="btn btn-primary" onclick={startHere} disabled={starting}>{starting ? 'Starting…' : `Start ${name.trim()}`}</button>
    {:else if saved}
      <div class="bar-row">
        <button class="btn revert" onclick={revert} disabled={saving}>Undo changes</button>
        <button class="btn btn-primary" onclick={save} disabled={saving}>{saving ? 'Saving…' : 'Save workout'}</button>
      </div>
    {:else}
      <button class="btn btn-primary" onclick={save} disabled={saving}>{saving ? 'Saving…' : 'Save workout'}</button>
    {/if}
  </ActionBar>
{/if}

<dialog bind:this={guardDialog} class="sheet" aria-labelledby="guard-h" onclick={(ev) => ev.target === guardDialog && guardDialog?.close()}>
  <div class="sheet-inner">
    <h2 id="guard-h">Discard changes?</h2>
    <p class="muted">{fromId && !onServer ? "This copy isn't saved yet." : "Your edits aren't saved."}</p>
    <div class="sheet-actions">
      <button class="btn btn-danger sheet-btn" onclick={discardAndLeave}>Discard changes</button>
      <!-- svelte-ignore a11y_autofocus -->
      <button class="btn sheet-btn" autofocus onclick={() => guardDialog?.close()}>Keep editing</button>
    </div>
  </div>
</dialog>

<dialog bind:this={deleteDialog} class="sheet" aria-labelledby="del-h" onclick={(ev) => ev.target === deleteDialog && deleteDialog?.close()}>
  <div class="sheet-inner">
    <h2 id="del-h">Delete {name.trim() || 'this workout'}?</h2>
    <p class="muted">Past sessions keep their own copy, so your history stays.</p>
    {#if deletePlanned}
      <p role="alert">{deletePlanned} Deleting clears those plans too.</p>
    {:else if deleteToday}
      <p>It's today's plan, so today's plan is cleared too.</p>
    {/if}
    {#if dialogError}<p class="err" role="alert">{dialogError}</p>{/if}
    <div class="sheet-actions">
      <button class="btn btn-danger sheet-btn" onclick={confirmDelete} disabled={dialogBusy}>
        {deletePlanned || deleteToday ? 'Delete and clear plan' : 'Delete workout'}
      </button>
      <!-- svelte-ignore a11y_autofocus -->
      <button class="btn sheet-btn" autofocus onclick={() => deleteDialog?.close()}>Keep it</button>
    </div>
  </div>
</dialog>

<style>
  .page {
    max-width: var(--page-list);
    margin: 0 auto;
    padding: calc(var(--safe-top) + var(--space-2)) var(--gutter) 0;
  }
  /* Keep a focused field clear of the fixed Save bar and tab bar. */
  .page :global(:is(input, button, a)) {
    scroll-margin-bottom: calc(var(--action-height) + var(--tabbar-h) + var(--space-7) + env(safe-area-inset-bottom));
  }
  .top {
    display: flex;
    align-items: center;
    min-height: 2.75rem;
  }
  .back {
    display: inline-flex;
    align-items: center;
    gap: var(--space-1);
    min-height: 2.75rem;
    margin-left: calc(var(--space-2) * -1);
    padding: 0 var(--space-2);
    color: var(--text-muted);
    font-weight: 600;
    text-decoration: none;
  }
  .back:hover {
    color: var(--text);
  }
  h1 {
    font-size: var(--size-heading);
    margin-top: var(--space-2);
  }
  .state {
    display: grid;
    gap: var(--space-3);
    justify-items: start;
    margin-top: var(--space-2);
  }
  .state p {
    max-width: 50ch;
  }
  .row-btns {
    display: flex;
    flex-wrap: wrap;
    gap: var(--space-2);
  }
  .notice {
    margin-top: var(--space-4);
    padding: var(--space-3) var(--space-4);
    border: var(--edge-w) solid var(--line-strong);
    border-radius: var(--radius-m);
    font-size: var(--size-small);
  }
  .summary {
    margin-top: var(--space-4);
    padding: var(--space-3) var(--space-4);
    border: var(--edge-w) solid var(--danger);
    border-radius: var(--radius-m);
  }
  .summary h2 {
    font-size: var(--size-body);
  }
  .summary ul {
    margin: var(--space-2) 0 0;
    padding-left: 1.25rem;
    font-size: var(--size-small);
  }
  .linkish {
    min-height: 2.75rem;
    padding: 0;
    border: 0;
    background: none;
    color: inherit;
    text-align: left;
    text-decoration: underline;
    text-underline-offset: 3px;
    cursor: pointer;
  }
  .field {
    display: grid;
    gap: var(--space-1);
    margin-top: var(--space-4);
  }
  .fl {
    font-size: var(--size-small);
    font-weight: 600;
  }
  .text {
    width: 100%;
    min-width: 0;
    min-height: 3rem;
    padding: 0 var(--space-3);
    border: var(--edge-w) solid var(--line-strong);
    border-radius: var(--radius-m);
    background: var(--surface);
    color: var(--text);
    font: inherit;
    font-size: var(--size-lead);
  }
  .text::placeholder {
    color: var(--text-muted);
  }
  .text[aria-invalid='true'] {
    border-color: var(--danger);
  }
  .err {
    color: var(--danger-ink);
    font-size: var(--size-small);
  }
  .exercises {
    list-style: none;
    margin: var(--space-5) 0 0;
    padding: 0;
    border-top: var(--edge-w) solid var(--line-strong);
  }
  .ex {
    padding: var(--space-4) 0 var(--space-2);
    border-bottom: var(--edge-w) solid var(--line-strong);
  }
  /* Straight exercises are divided by the link row's rule, so only the
     last exercise draws its own. */
  .ex:not(:last-child) {
    padding-bottom: 0;
    border-bottom: 0;
  }
  /* A circuit is bracketed by one neutral rule down its left side. */
  .ex.in-circuit {
    padding-left: var(--space-3);
    border-left: var(--edge-w) solid var(--line-strong);
  }
  .c-head {
    display: flex;
    flex-wrap: wrap;
    align-items: end;
    justify-content: space-between;
    gap: var(--space-3);
    margin-bottom: var(--space-4);
  }
  .c-title {
    display: grid;
    gap: var(--space-1);
  }
  .c-name {
    font-size: var(--size-lead);
    font-weight: 600;
  }
  .c-sub {
    font-size: var(--size-small);
  }
  .c-rounds {
    display: grid;
    grid-template-columns: repeat(2, minmax(0, 13rem));
    gap: var(--space-3);
    width: min(100%, 27rem);
  }
  .round-end {
    font-size: var(--size-small);
    align-self: center;
  }
  .amrap {
    display: flex;
    align-items: center;
    gap: var(--space-3);
    min-height: var(--tap-min);
    cursor: pointer;
  }
  .amrap input {
    width: 1.25rem;
    height: 1.25rem;
    accent-color: var(--signal-ink);
  }
  .join {
    display: grid;
    grid-template-columns: minmax(var(--space-4), 1fr) auto minmax(var(--space-4), 1fr);
    align-items: center;
    margin-top: var(--space-2);
  }
  .join::before,
  .join::after {
    content: '';
    border-top: var(--edge-w) solid var(--line-strong);
  }
  /* Inside a circuit the rule between exercises steps back. */
  .join.joined::before,
  .join.joined::after {
    border-top-style: dashed;
    border-top-color: var(--line);
  }
  .join-btn {
    gap: var(--space-2);
    font-size: var(--size-small);
  }
  .ex-head {
    display: grid;
    grid-template-columns: 2.75rem minmax(0, 1fr);
    align-items: start;
    gap: var(--space-2);
  }
  .ex-n {
    font-size: var(--size-stat);
    line-height: 3rem;
    text-align: center;
  }
  .ex-name {
    display: grid;
    gap: var(--space-1);
  }
  .ex-name .text {
    font-weight: 600;
  }
  .ex-body {
    display: grid;
    gap: var(--space-4);
    margin-top: var(--space-3);
  }
  .set-row {
    display: grid;
    grid-template-columns: 2rem minmax(0, 1fr) 1rem minmax(0, 1.3fr) 2.75rem;
    align-items: center;
    gap: var(--space-2);
    margin-top: var(--space-2);
  }
  .set-head {
    margin-top: 0;
  }
  .set-head .label:first-child {
    text-align: center;
  }
  .set-n {
    font-size: var(--size-heading);
    text-align: center;
    color: var(--text-muted);
  }
  .numin {
    font-family: var(--font-num);
    font-weight: 600;
    font-size: var(--size-heading);
    font-variant-numeric: tabular-nums;
    text-align: center;
    padding: 0 var(--space-2);
  }
  .numin::placeholder {
    font-family: var(--font-num);
  }
  .times {
    text-align: center;
    color: var(--text-muted);
    font-family: var(--font-num);
    font-size: calc(var(--size-body) * 1.25);
  }
  .icon {
    display: grid;
    place-items: center;
    width: 2.75rem;
    height: 2.75rem;
    border: 0;
    border-radius: var(--radius-m);
    background: transparent;
    color: var(--text-muted);
    cursor: pointer;
  }
  .icon:hover:not(:disabled) {
    color: var(--text);
    background: var(--band);
  }
  .icon:disabled {
    color: var(--line-strong);
    cursor: default;
  }
  .set-err {
    margin: var(--space-1) 0 0 calc(2rem + var(--space-2));
  }
  .add-set {
    margin: var(--space-3) 0 0 calc(2rem + var(--space-2));
  }
  .hint {
    margin: var(--space-2) 0 0 calc(2rem + var(--space-2));
    font-size: var(--size-small);
  }
  .ex-side {
    display: grid;
    gap: var(--space-2);
    align-content: start;
  }
  .ex-side .field {
    margin-top: 0;
  }
  .notes {
    font-size: var(--size-body);
    padding: 0.7rem var(--space-3);
    resize: none;
    overflow: hidden;
    line-height: 1.4;
  }
  .ex-tools {
    display: flex;
    flex-wrap: wrap;
    gap: var(--space-1);
    margin-top: var(--space-3);
    margin-left: calc(var(--space-2) * -1);
  }
  .ex-tools .remove {
    margin-left: auto;
  }
  .ex-tools .done {
    min-width: 5rem;
  }
  /* A closed exercise: one tappable summary, ruled like a list row. */
  .ex.closed {
    padding-bottom: var(--space-3);
  }
  .ex.closed:not(:last-child) {
    padding-bottom: var(--space-3);
    border-bottom: var(--rule-w) solid var(--line);
  }
  .ex.closed.in-circuit:not(.c-last) {
    border-bottom-style: dashed;
  }
  .ex-sum {
    display: grid;
    grid-template-columns: 2.75rem minmax(0, 1fr) auto;
    align-items: start;
    gap: var(--space-2);
    width: 100%;
    min-height: var(--tap-min);
    padding: 0;
    border: 0;
    background: none;
    color: inherit;
    text-align: left;
    cursor: pointer;
  }
  .ex-sum .ex-n {
    line-height: 1.6rem;
  }
  .ex-sum > :global(svg) {
    margin-top: 0.2rem;
    color: var(--text-muted);
  }
  .ex-sum:hover .sum-name {
    text-decoration: underline;
    text-underline-offset: 3px;
  }
  .sum-main {
    display: grid;
    gap: 0.25rem;
    min-width: 0;
  }
  .sum-name {
    font-size: var(--size-lead);
    font-weight: 600;
  }
  .sum-sets {
    font-size: var(--size-label);
    color: var(--text-muted);
  }
  .sum-notes {
    font-size: var(--size-small);
    color: var(--text-muted);
  }
  .sum-err {
    font-size: var(--size-small);
    font-weight: 600;
    color: var(--danger-ink);
  }
  .add-rest {
    justify-self: start;
    gap: var(--space-2);
    margin-left: calc(var(--space-2) * -1);
    font-size: var(--size-small);
  }
  .shape {
    margin-top: var(--space-1);
    font-size: var(--size-label);
    color: var(--text-muted);
  }
  .add-ex {
    width: 100%;
    min-height: var(--tap-min);
    margin-top: var(--space-4);
    border-style: dashed;
  }
  .more {
    display: flex;
    flex-wrap: wrap;
    gap: var(--space-2);
    margin-top: var(--space-6);
    padding-top: var(--space-4);
    border-top: var(--rule-w) solid var(--line);
  }
  .plan-line {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--space-2) var(--space-3);
    margin-top: var(--space-3);
    font-size: var(--size-small);
  }
  .plan-state {
    font-weight: 600;
  }
  .plan-msg {
    flex-basis: 100%;
    font-size: var(--size-small);
    color: var(--danger-ink);
  }
  .undo {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: var(--space-3);
    padding: var(--space-1) var(--space-1) var(--space-1) var(--space-4);
    border: var(--edge-w) solid var(--line-strong);
    border-radius: var(--radius-m);
    background: var(--surface);
    font-size: var(--size-small);
  }
  .bar-row {
    display: grid;
    grid-template-columns: auto minmax(0, 1fr);
    gap: var(--space-2);
  }
  .bar-row .revert {
    min-height: var(--action-height);
    background: var(--bg);
  }
  .bar-note {
    padding: var(--space-2) var(--space-3);
    background: var(--surface);
    border-radius: var(--radius-m);
    font-size: var(--size-small);
  }
  .bar-err {
    padding: var(--space-2) var(--space-3);
    background: var(--surface);
    border-radius: var(--radius-m);
  }
  @media (min-width: 700px) {
    .ex-body {
      grid-template-columns: minmax(0, 1.4fr) minmax(0, 1fr);
      gap: var(--space-6);
    }
  }
  @media (min-width: 900px) {
    .page {
      max-width: var(--page-wide);
    }
  }

  .sheet {
    margin: auto auto 0;
    width: 100%;
    max-width: 35rem;
    padding: 0;
    border: var(--rule-w) solid var(--layer-edge);
    border-bottom: 0;
    border-radius: var(--radius-m) var(--radius-m) 0 0;
    background: var(--layer);
    color: var(--text);
    box-shadow: var(--shadow-sheet);
  }
  .sheet::backdrop {
    background: var(--overlay);
  }
  .sheet[open] {
    animation: sheet-in var(--dur-enter) var(--ease-out);
  }
  @keyframes sheet-in {
    from {
      transform: translateY(1.5rem);
      opacity: 0;
    }
  }
  .sheet-inner {
    display: grid;
    gap: var(--space-3);
    padding: var(--space-5) var(--gutter) calc(var(--space-5) + env(safe-area-inset-bottom));
  }
  .sheet-inner h2 {
    font-size: var(--size-heading);
  }
  .sheet-actions {
    display: grid;
    gap: var(--space-2);
    margin-top: var(--space-2);
  }
  .sheet-btn {
    min-height: var(--tap-min);
    width: 100%;
  }
  .write-out {
    margin: var(--space-4) 0;
    display: grid;
    gap: var(--space-2);
  }
  .write-out[open] {
    padding-bottom: var(--space-2);
  }
  .write-out summary {
    cursor: pointer;
    min-height: var(--tap-min);
    display: flex;
    align-items: center;
    font-weight: 600;
  }
  .write-out textarea {
    width: 100%;
    resize: vertical;
    font: inherit;
  }
  .write-out .btn {
    justify-self: start;
  }
</style>
