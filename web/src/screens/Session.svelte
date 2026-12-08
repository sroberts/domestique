<script lang="ts">
  import { tick, untrack } from 'svelte';
  import { fly } from 'svelte/transition';
  import { quintOut } from 'svelte/easing';
  import { duration } from '../lib/motion';
  import X from '@lucide/svelte/icons/x';
  import ChevronLeft from '@lucide/svelte/icons/chevron-left';
  import ChevronRight from '@lucide/svelte/icons/chevron-right';
  import TriangleAlert from '@lucide/svelte/icons/triangle-alert';
  import ActionBar from '../components/ActionBar.svelte';
  import Plate from '../components/Plate.svelte';
  import Stepper from '../components/Stepper.svelte';
  import SyncStatus from '../components/SyncStatus.svelte';
  import { sync } from '../lib/sync.svelte';
  import { buzz, chime, clock, keepAwake, primeAudio } from '../lib/device.svelte';
  import { clock as fmtClock, roundsText, setText, weight } from '../lib/format';
  import { link, router } from '../lib/router.svelte';
  import { amrapScores, circuitLetter, circuitsOf, type Circuit } from '../lib/rounds';
  import { Workout, type Slot } from '../lib/workout.svelte';
  import { weightStep } from '../lib/weights';

  let { id }: { id: string } = $props();

  let w = $state<Workout | null>(null);
  let missing = $state(false);
  let busy = $state(false);
  let dialog = $state<HTMLDialogElement | null>(null);
  let announce = $state('');
  /** The logged set whose steppers are open ("Fix"), and the slot whose
   * next-set weight stepper is open ("Change weight"). Corrections are by
   * exception: closed, rest is the clock, ±15 s and Start set. */
  let fixing = $state<string | null>(null);
  let weighing = $state<number | null>(null);

  $effect(() => {
    let cancelled = false;
    Workout.load(id).then((x) => {
      if (cancelled) return;
      if (!x) missing = true;
      else if (x.session.finished_at) router.go(`/session/${id}/summary`, { replace: true });
      else w = x;
    });
    const releaseClock = clock.use();
    const releaseWake = keepAwake();
    return () => {
      cancelled = true;
      releaseClock();
      releaseWake();
    };
  });

  let c = $derived(w?.session.cursor);
  let slot = $derived(w?.current ?? null);
  let exerciseSlots = $derived(w && slot ? w.slots.filter((s) => s.exerciseIndex === slot.exerciseIndex) : []);
  let target = $derived(w && slot ? w.target(slot) : null);
  let phaseElapsed = $derived(c ? (clock.now - c.phase_started_at) / 1000 : 0);
  let sessionElapsed = $derived(w ? (clock.now - w.session.started_at) / 1000 : 0);
  let restLeft = $derived(c && c.phase === 'rest' ? c.rest_s - phaseElapsed : 0);
  let restFraction = $derived(c && c.phase === 'rest' && c.rest_s > 0 ? Math.max(0, Math.min(1, restLeft / c.rest_s)) : 0);
  let restOver = $derived(c?.phase === 'rest' && restLeft <= 0);
  let newExercise = $derived(!!(w?.lastSet && slot && w.lastSet.exercise_index !== slot.exerciseIndex));
  /** The exercise the header and ladder show. Resting after an exercise's
   * last set, that's the one just done: the rest belongs to it, and Next
   * below names what comes after. */
  let shown = $derived.by(() => {
    const ls = w?.lastSet;
    if (!w || !slot || c?.phase !== 'rest' || !newExercise || !ls) return slot;
    return w.slots.find((s) => s.exerciseIndex === ls.exercise_index && s.setIndex === ls.set_index) ?? slot;
  });
  let shownSlots = $derived(w && shown ? w.slots.filter((s) => s.exerciseIndex === shown.exerciseIndex) : []);
  let circuits = $derived(w ? circuitsOf(w.session.plan) : []);
  /** "Circuit B", lettered as the editor and summary letter them. */
  const circuitName = (circ: Circuit) => `Circuit ${circuitLetter(circuits.findIndex((x) => x.start === circ.start))}`;
  // Circuits count rounds, not sets, and say what comes after this exercise.
  let unit = $derived<'Set' | 'Round'>(slot?.circuit ? 'Round' : 'Set');
  /** How many sets or rounds the current one is out of: none in an AMRAP
   * circuit, which goes on until it's ended. */
  let total = $derived(slot?.circuit?.amrap ? null : exerciseSlots.length);
  let ofTotal = $derived(total === null ? ' · AMRAP' : ` of ${total}`);
  let then = $derived(w && shown?.circuit ? w.nextAfter(shown.index) : null);
  /** Where a circuit goes after this exercise: the next one in the round,
   * rest before the next round, or whatever follows the circuit. */
  let thenText = $derived.by(() => {
    const circ = shown?.circuit;
    if (!circ) return '';
    const sameRound = then?.circuit?.start === circ.start && then.setIndex === shown!.setIndex;
    // An AMRAP's next round lines up only once this set is logged, so after
    // the round's last exercise it comes next, not what follows the circuit.
    if (circ.amrap && !sameRound && !c?.ended?.includes(circ.start)) {
      return w!.session.plan[circ.end - 1]!.rest_seconds > 0 ? 'rest' : `round ${shown!.setIndex + 2}`;
    }
    if (!then) return '';
    if (then.circuit?.start !== circ.start) return then.exercise.name;
    return sameRound ? then.exercise.name : 'rest';
  });
  /** "A2": a circuit exercise's place, lettered as the editor and summary letter it. */
  const place = (circ: Circuit, exerciseIndex: number) =>
    `${circuitLetter(circuits.findIndex((x) => x.start === circ.start))}${exerciseIndex - circ.start + 1}`;
  // Where this is and what's next, kept to one line: the numbers are the
  // hero. Progression notes stay on Today; only "Eased for today" stays,
  // since it explains a short ladder like 1 of 1.
  let posText = $derived.by(() => {
    if (!w || !shown) return '';
    const eased = shown.exercise.change?.startsWith('Eased') ? shown.exercise.change : '';
    return (
      shown.circuit
        ? [place(shown.circuit, shown.exerciseIndex), thenText && `then ${thenText}`, eased]
        : [`Lift ${shown.exerciseIndex + 1} of ${w.session.plan.length}`, eased]
    )
      .filter(Boolean)
      .join(' · ');
  });
  /** The splits board: a lift's sets, or in a circuit this round's
   * exercises, so the highlight moves on as the round does. */
  let ladderSlots = $derived.by(() => {
    if (!w || !shown) return [];
    const circ = shown.circuit;
    if (!circ) return shownSlots;
    return w.slots.filter((s) => s.exerciseIndex >= circ.start && s.exerciseIndex < circ.end && s.setIndex === shown.setIndex);
  });
  let formOpen = $state(false);
  /** "set 2", or "round 2" for a set done in a circuit. */
  const setWord = (exerciseIndex: number, setIndex: number) =>
    `${w?.slots.find((s) => s.exerciseIndex === exerciseIndex)?.circuit ? 'round' : 'set'} ${setIndex + 1}`;
  // Moving straight on in a circuit (no rest) skips the rest screen, so the
  // set just logged can still be corrected from the ready screen.
  let correctable = $derived(c?.phase === 'rest' || c?.phase === 'last' || (c?.phase === 'ready' && !!slot?.circuit && newExercise));

  // Signal the end of rest once per rest period: haptics where the platform
  // allows, and a screen-reader announcement everywhere.
  let alerted = $state<number | null>(null);
  $effect(() => {
    if (restOver && c && alerted !== c.phase_started_at) {
      alerted = c.phase_started_at;
      buzz();
      chime();
      announce = slot ? `Rest over. ${slot.exercise.name}, ${unit.toLowerCase()} ${slot.setIndex + 1}${ofTotal}.` : 'Rest over.';
    }
  });

  // A capped AMRAP's clock: the time left once its first set starts. At
  // the cap a set under way is finished; then the circuit ends on its own.
  let cap = $derived(w?.capClock ?? null);
  let capLeft = $derived(cap?.deadline ? (cap.deadline - clock.now) / 1000 : null);
  let capUp = $derived(capLeft !== null && capLeft <= 0);
  let timeCalled = $state<number | null>(null);
  $effect(() => {
    if (capUp && cap && c?.phase === 'active' && timeCalled !== cap.deadline) {
      timeCalled = cap.deadline;
      untrack(() => {
        buzz();
        chime();
        announce = `Time. Finish this set: ${circuitName(cap!.circuit)} ends after it.`;
      });
    }
  });
  $effect(() => {
    if (w && !busy && w.capDue(clock.now)) untrack(() => act(async () => void (await w!.endAtCap())));
  });
  $effect(() => {
    const k = w?.capEnded;
    if (!k) return;
    untrack(() => {
      const score = amrapScores(w!.session.plan, w!.sets).find((x) => x.circuit.start === k.start);
      endedName = circuitName(k);
      ended = `Time: ${endedName} ended.`;
      announce = `Time. ${endedName} ended after ${roundsText(score?.rounds ?? 0)}. Undo to keep going past the cap, until the next set starts.`;
      if (timeCalled !== cap?.deadline) {
        buzz();
        chime();
      }
      w!.capEnded = null;
    });
  });

  let failed = $state('');
  async function act(fn: () => Promise<void>) {
    if (busy) return;
    busy = true;
    failed = '';
    try {
      await fn();
    } catch (e) {
      // Kept on this device either way: say so, so nothing looks lost.
      console.error(e);
      failed = "That didn't go through. Your sets are still here; try again.";
    } finally {
      busy = false;
    }
  }

  const start = () => act(() => w!.startSet());
  const finishSet = () => {
    primeAudio(); // a tap: lets the rest-over chime play later
    return act(() => w!.finishSet());
  };
  const finishSession = () =>
    act(async () => {
      await w!.finish();
      try {
        sessionStorage.setItem('domestique:just-finished', id);
      } catch {
        /* ignore */
      }
      router.go(`/session/${id}/summary`, { replace: true });
    });
  const discard = () =>
    act(async () => {
      dialog?.close();
      await w!.discard();
      router.go('/', { replace: true });
    });
  // A session with nothing (or almost nothing) in it can be thrown away
  // rather than kept as training.
  let discardable = $derived(!!w && (w.sets.length <= 1 || sessionElapsed < 120));
  let discardArmed = $state(false);
  // What End can change instead of stopping: end the circuit (not in its
  // last planned round, where it would end anyway, unless it's AMRAP and
  // goes on) or skip an exercise.
  let planChanges = $derived.by(() => {
    if (!w || !c || c.phase === 'last') return [];
    const out: ('end' | 'skip')[] = [];
    if (w.endable && (w.endable.circuit.amrap || w.endable.rounds < w.endable.circuit.rounds)) out.push('end');
    if (slot && c.phase !== 'active') out.push('skip');
    return out;
  });
  let planOpen = $state(false);
  let disarmed = $state(false); // let go by the timer, for the live region
  let planHead = $state<HTMLElement>();
  let planToggle = $state<HTMLElement>();
  async function openPlan() {
    discardArmed = false;
    planOpen = true;
    await tick();
    planHead?.focus(); // the heading, not a choice: Enter mustn't change the plan
  }
  async function closePlan() {
    planOpen = false;
    await tick();
    planToggle?.focus();
  }
  // Two separate taps: a quick double-tap only arms it.
  let armedAt = 0;
  function tapDiscard() {
    if (!discardArmed) {
      discardArmed = true;
      armedAt = performance.now();
    } else if (performance.now() - armedAt > 400) discard();
  }
  // An armed Discard lets go after a few seconds: a stray tap later can't discard.
  $effect(() => {
    if (!discardArmed) return;
    disarmed = false;
    const t = setTimeout(() => ((discardArmed = false), (disarmed = true)), 4000);
    return () => clearTimeout(t);
  });
  const skipExercise = () =>
    act(async () => {
      dialog?.close();
      await w!.skipExercise();
      if (w!.session.finished_at) router.go(`/session/${id}/summary`, { replace: true });
    });

  // A circuit's rounds can change mid-session: one more after the last
  // planned round, or stop with the rounds done so far.
  const addRound = () =>
    act(async () => {
      const circ = w!.roundsDone!;
      await w!.addRound();
      announce = `${circuitName(circ)}: round ${circ.rounds + 1} added.`;
    });
  const endCircuit = () =>
    act(async () => {
      dialog?.close();
      const e = w!.endable!;
      await w!.endCircuit();
      endedName = circuitName(e.circuit);
      ended = `${endedName} ended.`;
      announce = `${circuitName(e.circuit)} ended after ${roundsText(e.rounds)}. Undo is offered until the next set starts.`;
    });
  /** What the last End circuit did, shown with its undo. */
  let ended = $state('');
  let endedName = $state('');
  const undoEnd = async () => {
    await act(async () => {
      await w!.undoEndCircuit();
      announce = `${endedName} is back on.`;
      ended = '';
    });
    // The Undo row is gone: focus goes to the way back out again, or to the
    // next step where there's none (mid-round). Not before act is done:
    // buttons are disabled while it runs, and can't take focus.
    await tick();
    (document.querySelector<HTMLElement>('.end-circuit') ?? document.querySelector<HTMLElement>('.btn-primary'))?.focus();
  };
  // Between rounds (resting before the next one starts), ending is offered
  // in place, not only from End.
  let betweenRounds = $derived(!!slot && !!w?.lastSet && slot.setIndex > w.lastSet.set_index);
  /** Each AMRAP circuit's rounds and time, for the end of the session: its score. */
  let amrapRounds = $derived(w ? amrapScores(w.session.plan, w.sets) : []);
  /** Done as planned: the last set is logged, or all that's left is the
   * next round of an AMRAP circuit that ends the workout. */
  let complete = $derived.by(() => {
    if (!w || !c) return false;
    if (c.phase === 'last') return true;
    const circ = slot?.circuit;
    if (!circ?.amrap || !betweenRounds || c.phase === 'active') return false;
    return w.slots.slice(c.index).every((s) => c.skipped.includes(s.index) || s.circuit?.start === circ.start);
  });

  function ladderState(s: Slot): 'done' | 'current' | 'skipped' | 'todo' {
    if (!w || !c) return 'todo';
    if (c.skipped.includes(s.index)) return 'skipped';
    if (s.index < c.index) return 'done';
    return s.index === c.index ? 'current' : 'todo';
  }

  /** Brings a stepper that just opened into view, clear of the action bar
   * (the page's scroll-padding), if it opened below the fold. */
  function reveal(node: HTMLElement) {
    const smooth = !matchMedia('(prefers-reduced-motion: reduce)').matches;
    node.scrollIntoView({ block: 'nearest', behavior: smooth ? 'smooth' : 'auto' });
  }

  const compact = (reps: number, kg: number) => `${reps}×${weight(kg)}`;

  /** The weight a round's rung shows: as logged once done, else the target. */
  function rungWeight(s: Slot, st: string): string {
    const rec = st === 'done' ? w?.sets.find((x) => x.exercise_index === s.exerciseIndex && x.set_index === s.setIndex) : undefined;
    return weight(rec ? rec.weight_kg : w!.target(s).weight_kg);
  }

  function doneText(s: Slot): string {
    const rec = w?.sets.find((x) => x.exercise_index === s.exerciseIndex && x.set_index === s.setIndex);
    return rec ? compact(rec.reps, rec.weight_kg) : '';
  }

  // Space starts and finishes sets from a keyboard (an iPad on a stand),
  // unless focus is on a control that already uses it.
  function onKey(e: KeyboardEvent) {
    if (!c || e.code !== 'Space' || e.repeat || e.metaKey || e.ctrlKey || e.altKey || busy || dialog?.open) return;
    const t = e.target as HTMLElement | null;
    if (t?.closest('button, a, input, textarea, select, [role="button"], [role="radio"], [contenteditable="true"]')) return;
    if (c.phase === 'ready' || (c.phase === 'rest' && slot)) {
      e.preventDefault();
      start();
    } else if (c.phase === 'active') {
      e.preventDefault();
      finishSet();
    }
  }
</script>

<!-- The weight for the set about to start, changeable before it does. It
     carries to the rest of the exercise; the plan's weight stays the target. -->
{#snippet nextWeight()}
  {#if w && slot && target}
    {@const open = weighing === slot.index}
    <div class="next-weight">
      <div class="toggle-row">
        <button class="btn btn-quiet toggle" aria-expanded={open} aria-controls="next-weight-step" onclick={() => (weighing = open ? null : slot.index)}>
          {open ? 'Done' : 'Change weight'}
        </button>
        <p class="muted next-planned" aria-live="polite">
          {#if target.weight_kg !== slot.target.weight_kg}Planned {slot.target.weight_kg === 0 ? 'bodyweight' : `${weight(slot.target.weight_kg)} kg`}{/if}
        </p>
      </div>
      {#if open}
        <div id="next-weight-step" class="half" use:reveal>
          <Stepper
            label="Next set weight"
            unit={target.weight_kg === 0 ? 'Weight' : 'kg'}
            value={target.weight_kg === 0 ? 'BW' : weight(target.weight_kg)}
            canDecrease={target.weight_kg > 0}
            onstep={(d) => w!.adjustNext(d)}
          />
        </div>
      {/if}
    </div>
  {/if}
{/snippet}

{#snippet endText(e: { circuit: Circuit; rounds: number })}End {circuitName(e.circuit)} after {roundsText(e.rounds)}{/snippet}
{#snippet planChange(p: 'end' | 'skip')}
  {#if p === 'end' && w?.endable}
    <button class="btn sheet-btn" onclick={endCircuit}>{@render endText(w.endable)}</button>
  {:else if p === 'skip' && slot}
    <button class="btn sheet-btn" onclick={skipExercise}>
      {#if slot.circuit?.amrap}Drop {slot.exercise.name} from the rounds{:else}Skip the rest of {slot.exercise.name}{/if}
    </button>
  {/if}
{/snippet}

<div class="visually-hidden" aria-live="assertive">{announce}</div>

<svelte:window onkeydown={onKey} />

{#if missing}
  <main class="session">
    <h1 class="gone">This session isn't on this device.</h1>
    <p class="muted">Sessions are logged on the phone that started them. Finished sessions are in Recent sessions on the Today screen.</p>
    <a class="btn" href="/" use:link>Back to today</a>
  </main>
{:else if w && c}
  <main class="session" class:resting={c.phase === 'rest'}>
    <header class="top">
      <button class="btn btn-quiet end" onclick={() => dialog?.showModal()}>
        <X size={20} aria-hidden="true" /> End
      </button>
      <p class="mono elapsed"><span class="visually-hidden">Session time </span>{w.session.name} · {fmtClock(sessionElapsed)}</p>
    </header>
    <!-- Quiet unless something is waiting: sets are safe on the phone either way. -->
    {#if sync.pending > 0 && sync.status !== 'syncing' && sync.status !== 'idle' || sync.status === 'auth'}
      <div class="sync-row"><SyncStatus /></div>
    {/if}

    {#if shown && c.phase !== 'last'}
      <section class="exercise" aria-label="Current exercise">
        {#key shown.exerciseIndex}
          <h1 class="ex-name" in:fly={{ y: 6, duration: duration('--dur-state', 150), easing: quintOut }}>{shown.exercise.name}</h1>
        {/key}
        <p class="mono ex-pos">{posText}</p>
        {#if cap && shown.circuit?.start === cap.circuit.start}
          <!-- A capped AMRAP races its clock: the time left, from its first set. -->
          {#if capLeft === null}
            <p class="cap-clock"><span class="label">Time cap</span> <span class="num cap-num">{fmtClock(cap.circuit.cap)}</span> <span class="mono muted">from the first set</span></p>
          {:else}
            <p class="cap-clock" class:up={capUp}>
              <span class="label" class:signal-label={capUp}>{capUp ? 'Time' : 'Time left'}</span>
              <span class="num cap-num" class:signal={capUp} role="timer" aria-label={capUp ? 'Time is up' : `${Math.ceil(capLeft)} seconds left`}>{fmtClock(Math.ceil(Math.max(0, capLeft)))}</span>
              {#if capUp}<span class="mono">finish this set</span>{/if}
            </p>
          {/if}
        {/if}
        {#if shown.exercise.notes}
          <!-- The coach's cue, there when wanted, never over the numbers mid-set.
               Held (invisible, still taking its space) in a set, so the plate
               doesn't jump when Start set is tapped. -->
          <div class="cue" class:held={c.phase === 'active'} inert={c.phase === 'active'} aria-hidden={c.phase === 'active'}>
            <button class="btn btn-quiet cue-toggle" aria-expanded={formOpen} aria-controls="form-cue" onclick={() => (formOpen = !formOpen)}>Form cue</button>
            {#if formOpen}<p id="form-cue" class="cue-text">{shown.exercise.notes}</p>{/if}
          </div>
        {/if}
        <ol class="ladder" class:round={!!shown.circuit} aria-label={shown.circuit ? 'This round' : 'Sets'} style:--n={ladderSlots.length}>
          {#each ladderSlots as s (s.index)}
            {@const st = ladderState(s)}
            <li class="rung {st}" aria-current={st === 'current' ? 'step' : undefined}>
              <span class="rung-n mono">{s.circuit ? place(s.circuit, s.exerciseIndex) : s.setIndex + 1}</span>
              {#if s.circuit}
                <!-- A round's rungs are narrow: the weight to grab, the target is the hero. -->
                <span class="rung-v mono">{st === 'skipped' ? 'Skip' : rungWeight(s, st)}</span>
              {:else}
                <span class="rung-v mono">{st === 'done' ? doneText(s) : st === 'skipped' ? 'Skipped' : compact(w.target(s).reps, w.target(s).weight_kg)}</span>
              {/if}
            </li>
          {/each}
        </ol>
      </section>
    {/if}

    {#key `${c.phase}:${c.index}`}
      <section class="hero" in:fly={{ y: 8, duration: duration('--dur-state', 150), easing: quintOut }}>
        {#if c.phase === 'ready' && slot && target}
          <Plate n={slot.setIndex + 1} of={total} {unit} />
          <!-- Same frame as the set in progress, its clock row held empty, so
               the plate and target stay put when Start set is tapped. -->
          <div class="in-set">
            <p class="in-set-clock reserve" aria-hidden="true"><span class="label">In set</span> <span class="num set-clock">0:00</span></p>
            <div class="target-big" role="group" aria-label={`Target ${setText(target.reps, target.weight_kg)}`}>
              <div class="tb"><span class="num live">{target.reps}</span><span class="label">Reps</span></div>
              <span class="times num" aria-hidden="true">×</span>
              <div class="tb"><span class="num live">{weight(target.weight_kg)}</span><span class="label">{target.weight_kg === 0 ? 'Bodyweight' : 'Kg'}</span></div>
            </div>
          </div>
          {@render nextWeight()}
          {#if slot.circuit?.amrap && betweenRounds && w.endable}
            <!-- With no rest between rounds there's no rest screen to end an AMRAP from. -->
            <button class="btn end-circuit amrap" onclick={endCircuit} disabled={busy}>{@render endText(w.endable)}</button>
          {/if}
        {:else if c.phase === 'active' && slot && target}
          <Plate n={slot.setIndex + 1} of={total} {unit} active />
          <div class="in-set">
            <p class="in-set-clock"><span class="label signal-label"><span class="live-dot" aria-hidden="true"></span>In set</span>
              <span class="num set-clock" aria-label={`${Math.floor(phaseElapsed)} seconds`}>{fmtClock(phaseElapsed)}</span></p>
            <div class="target-big" role="group" aria-label={`Target ${setText(target.reps, target.weight_kg)}`}>
              <div class="tb"><span class="num live">{target.reps}</span><span class="label">Reps</span></div>
              <span class="times num" aria-hidden="true">×</span>
              <div class="tb"><span class="num live">{weight(target.weight_kg)}</span><span class="label">{target.weight_kg === 0 ? 'Bodyweight' : 'Kg'}</span></div>
            </div>
          </div>
        {:else if c.phase === 'rest'}
          <div class="rest" class:over={restOver}>
            <p class="label rest-label"><span class:signal-label={restOver}>{restOver ? 'Rest over' : 'Rest'}</span> <span class="mono muted">of {fmtClock(c.rest_s)}</span></p>
            <!-- Clock and its adjusters share a row: rest carries the logged
                 and next sets too, and they need the height. The adjusters
                 stack in a column of their own, so they stay put when the
                 clock widens to "+0:07" as rest runs over. -->
            <div class="rest-row">
              <p class="num live" class:signal={restOver} aria-label={restOver ? `${Math.floor(-restLeft)} seconds over` : `${Math.ceil(restLeft)} seconds left`}>
                {restOver ? `+${fmtClock(-restLeft)}` : fmtClock(Math.ceil(restLeft))}
              </p>
              <span class="rest-adjust">
                <button class="btn" onclick={() => w!.addRest(15)} aria-label="15 seconds more rest">+15 s</button>
                <button class="btn" onclick={() => w!.addRest(-15)} disabled={c.rest_s <= 15} aria-label="15 seconds less rest">−15 s</button>
              </span>
            </div>
            <div class="drain" class:gone={restOver} role="progressbar" aria-label="Rest remaining" aria-valuemin={0} aria-valuemax={c.rest_s} aria-valuenow={Math.max(0, Math.ceil(restLeft))}>
              <div class="drain-fill" style:transform={`scaleX(${restFraction})`}></div>
            </div>
          </div>
        {:else if c.phase === 'last'}
          <div class="all-in">
            <h1 class="done-title">All sets in.</h1>
            {#each amrapRounds as a (a.letter)}
              <p class="amrap-score"><span class="num">{a.rounds}</span> {a.rounds === 1 ? 'round' : 'rounds'} of Circuit {a.letter} in <span class="num">{fmtClock(a.seconds)}</span></p>
            {/each}
            <p class="muted">Check the last set, then finish. Heart rate attaches when your watch syncs.</p>
          </div>
        {/if}
      </section>
    {/key}

    {#if correctable && w.lastSet}
      {@const ls = w.lastSet}
      {@const open = fixing === ls.id}
      <section class="logged" aria-labelledby="logged-h">
        <!-- One line: what was logged. The steppers open only to fix it. -->
        <div class="toggle-row">
          <h2 id="logged-h" class="logged-h">
            <span class="label">Logged</span>
            <span class="num logged-num">{setText(ls.reps, ls.weight_kg)}</span>
            <span class="mono muted logged-where">{ls.exercise_name} · {setWord(ls.exercise_index, ls.set_index)}</span>
          </h2>
          <button class="btn btn-quiet toggle" aria-expanded={open} aria-controls="logged-fix" onclick={() => (fixing = open ? null : ls.id)}>
            {open ? 'Done' : 'Fix'}
          </button>
        </div>
        {#if open}
          <div id="logged-fix" class="steppers" use:reveal>
            <Stepper label="Logged reps" unit="Reps" value={String(ls.reps)} canDecrease={ls.reps > 0} onstep={(d) => w!.adjustLast('reps', d)} />
            <Stepper
              label="Logged weight"
              unit={ls.weight_kg === 0 ? 'Weight' : 'kg'}
              value={ls.weight_kg === 0 ? 'BW' : weight(ls.weight_kg)}
              canDecrease={ls.weight_kg > 0}
              onstep={(d) => w!.adjustLast('weight_kg', d * weightStep(ls.weight_kg, d))}
            />
          </div>
        {/if}
        <!-- Open, space is reserved so the note appearing never shifts the screen mid-glance. -->
        <p class="muted adj" class:reserve={open} aria-live="polite">
          {#if ls.reps !== ls.target_reps || ls.weight_kg !== ls.target_weight_kg}Target was {setText(ls.target_reps, ls.target_weight_kg)}{ls.weight_kg !== ls.target_weight_kg && w.carries(ls) ? '. New weight carries to the next sets.' : '.'}{/if}
        </p>
      </section>
    {/if}

    {#if w.unended && ended}
      <!-- Ending is one tap: it can be taken back until the next set starts. -->
      <section class="undo-end" aria-label="Circuit ended">
        <p>{ended} <span class="muted">You can undo it until the next set starts.</span></p>
        <button class="btn btn-quiet undo-btn" onclick={undoEnd} disabled={busy}>Undo</button>
      </section>
    {/if}

    {#if w.roundsDone}
      {@const another = w.roundsDone}
      <section class="again" aria-label="Another round">
        <p class="muted">That was the last of {roundsText(another.rounds)} of {circuitName(another)}.</p>
        <button class="btn again-btn" onclick={addRound} disabled={busy}>Add round {another.rounds + 1}</button>
      </section>
    {/if}

    {#if c.phase === 'rest' && slot && target}
      <section class="next" aria-label="Next set">
        {#if slot.circuit?.amrap && betweenRounds}
          <!-- The AMRAP's score so far, where the call to go again is made. -->
          <p class="amrap-done"><span class="label">Rounds done</span> <span class="num">{slot.setIndex}</span></p>
        {/if}
        <p class="label">Next</p>
        {#if newExercise}
          <p class="next-main">{slot.exercise.name}</p>
          <p class="mono muted">{unit} {slot.setIndex + 1}{ofTotal} · {setText(target.reps, target.weight_kg)}</p>
          {#if cap && cap.deadline === null && slot.circuit?.start === cap.circuit.start}
            <!-- Said before it starts: the clock runs from this set. -->
            <p class="mono cap-next">Time cap {fmtClock(cap.circuit.cap)} · the clock starts with this set</p>
          {/if}
        {:else}
          <p class="next-main">{unit} {slot.setIndex + 1}{ofTotal} · <span class="num next-num">{setText(target.reps, target.weight_kg)}</span></p>
        {/if}
        {@render nextWeight()}
        {#if betweenRounds && w.endable}
          <!-- Ending is how an AMRAP stops, so there it's a full button; elsewhere it's the exception. -->
          <button class="btn end-circuit" class:btn-quiet={!w.endable.circuit.amrap} class:amrap={w.endable.circuit.amrap} onclick={endCircuit} disabled={busy}>{@render endText(w.endable)}</button>
        {/if}
      </section>
    {/if}
    {#if failed}<p class="act-error" role="alert">{failed}</p>{/if}
  </main>

  {#snippet key()}<kbd class="key" aria-hidden="true">Space</kbd>{/snippet}

  <ActionBar session label="Session controls">
    {#if c.phase === 'ready'}
      <button class="btn btn-primary btn-go" onclick={start} disabled={busy} aria-keyshortcuts="Space">Start set{@render key()}</button>
    {:else if c.phase === 'active'}
      <button class="btn btn-primary btn-stop" onclick={finishSet} disabled={busy} aria-keyshortcuts="Space">Finish set{@render key()}</button>
    {:else if c.phase === 'rest' && slot}
      <button class="btn btn-primary btn-go" onclick={start} disabled={busy} aria-keyshortcuts="Space">
        {newExercise ? `Start ${slot.exercise.name}` : `Start set ${slot.setIndex + 1}`}{@render key()}
      </button>
    {:else if c.phase === 'last'}
      <button class="btn btn-primary" onclick={finishSession} disabled={busy}>Finish session</button>
    {/if}
  </ActionBar>

  <dialog bind:this={dialog} class="sheet" aria-labelledby="end-h" onclick={(e) => e.target === dialog && dialog?.close()} onclose={() => ((discardArmed = false), (planOpen = false), (disarmed = false))}>
    <div class="sheet-inner">
      {#if planOpen}
        <!-- Drilled in: only the plan changes, and the way back. -->
        <h2 id="end-h" tabindex="-1" bind:this={planHead}>Change the plan</h2>
        <div id="plan-changes" class="plan-changes" role="group" aria-labelledby="end-h">
          {#each planChanges as p (p)}{@render planChange(p)}{/each}
        </div>
        <button class="btn btn-quiet sheet-btn keep" onclick={closePlan}>
          <ChevronLeft size={18} aria-hidden="true" /> Back
        </button>
      {:else}
        <h2 id="end-h">{complete ? 'Finish?' : 'End early?'}</h2>
        {#if c.phase === 'active'}
          <p class="muted">The set in progress won't be logged.</p>
        {/if}
        <!-- One clear way out, read in two seconds mid-session: Finish leads
             (or, with nothing logged, leaving), plan changes sit one step in,
             and the quiet way back is last. -->
        {#if w.sets.length === 0}
          <button class="btn btn-primary sheet-btn" onclick={discard}>Leave without saving</button>
        {:else}
          <button class="btn btn-primary sheet-btn" onclick={() => { dialog?.close(); finishSession(); }}>
            {complete ? 'Finish session' : 'Finish session now'}
          </button>
        {/if}
        {#if planChanges.length === 1}
          {@render planChange(planChanges[0]!)}
        {:else if planChanges.length > 1}
          <button class="btn sheet-btn" onclick={openPlan} bind:this={planToggle}>
            Change the plan <ChevronRight size={18} aria-hidden="true" />
          </button>
        {/if}
        {#if discardable && w.sets.length > 0}
          <!-- Two taps: the first arms it for a few seconds, so a sweaty thumb can't throw a session away. -->
          <button class="btn btn-danger sheet-btn discard" class:armed={discardArmed} onclick={tapDiscard} aria-describedby="discard-note">
            {#if discardArmed}<TriangleAlert size={18} aria-hidden="true" /> Tap again to discard{:else}Discard session ({w.sets.length} {w.sets.length === 1 ? 'set' : 'sets'}){/if}
          </button>
          <p id="discard-note" class="muted discard-note">Discarding removes it from history and training load.</p>
        {/if}
        <!-- svelte-ignore a11y_autofocus -->
        <button class="btn btn-quiet sheet-btn keep" autofocus onclick={() => dialog?.close()}>{complete ? 'Not yet' : 'Keep going'}</button>
      {/if}
      <p class="visually-hidden" aria-live="polite">{discardArmed ? 'Tap Discard again to discard the session.' : disarmed ? 'Discard cancelled.' : ''}</p>
    </div>
  </dialog>
{/if}

<style>
  .session {
    max-width: var(--page-narrow);
    margin: 0 auto;
    padding: calc(var(--safe-top) + var(--space-2)) var(--gutter) 0;
    display: flex;
    flex-direction: column;
    min-height: calc(100dvh - var(--action-clear) - env(safe-area-inset-bottom));
  }
  /* An iPad propped on the rack is read from two metres: scale the whole
     screen up rather than leave a phone column in the middle. */
  @media (min-width: 700px) and (min-height: 700px) {
    .session {
      max-width: 46rem;
      --size-live: 8rem;
      --size-target: 4rem;
      --size-heading: 2rem;
      --size-body: 1.1875rem;
      --size-small: 1.1875rem;
      --size-label: 1.0625rem;
      font-size: var(--size-body);
      min-height: calc(100dvh - var(--action-clear) - var(--action-height) * 0.25 - env(safe-area-inset-bottom));
    }
  }
  .gone {
    font-size: var(--size-heading);
    margin: var(--space-7) 0 var(--space-3);
  }
  .session > .btn {
    margin-top: var(--space-5);
    align-self: flex-start;
  }
  .top {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: var(--space-3);
  }
  .sync-row {
    display: flex;
    justify-content: flex-end;
    margin-top: calc(var(--space-2) * -1);
  }
  .end {
    margin-left: calc(var(--space-2) * -1);
    min-height: var(--control-h);
  }
  .elapsed {
    font-size: var(--size-small);
    color: var(--text-muted);
  }

  /* Exercise and set ladder */
  .exercise {
    margin-top: var(--space-4);
  }
  /* Big enough to catch the change at a glance: in a circuit the name is
     often all that differs from one set to the next. */
  .ex-name {
    font-size: var(--size-stat);
    line-height: 1.1;
  }
  .cue {
    margin-top: var(--space-1);
  }
  .cue.held {
    visibility: hidden;
  }
  .cue-toggle {
    min-height: var(--control-h);
    margin-left: calc(var(--space-2) * -1);
    font-size: var(--size-small);
    text-decoration: underline;
    text-underline-offset: 0.2em;
  }
  .cue-text {
    max-width: 60ch;
    font-size: var(--size-small);
    color: var(--text-muted);
  }
  /* A round of a circuit can hold many exercises: tighter rungs. */
  .ladder.round .rung {
    padding: var(--space-1);
  }
  .ex-pos {
    margin-top: var(--space-1);
    font-size: var(--size-small);
    color: var(--text-muted);
  }
  /* A splits board: one equal column per set */
  .ladder {
    display: grid;
    grid-template-columns: repeat(var(--n), minmax(0, 1fr));
    gap: var(--space-1);
    list-style: none;
    margin: var(--space-4) 0 0;
    padding: 0;
  }
  .rung {
    display: grid;
    align-content: start;
    gap: 0.125rem;
    min-width: 0;
    padding: var(--space-1) var(--space-2) var(--space-2);
    white-space: nowrap;
    overflow: hidden;
    border: var(--rule-w) solid var(--line);
    border-radius: var(--radius-s);
    font-size: var(--size-small);
    color: var(--text-muted);
  }
  .rung-n {
    font-size: var(--size-label);
  }
  .rung-v {
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .rung.done {
    color: var(--text);
    border-color: var(--line-strong);
    background: var(--surface);
  }
  .rung.current {
    color: var(--text);
    border-color: var(--text);
  }
  .rung.skipped {
    text-decoration: line-through;
  }

  /* Hero */
  .hero {
    flex: 1;
    display: flex;
    flex-direction: column;
    /* Anchored at the top, not centred: the plate is a glance target and
       must not move when the clock row or the Logged strip comes and goes.
       The top padding grows with the screen so a tall phone isn't top-heavy. */
    justify-content: flex-start;
    gap: var(--space-5);
    padding: clamp(var(--space-5), 6dvh, var(--space-8)) 0 var(--space-6);
  }
  /* Rest carries more (logged set, next set, its weight): keep the clock
     tight so the next weight clears the action bar without scrolling. */
  .resting .hero {
    flex: 0 0 auto;
    gap: var(--space-3);
    padding: var(--space-4) 0 var(--space-3);
  }
  .live {
    font-size: var(--size-live);
    font-weight: 700;
  }
  .signal {
    color: var(--signal-ink);
  }
  .target-big {
    display: flex;
    align-items: flex-start;
    gap: var(--space-4);
  }
  .tb {
    display: grid;
    gap: var(--space-2);
  }
  .times {
    font-size: var(--size-target);
    color: var(--text-muted);
    padding-top: 0.6rem;
  }
  .in-set {
    display: grid;
    gap: var(--space-3);
  }
  .signal-label {
    color: var(--text);
    display: inline-flex;
    align-items: center;
    gap: var(--space-2);
  }
  .live-dot {
    width: 0.5rem;
    height: 0.5rem;
    border-radius: 50%;
    background: var(--stop); /* recording, like the red Finish set below */
  }
  .target-mid {
    font-size: var(--size-target);
    color: var(--text-muted);
  }

  /* Rest: the bar drains edge to edge */
  .rest {
    display: grid;
    gap: var(--space-3);
  }
  .drain {
    height: 1rem;
    margin: var(--space-2) calc(var(--gutter) * -1) 0;
    background: var(--line);
    overflow: hidden;
  }
  .drain-fill {
    height: 100%;
    background: var(--signal-mark-data);
    transform-origin: left center;
    transition: transform 250ms linear;
    will-change: transform;
  }
  .rest-label .mono {
    margin-left: var(--space-2);
    letter-spacing: 0;
    text-transform: none;
  }
  .rest-row {
    display: grid;
    grid-template-columns: minmax(0, 1fr) auto;
    align-items: center;
    gap: var(--space-3);
  }
  .rest-row .live {
    white-space: nowrap;
  }
  .rest-adjust {
    display: grid;
    gap: var(--space-2);
  }
  /* Rest over: the clock turns signal and counts up; the solid Start set
     below stays the loudest thing on screen. */
  .rest.over .num {
    color: var(--signal-ink);
  }
  .rest.over .signal-label {
    color: var(--signal-ink);
  }
  .drain.gone {
    visibility: hidden; /* keeps its height: nothing jumps when rest ends */
  }
  .rest-adjust .btn {
    min-height: var(--tap-min);
    min-width: var(--tap-min);
    font-size: var(--size-small);
  }
  /* Not .done: that's also a finished rung, and its gap would grow the ladder. */
  .all-in {
    display: grid;
    gap: var(--space-3);
  }
  .done-title {
    font-family: var(--font-num);
    font-size: var(--size-target);
    font-weight: 700;
    text-transform: uppercase;
    letter-spacing: 0.01em;
  }

  /* Logged set, editable during rest */
  .logged {
    padding-top: var(--space-4);
    border-top: var(--rule-w) solid var(--line);
  }
  .toggle-row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: var(--space-3);
  }
  .toggle {
    min-height: var(--tap-min);
    min-width: 5rem;
    margin-right: calc(var(--space-3) * -1);
    flex: none;
  }
  .logged-h {
    display: flex;
    flex-wrap: wrap;
    align-items: baseline;
    column-gap: var(--space-3);
    row-gap: var(--space-1);
    min-width: 0;
    font-size: var(--size-body);
    font-weight: 400;
  }
  .logged-num {
    font-size: var(--size-lead);
    font-weight: 600;
  }
  .logged-where {
    font-size: var(--size-small);
  }
  .steppers {
    display: grid;
    grid-template-columns: minmax(0, 1fr) minmax(0, 1fr);
    gap: var(--space-3);
    margin-top: var(--space-3);
  }
  .in-set-clock.reserve {
    visibility: hidden;
  }
  .in-set-clock {
    display: flex;
    align-items: baseline;
    gap: var(--space-3);
  }
  .set-clock {
    font-size: var(--size-target);
    color: var(--text);
  }
  .sheet h2:focus {
    outline: none; /* focus lands here so Enter can't pick a choice; it isn't a control */
  }
  .act-error {
    margin-top: var(--space-4);
    color: var(--danger-ink);
    font-size: var(--size-small);
  }
  .discard-note {
    font-size: var(--size-label);
    text-align: center;
  }
  .adj {
    margin-top: var(--space-1);
    font-size: var(--size-label);
  }
  .adj:empty {
    display: none;
  }
  .adj.reserve {
    display: block;
    min-height: 2.4em;
  }
  .next-weight {
    display: grid;
    gap: var(--space-2);
  }
  .next .next-weight {
    margin-top: var(--space-1);
  }
  .next-weight .toggle-row {
    justify-content: flex-start;
  }
  /* Pulled left by its own padding, so the words line up with the page. */
  .next-weight .toggle {
    margin: 0 0 0 calc(var(--space-2) * -1);
  }
  .half {
    width: min(100%, 20rem);
  }
  .next-planned {
    font-size: var(--size-label);
  }
  .next {
    margin-top: var(--space-4);
    padding-bottom: var(--space-2);
  }
  .again {
    margin-top: var(--space-5);
    display: grid;
    gap: var(--space-2);
    font-size: var(--size-small);
  }
  .again-btn {
    min-height: var(--tap-min);
    justify-self: start;
    min-width: 12rem;
  }
  .end-circuit {
    margin-top: var(--space-3);
    min-height: var(--tap-min);
    margin-left: calc(var(--space-3) * -1);
  }
  .end-circuit.amrap {
    margin-left: 0;
    width: 100%;
    min-height: var(--tap-min);
  }
  .amrap-done {
    display: flex;
    align-items: baseline;
    gap: var(--space-2);
    margin-bottom: var(--space-3);
  }
  .amrap-done .num {
    font-size: var(--size-stat);
  }
  .undo-end {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: var(--space-3);
    margin-top: var(--space-4);
    padding-top: var(--space-2);
    border-top: var(--rule-w) solid var(--line);
  }
  .undo-btn {
    min-height: var(--tap-min);
    min-width: 6rem;
  }
  .cap-clock {
    display: flex;
    align-items: baseline;
    gap: var(--space-2);
    margin-top: var(--space-2);
  }
  .cap-next {
    margin-top: var(--space-1);
  }
  .cap-num {
    font-size: var(--size-stat);
  }
  .amrap-score {
    margin-top: var(--space-2);
    font-size: var(--size-lead);
  }
  .amrap-score .num {
    font-size: var(--size-stat);
  }
  .next-main {
    margin-top: var(--space-1);
    font-weight: 600;
    font-size: var(--size-lead);
  }
  .next-num {
    font-size: var(--size-heading);
    font-weight: 600;
  }

  /* End sheet */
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
  /* The plan changes, drilled into from "Change the plan". */
  .plan-changes {
    display: grid;
    gap: var(--space-2);
  }
  /* Apart from the ways on: the one that throws the session away. */
  .discard {
    margin-top: var(--space-3);
  }
  /* Armed: a heavier outline and a warning sign, still never a red fill. */
  .discard.armed {
    border-width: calc(var(--edge-w) * 2);
  }
  /* The safe way out, a step apart from the rest. */
  .keep {
    margin-top: var(--space-2);
  }
  .sheet-btn {
    min-height: var(--tap-min);
    width: 100%;
  }
  /* The shortcut shows only where there's likely a keyboard. */
  .key {
    display: none;
  }
  @media (hover: hover) and (pointer: fine) {
    .key {
      display: inline-block;
      margin-left: var(--space-3);
      padding: 0 var(--space-2);
      border: 1px solid currentColor;
      border-radius: var(--radius-s);
      font-family: var(--font-mono);
      font-size: var(--size-label);
      font-weight: 600;
      line-height: 1.6;
      vertical-align: middle;
    }
  }
</style>
