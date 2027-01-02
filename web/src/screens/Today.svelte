<script lang="ts">
  import { tick } from 'svelte';
  import BedtimeCard from '../components/BedtimeCard.svelte';
  import EveningCard from '../components/EveningCard.svelte';
  import ChevronRight from '@lucide/svelte/icons/chevron-right';
  import ActionBar from '../components/ActionBar.svelte';
  import ActivityRow from '../components/ActivityRow.svelte';
  import EaseOffer from '../components/EaseOffer.svelte';
  import GearReminder from '../components/GearReminder.svelte';
  import InterferenceCard from '../components/InterferenceCard.svelte';
  import AskLink from '../components/AskLink.svelte';
  import CheckIn from '../components/CheckIn.svelte';
  import RideSheet from '../components/RideSheet.svelte';
  import RunDown from '../components/RunDown.svelte';
  import SyncStatus from '../components/SyncStatus.svelte';
  import { AuthError, fetchToday, localDate } from '../lib/api';
  import { checkInPath, fetchRidePlans } from '../lib/data';
  import { askText } from '../lib/checkin';
  import { activeSession, cacheToday, cachedToday, sessionSets } from '../lib/db';
  import { day, duration, km, recoveryBand, thousands, time, weight } from '../lib/format';
  import { addDays, dateMs, minutesText, rideMeta, routeLine } from '../lib/rides';
  import { formCaption, formRange, goalWhen, phaseTag, signed } from '../lib/goal';
  import { link, router } from '../lib/router.svelte';
  import { fetchTemplates, shapeText } from '../lib/templates';
  import { beginSession, emptySession, endedEarly, sizeText } from '../lib/workout.svelte';
  import type { DaySteps, LocalSession, RidePlan, Today } from '../lib/types';

  type Load = 'loading' | 'fresh' | 'stale' | 'none' | 'auth';

  const date = localDate();
  let today = $state<Today | null>(null);
  let load = $state<Load>('loading');
  let staleAt = $state<number | null>(null);
  let active = $state<LocalSession | null>(null);
  let activeDone = $state(0);
  let starting = $state(false);
  let slow = $state(false);
  // Rides planned after today, and the sheet that plans them.
  let upcoming = $state<RidePlan[]>([]);
  let planned = $state<RidePlan[]>([]);
  let rideSheet = $state<ReturnType<typeof RideSheet>>();
  let note = $state('');

  // While Outpost's LLM writes today's call, look again a few times; the
  // rule-based call stands meanwhile, and for good if the model never answers.
  const RECHECK_MS = 20_000;
  const RECHECKS = 9;
  let rechecks = 0;
  let recheck: ReturnType<typeof setTimeout> | undefined;

  $effect(() => {
    const t = setTimeout(() => (slow = true), 400);
    void refresh();
    return () => {
      clearTimeout(t);
      clearTimeout(recheck);
    };
  });

  async function refresh() {
    const a = await activeSession();
    active = a ?? null;
    activeDone = a ? (await sessionSets(a.id)).length : 0;
    void fetchRidePlans(date).then((r) => {
      planned = r.data ?? [];
      upcoming = planned.filter((p) => p.date > date);
    });
    try {
      today = await fetchToday(date);
      load = 'fresh';
      clearTimeout(recheck);
      if (today.readiness.pending && rechecks < RECHECKS) {
        rechecks++;
        recheck = setTimeout(() => void refresh(), RECHECK_MS);
      }
      await cacheToday($state.snapshot(today) as Today);
      void fetchTemplates(); // keep the workout list on the phone for offline starts
    } catch (err) {
      const cached = await cachedToday(date);
      if (cached) {
        today = cached.value;
        staleAt = cached.at;
      }
      load = err instanceof AuthError ? 'auth' : cached ? 'stale' : 'none';
    }
  }

  let band = $derived(today?.recovery ? recoveryBand(today.recovery.score) : null);
  let plan = $derived(today?.plan ?? null);
  let ride = $derived(today?.ride ?? null);
  // A route still to ride: its distance and climbing are what to pace by. Once ridden, the check gives them.
  let figures = $derived(ride && !ride.done ? ride.route_info : undefined);
  let ld = $derived(today?.load ?? null);
  // Today's planned session, already finished: done, or ended early with
  // something lifted. One where nothing counted is left to discard.
  let doneToday = $derived(
    plan && today
      ? (today.recent.find((r) => r.template_id === plan.id && r.finished_at && !emptySession(r.progress) && localDate(new Date(r.started_at)) === date) ?? null)
      : null,
  );
  let doneEarly = $derived(!!doneToday && endedEarly(doneToday.progress));
  let hasLoad = $derived(!!ld && ld.ctl > 1);
  // Late in the evening a session is unlikely: Start leaves the bottom bar
  // for a quiet link by the plan, so the night's log is the one task.
  // Watched by the minute: a Today left open at 20:50 still steps back.
  let hour = $state(new Date().getHours());
  $effect(() => {
    const t = setInterval(() => (hour = new Date().getHours()), 60_000);
    return () => clearInterval(t);
  });
  let lateEvening = $derived(hour >= 21);
  let startInline = $derived(lateEvening && !active && !doneToday);
  // When Whoop last counted: the time on the day, the weekday too when it
  // was an earlier day, so an old count doesn't pass for today's.
  const weekdayFmt = new Intl.DateTimeFormat('en-GB', { weekday: 'short' });
  const asOfText = (ms: number) => (localDate(new Date(ms)) === date ? time(ms) : `${weekdayFmt.format(ms)} ${time(ms)}`);
  // A check-in waits as one row after Latest when it's for a workout that
  // ended over a day ago, or one too slight to say much (a walk), so it
  // never takes the morning's first screen. A lifting session always asks.
  const CHECKIN_FRESH_MS = 24 * 3600_000;
  const CHECKIN_MIN_TSS = 15;
  let checkInLater = $derived.by(() => {
    const a = today?.checkin?.activity;
    if (!a) return false;
    const ended = a.start_at + a.elapsed_s * 1000;
    const lifting = a.sport === 'strength' && !!a.session_id;
    return Date.now() - ended > CHECKIN_FRESH_MS || (!lifting && a.tss < CHECKIN_MIN_TSS);
  });
  // Nothing for the side column: on wide screens the page stays one column
  // rather than leaving half of it blank.
  let sideEmpty = $derived(
    !!today && !hasLoad && !today.steps && today.latest.length === 0 && !(today.checkin && load !== 'stale' && checkInLater),
  );
  let rateOpen = $state(false);
  let rateBox = $state<HTMLElement>();
  // The row goes as the check-in opens in its place: focus its first answer.
  async function openRate() {
    rateOpen = true;
    await tick();
    rateBox?.querySelector<HTMLElement>('button')?.focus();
  }

  // Monday to Sunday, today marked; days still to come drawn empty.
  let week = $derived.by(() => {
    const names = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    const days = today?.week ?? [];
    const max = Math.max(30, ...days.map((d) => d.tss));
    return names.map((n, i) => ({ n, d: days[i], max, isToday: i === days.length - 1 }));
  });
  let weekTSS = $derived((today?.week ?? []).reduce((a, d) => a + d.tss, 0));
  let weekHours = $derived((today?.week ?? []).reduce((a, d) => a + d.hours, 0));

  async function start() {
    if (!plan || starting) return;
    starting = true;
    const s = await beginSession(plan);
    router.go(`/session/${s.id}`);
  }

  function rideSaved(msg: string) {
    note = msg;
    void refresh();
  }

  const totalOf = (s: LocalSession) => s.plan.reduce((n, e) => n + e.sets.length, 0);

  /** "3 sets" and "10 × 12": reps × kg, the way the session writes a set. */
  function summarizeSets(sets: { reps: number; weight_kg: number }[], amrap = false): { count: string; load: string; bw: boolean } {
    const range = (xs: number[], f: (n: number) => string) => {
      const lo = Math.min(...xs), hi = Math.max(...xs);
      return lo === hi ? f(lo) : `${f(lo)}–${f(hi)}`;
    };
    const kgs = sets.map((s) => s.weight_kg);
    const bw = kgs.every((k) => k === 0);
    const reps = range(sets.map((s) => s.reps), String);
    return {
      // An AMRAP exercise's one set is the target for every round.
      count: amrap ? 'each round' : `${sets.length} ${sets.length === 1 ? 'set' : 'sets'}`,
      load: `${reps} × ${bw ? 'BW' : range(kgs, weight)}`,
      bw,
    };
  }

  /** h:mm, rounding to the minute first so 7:59:40 reads 8:00, not 7:60. */
  function sleepText(seconds: number): string {
    const mins = Math.round(seconds / 60);
    return `${Math.floor(mins / 60)}:${String(mins % 60).padStart(2, '0')}`;
  }

  function formWord(tsb: number): string {
    if (tsb > 5) return 'fresh';
    if (tsb >= -10) return 'neutral';
    if (tsb >= -30) return 'building';
    return 'overreaching';
  }

  const segs = (d: Today['week'] extends (infer T)[] | null ? T : never) =>
    [
      { k: 'ride', v: d.ride_tss },
      { k: 'strength', v: d.strength_tss },
      { k: 'other', v: d.other_tss },
    ].filter((s) => s.v > 0);
</script>

{#snippet checkIn(p: NonNullable<Today['checkin']>)}
  {#key p.activity.id}
    <CheckIn path={checkInPath('activity', p.activity.id)} questions={p.questions}
      session={p.activity.sport === 'strength' && !!p.activity.session_id}
      heading={askText(p.activity.sport, p.activity.start_at)}
      sub={`${p.activity.name} · ${time(p.activity.start_at)} · ${duration(p.activity.moving_s || p.activity.elapsed_s)}`}
      ondone={() => setTimeout(() => void refresh(), 1200)} />
  {/key}
{/snippet}

<!-- Steps are activity, not readiness: they sit with training load. The
     count says how current it is, since it only moves when Whoop syncs. -->
{#snippet stepsFig(s: DaySteps)}
  <dl class="steps">
    <div><dt class="label">Steps</dt><dd><span class="num">{thousands(s.steps)}</span>{#if s.partial}{' '}<span class="unit">{s.as_of ? `by ${asOfText(s.as_of)}` : 'so far'}</span>{/if}</dd></div>
  </dl>
{/snippet}

<main class="today">
  <header class="top">
    <span class="wordmark">Domestique</span>
    <AskLink />
    <SyncStatus />
  </header>

  {#if load === 'stale' && staleAt}
    <p class="notice">No connection. Showing today as of {time(staleAt)}.</p>
  {:else if load === 'auth'}
    <div class="notice">
      <p>Your Outpost sign-in has expired.</p>
      <button class="btn" onclick={() => location.reload()}>Sign in again</button>
    </div>
  {/if}

  {#if load === 'loading' && !today}
    {#if slow}<p class="muted loading">Loading today…</p>{/if}
  {:else if load === 'none'}
    <section class="empty">
      <h1>No connection</h1>
      <p class="muted">Domestique can't reach the Mac Mini and has nothing saved for today yet. Sessions you start still log on this phone and sync later.</p>
      <button class="btn" onclick={() => refresh()}>Try again</button>
    </section>
  {:else if today}
    <div class="cols" class:single={sideEmpty}>
      <!-- The morning's read, across the page on wide screens: the call,
           then the body's numbers under it. -->
      <div class="lead">
    <!-- The call for the day, painted in the recovery colour like a race
         graphic: the date and score, then the verdict beside the score. -->
    <section class="call band-{band ?? 'none'}" aria-labelledby="call-h">
      <p class="call-k">{day(new Date())}<span class="call-k-what">{' · Recovery'}</span></p>
      {#if today.recovery && band}
        <p class="num call-pct">{today.recovery.score}<span class="pct">%</span><span class="visually-hidden"> ({band === 'yellow' ? 'amber' : band})</span></p>
      {:else}
        <p class="call-none">Not scored yet</p>
      {/if}
      <h1 id="call-h" class="call-title">{today.readiness.title}</h1>
      <p class="call-detail">{today.readiness.detail}</p>
    </section>
    {#if today.run_down}<RunDown {date} ondismiss={refresh} />{/if}

    <section class="body" aria-label="Recovery and sleep">
      <dl class="vitals">
        {#if today.recovery}
          <div><dt class="label">HRV</dt><dd><span class="num">{Math.round(today.recovery.hrv_ms)}</span> <span class="unit">ms</span></dd></div>
          <div><dt class="label">Resting</dt><dd><span class="num">{today.recovery.resting_hr}</span> <span class="unit">bpm</span></dd></div>
        {/if}
        {#if today.sleep}
          <!-- The way into the Sleep screen: the number itself, with a chevron. -->
          <div class="sleep"><dt class="label">Sleep</dt><dd><a class="to-sleep" href="/sleep" use:link aria-label={`Sleep ${sleepText(today.sleep.asleep_s)}${today.sleep.performance != null ? `, ${today.sleep.performance}% of need` : ''}: open sleep`}><span class="num">{sleepText(today.sleep.asleep_s)}</span>{#if today.sleep.performance != null}<span class="unit sleep-pct">{today.sleep.performance}%</span>{/if}<ChevronRight size={18} aria-hidden="true" /></a></dd></div>
        {/if}
      </dl>
    </section>
      </div>
      <div class="col-main">
    <BedtimeCard />
    <EveningCard />
    {#if plan}
      <section class="plan" aria-labelledby="plan-h">
        <div class="plan-head">
          <h2 id="plan-h" class="plan-name">{plan.name}</h2>
          <span class="plan-acts">
            <a class="more" href="/workouts" use:link aria-label="Change today's workout">Change</a>
          </span>
        </div>
        <p class="mono plan-meta">{shapeText(plan.exercises)} · {sizeText(plan.exercises)}</p>
        {#if (today.ease || today.eased) && !doneToday}
          <EaseOffer {date} ease={today.ease} eased={today.eased} plan={plan.exercises} onchange={refresh} />
        {/if}
        <ol class="sheet">
          {#each plan.exercises as ex, i (i)}
            {@const s = summarizeSets(ex.sets, !!ex.circuit && !!ex.amrap)}
            <li>
              <span class="ex-name">{ex.name}</span>
              <span class="ex-count">{s.count}</span>
              <span class="ex-kg"><span class="num">{s.load}</span>{#if !s.bw}{' '}<span class="unit">kg</span>{/if}</span>
              {#if ex.change}
                <span class="ex-change" class:up={ex.change.startsWith('Up')}>{ex.change}</span>
              {:else if ex.notes}
                <span class="ex-notes muted">{ex.notes}</span>
              {/if}
            </li>
          {/each}
        </ol>
        {#if startInline}<button class="btn start-inline" onclick={start} disabled={starting}>Start {plan.name}</button>{/if}
      </section>
    {:else if !ride}
      <section class="plan empty-plan" aria-labelledby="plan-h">
        <h2 id="plan-h" class="plan-name">Nothing planned today</h2>
        <p class="muted small">Rest, or pick a workout or a ride for today.</p>
        <div class="picks">
          <a class="btn pick" href="/workouts" use:link>Choose a workout</a>
          <button class="btn pick" onclick={() => rideSheet?.open()}>Plan a ride</button>
        </div>
      </section>
    {/if}
    {#if ride}
      <section class="plan ride" aria-labelledby="ride-h">
        <div class="plan-head">
          <h2 id="ride-h" class="plan-name">{ride.name}</h2>
          <button class="more" onclick={() => rideSheet?.open(ride)} aria-label="Change today's ride">Change</button>
        </div>
        <p class="mono plan-meta"><span class="sport-tag">Ride</span>{' '}{[rideMeta(ride, true, !figures), routeLine(ride, !figures)].filter(Boolean).join(' · ')}</p>
        {#if figures}
          <dl class="vitals route-figures">
            <div><dt class="label">Distance</dt><dd><span class="num">{figures.distance_km.toFixed(1)}</span> <span class="unit">km</span></dd></div>
            <div><dt class="label">Climbing</dt><dd><span class="num">{thousands(figures.climb_m)}</span> <span class="unit">m</span></dd></div>
            <div><dt class="label">Time</dt><dd><span class="num">{ride.duration_min}</span> <span class="unit">min</span></dd></div>
          </dl>
        {/if}
        {#if ride.done}
          <a class="ride-done" href={`/activity/${ride.done.id}`} use:link>
            <span class="tick" aria-hidden="true">✓</span>
            <span>Done: {[ride.done.name || 'Ride', ride.done.distance_m > 0 && `${km(ride.done.distance_m)} km`, duration(ride.done.moving_s || ride.done.elapsed_s), ride.done.tss > 0 && `${Math.round(ride.done.tss)} TSS`].filter(Boolean).join(' · ')}</span>
            <ChevronRight size={16} aria-hidden="true" />
          </a>
          {#if ride.check}<p class="small ride-check">{ride.check.line}</p>{/if}
        {:else}
          <!-- A ride shorter than 80% of the plan leaves it open. -->
          {#if ride.check}<p class="small ride-check">So far: {ride.check.line}</p>{/if}
          {#if ride.ease}
            <div class="ride-ease">
              <p>{ride.ease.reason}</p>
              <p class="mono small">Easier: {rideMeta({ ...ride.ease, kind: ride.kind, tss: ride.ease.tss ?? 0 }, false)}</p>
            </div>
          {/if}
        {/if}
        {#if ride.notes}<p class="ride-notes">{ride.notes}</p>{/if}
      </section>
      {#if !plan}
        <p class="muted small no-lift">No lift planned. <a href="/workouts" use:link>Choose a workout</a></p>
      {/if}
    {/if}
    {#if today.interference && load !== 'stale'}<InterferenceCard it={today.interference} onmoved={refresh} />{/if}
    {#if note}<p class="small note" role="status">{note}</p>{/if}
    <!-- After the plan: the check-in can run to 16 choices, and today's plan
         comes first. -->
    {#if today.checkin && load !== 'stale' && !checkInLater}
      {@render checkIn(today.checkin)}
    {/if}

    {#if upcoming.length}
    <section class="rides" aria-labelledby="rides-h">
      <div class="sec-h"><h2 id="rides-h">Rides coming up</h2><button class="more" onclick={() => rideSheet?.open(undefined, ride ? addDays(date, 1) : date)}>Plan a ride</button></div>
        <ul class="ride-list">
          {#each upcoming as p (p.date)}
            <li>
              <button class="ride-row" onclick={() => rideSheet?.open(p)}>
                <span class="mono rd"><span class="visually-hidden">Change </span>{day(dateMs(p.date))}</span>
                <span class="rn" class:whole={p.route_info}>{p.name}</span>
                <span class="mono rm">{p.kind === 'indoor' ? 'In' : 'Out'} · {minutesText(p.duration_min)}</span>
                {#if p.route_info}<span class="mono rr">{routeLine(p)}</span>{/if}
              </button>
            </li>
          {/each}
        </ul>
    </section>
    {:else if plan || ride}
      <!-- Nothing coming up: one line, not an empty section. With nothing
           planned today, the picks above already offer a ride. -->
      <p class="muted small rides-none">No rides coming up. <button class="text-link" onclick={() => rideSheet?.open(undefined, ride ? addDays(date, 1) : date)}>Plan a ride</button></p>
    {/if}

      </div>
      <div class="col-side">

    {#if today.goal}
      {@const g = today.goal}
      <section class="form goal" aria-labelledby="goal-h">
        <div class="sec-h"><h2 id="goal-h">{g.name}</h2><a class="more" href="/settings" use:link aria-label={`Change the goal, ${g.name}`}>Change</a></div>
        <p class="mono small goal-when">{day(dateMs(g.date))} · {goalWhen(g.days_out)}{#if phaseTag(g)}<span class="goal-tag">{phaseTag(g)}</span>{/if}</p>
        {#if g.on_the_day}
          <dl class="figs">
            <div><dt class="label">{formCaption(g)}</dt><dd><span class="num">{signed(g.on_the_day.tsb)}</span><span class="unit">{formRange(g)} wanted</span></dd></div>
            <div><dt class="label">Fitness</dt><dd><span class="num">{Math.round(g.on_the_day.ctl)}</span>{#if g.phase !== 'past' && g.phase !== 'day'}<span class="unit">on the day</span>{/if}</dd></div>
          </dl>
        {/if}
        {#each g.lines as l (l)}<p class="small goal-line">{l}</p>{/each}
      </section>
    {/if}

    {#if hasLoad && ld}
      <section class="form" aria-labelledby="form-h">
        <div class="sec-h"><h2 id="form-h">Training load</h2><a class="more" href="/trends" use:link>Trends <ChevronRight size={16} aria-hidden="true" /></a></div>
        <dl class="figs">
          <div><dt class="label">Fitness</dt><dd><span class="num">{Math.round(ld.ctl)}</span>{#if today.ramp_ctl}<span class="unit">{today.ramp_ctl > 0 ? '+' : ''}{today.ramp_ctl} in 7 days</span>{/if}</dd></div>
          <div><dt class="label">Fatigue</dt><dd><span class="num">{Math.round(ld.atl)}</span></dd></div>
          <div><dt class="label">Form</dt><dd><span class="num">{ld.tsb > 0 ? '+' : ''}{Math.round(ld.tsb)}</span><span class="state st-{formWord(ld.tsb)}">{formWord(ld.tsb)}</span></dd></div>
        </dl>
        <div class="week" role="img" aria-label={`This week so far: ${Math.round(weekTSS)} TSS over ${weekHours.toFixed(1)} hours`}>
          {#each week as w, i (i)}
            <div class="wday" class:now={w.isToday} class:future={!w.d}>
              <div class="wbar">
                {#if w.d}
                  {#each segs(w.d) as s (s.k)}
                    <span class="seg seg-{s.k}" style:height={`${(s.v / w.max) * 100}%`}></span>
                  {/each}
                {/if}
              </div>
              <span class="mono wn">{w.n}</span>
            </div>
          {/each}
          <p class="mono wsum"><span class="label">Week</span><span class="num">{Math.round(weekTSS)}</span>TSS · {weekHours.toFixed(1)} h</p>
        </div>
        {#if weekTSS > 0}<p class="legend small">
          <span><span class="lk seg-ride" aria-hidden="true"></span>Rides</span>
          <span><span class="lk seg-strength" aria-hidden="true"></span>Strength</span>
          <span><span class="lk seg-other" aria-hidden="true"></span>Other</span>
        </p>{/if}
        {#if today.steps}{@render stepsFig(today.steps)}{/if}
      </section>
    {:else if today.steps}
      <section class="form" aria-label="Steps">{@render stepsFig(today.steps)}</section>
    {/if}

    {#if today.latest.length > 0}
      <section class="recent" aria-labelledby="recent-h">
        <div class="sec-h"><h2 id="recent-h">Latest</h2><a class="more" href="/activities" use:link>All activities <ChevronRight size={16} aria-hidden="true" /></a></div>
        {#each today.latest.slice(0, 3) as a (a.id)}
          <ActivityRow {a} />
        {/each}
      </section>
    {/if}
    {#if today.checkin && load !== 'stale' && checkInLater}
      {#if rateOpen}
        <div bind:this={rateBox}>{@render checkIn(today.checkin)}</div>
      {:else}
        {@const p = today.checkin}
        <button class="rate" onclick={openRate}>
          <span class="rate-q">{askText(p.activity.sport, p.activity.start_at)}</span>
          <span class="mono rate-sub">{p.activity.name} · {duration(p.activity.moving_s || p.activity.elapsed_s)}</span>
          <ChevronRight size={18} aria-hidden="true" />
        </button>
      {/if}
    {/if}
    <GearReminder />
      </div>
    </div>
  {/if}
</main>

<RideSheet bind:this={rideSheet} {planned} onsaved={rideSaved} />

{#if active}
  <ActionBar column single={sideEmpty}>
    <a class="btn btn-primary" href={`/session/${active.id}`} use:link>
      <!-- An AMRAP circuit always has a round lined up: its total is no total. -->
      Resume {active.name} · set {active.plan.some((e) => e.circuit && e.amrap) ? activeDone + 1 : `${Math.min(activeDone + 1, totalOf(active))} of ${totalOf(active)}`}
    </a>
  </ActionBar>
{:else if plan && doneToday}
  <ActionBar column single={sideEmpty}>
    <a class="btn btn-primary" href={`/session/${doneToday.id}/summary`} use:link>{plan.name} {doneEarly ? 'ended early' : 'done'} · View summary</a>
    <button class="btn btn-quiet again" onclick={start} disabled={starting}>Start {plan.name} again</button>
  </ActionBar>
{:else if plan && !startInline}
  <ActionBar column single={sideEmpty}>
    <button class="btn btn-primary" onclick={start} disabled={starting}>Start {plan.name}</button>
  </ActionBar>
{/if}

<style>
  .today {
    max-width: var(--page-narrow);
    margin: 0 auto;
    padding: calc(var(--safe-top) + var(--space-2)) var(--gutter) 0;
  }
  .top {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: var(--space-3);
  }
  .wordmark {
    font-family: var(--font-num);
    font-weight: 700;
    font-size: calc(var(--size-body) * 1.25);
    letter-spacing: 0.06em;
    text-transform: uppercase;
  }
  .notice {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: var(--space-3);
    margin-top: var(--space-4);
    padding: var(--space-3) var(--space-4);
    border: var(--edge-w) solid var(--line-strong);
    border-radius: var(--radius-m);
    font-size: var(--size-small);
  }
  .loading {
    margin-top: var(--space-6);
  }
  .small {
    font-size: var(--size-small);
  }
  /* The space before a unit is a real one, so it's read aloud too. */
  .unit {
    font-size: var(--size-label);
    color: var(--text-muted);
  }

  /* Phone: one column, the call then the plan. From a portrait iPad up: the
     call and the body's numbers across the top, then the plan beside the
     week and the latest activities, both columns starting level. */
  @media (min-width: 768px) {
    .today {
      max-width: var(--page-wide);
    }
    .cols {
      display: grid;
      grid-template-columns: minmax(0, 1.1fr) minmax(0, 1fr);
      column-gap: var(--space-7);
      align-items: start;
    }
    .lead {
      grid-column: 1 / -1;
    }
    .col-main > :global(:first-child),
    .col-side > :global(:first-child) {
      margin-top: var(--space-5);
    }
    /* Nothing beside the plan: one column, at a list's width. */
    .cols.single {
      grid-template-columns: minmax(0, 1fr);
    }
    /* The side column still holds the gear reminder, under the plan. */
    .cols.single .col-main,
    .cols.single .col-side {
      max-width: var(--page-list);
    }
    /* The whole width: the verdict and its reason sit beside the score. */
    .call {
      grid-template-areas: 'k pct' 'title pct' 'detail pct';
      padding-bottom: var(--space-4);
    }
  }

  /* The call: a solid slab in the recovery colour, dark ink on it, like a
     race graphic's caption. No score yet: a quiet raised slab. */
  /* Phone: the date and verdict fill the corner beside the score; the
     reason runs the full width under them. */
  .call {
    display: grid;
    grid-template-columns: minmax(0, 1fr) auto;
    grid-template-areas: 'k pct' 'title pct' 'detail detail';
    align-items: start;
    column-gap: var(--space-4);
    margin-top: var(--space-4);
    padding: var(--space-4) var(--space-4) var(--space-5);
    border-radius: var(--radius-m);
    background: var(--surface-raised);
    color: var(--text);
    transition: background-color var(--dur-state) var(--ease-out);
  }
  .band-green {
    background: var(--rec-green);
    color: var(--on-color);
  }
  .band-yellow {
    background: var(--rec-amber);
    color: var(--on-color);
  }
  .band-red {
    background: var(--rec-red);
    color: var(--on-color);
  }
  /* Under 360px the date alone (the score already says it's recovery), and
     a smaller score and verdict, so the slab leaves room for the plan. */
  @media (max-width: 359px) {
    .call-k-what {
      display: none;
    }
    .call .call-pct {
      font-size: calc(var(--size-live) * 0.75);
    }
    .call .call-title {
      font-size: var(--size-lead);
    }
  }
  .call-k {
    grid-area: k;
    font-size: var(--size-label);
    font-weight: 700;
    letter-spacing: var(--tracking-label);
    text-transform: uppercase;
  }
  .call-pct {
    grid-area: pct;
    font-size: var(--size-live);
    font-weight: 700;
    line-height: 0.82;
  }
  .call-pct .pct {
    font-size: var(--size-target);
    font-weight: 600;
    margin-left: 0.05em;
  }
  .call-none {
    grid-area: pct;
    font-size: var(--size-small);
    color: var(--text-muted);
  }
  .call-title {
    grid-area: title;
    margin-top: var(--space-2);
    font-size: var(--size-heading);
    text-wrap: balance;
  }
  /* A monospace theme face runs wider: keep the call on one line. */
  :global(:root[data-outpost-mono]) .call-title {
    font-size: var(--size-lead);
  }
  .call-detail {
    grid-area: detail;
    margin-top: var(--space-2);
    max-width: 60ch;
  }

  /* Body */
  .body {
    display: flex;
    flex-wrap: wrap;
    align-items: flex-end;
    justify-content: space-between;
    gap: var(--space-4);
    margin-top: var(--space-4);
  }
  .again {
    min-height: var(--control-h);
  }
  .vitals {
    display: flex;
    flex-wrap: wrap;
    gap: var(--space-3) var(--space-5);
    margin: 0 0 var(--space-2);
  }
  .vitals div {
    display: grid;
    gap: var(--space-1);
  }
  .vitals dd {
    margin: 0;
    white-space: nowrap;
  }
  .vitals .num {
    font-size: var(--size-heading);
  }
  .route-figures {
    margin: var(--space-3) 0;
  }
  /* Wide: the body's numbers spread over the plan's column, not bunched in
     a corner under a slab that spans the page. */
  @media (min-width: 768px) {
    .body {
      display: grid;
      grid-template-columns: minmax(0, 1.1fr) minmax(0, 1fr);
      column-gap: var(--space-7);
    }
    .cols.single .body {
      grid-template-columns: minmax(0, var(--page-list));
    }
    .vitals {
      display: grid;
      grid-template-columns: repeat(3, minmax(0, 1fr));
    }
  }
  /* The figure is the link: 44px tall, the chevron says it goes somewhere. */
  .to-sleep {
    display: inline-flex;
    align-items: center;
    min-height: 2.75rem;
    margin: calc(var(--space-2) * -1) 0;
    color: inherit;
    text-decoration: none;
  }
  .sleep-pct {
    margin-left: 0.25rem;
  }
  .to-sleep :global(svg) {
    margin-left: var(--space-1);
    color: var(--text-muted);
  }
  .to-sleep:hover .num {
    text-decoration: underline;
    text-underline-offset: 0.15em;
  }

  /* Load */
  .form {
    margin-top: var(--space-6);
  }
  .goal-when {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--space-2);
    margin: var(--space-2) 0 0;
    color: var(--text-muted);
  }
  .goal-tag {
    padding: 0 var(--space-2);
    border: var(--rule-w) solid var(--line-strong);
    border-radius: var(--radius-s);
    color: var(--text);
    font-weight: 600;
  }
  .goal .figs {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
  .goal-line {
    margin: var(--space-3) 0 0;
    text-wrap: pretty;
  }
  .sec-h {
    display: flex;
    justify-content: space-between;
    align-items: baseline;
    font-size: var(--size-body);
    padding-bottom: var(--space-2);
    border-bottom: var(--edge-w) solid var(--line-strong);
  }
  .more {
    display: inline-flex;
    align-items: center;
    gap: 0.125rem;
    font-size: var(--size-small);
    font-weight: 600;
    color: var(--text-muted);
    text-decoration: none;
    min-height: 2.75rem;
    margin: -0.5rem 0;
  }
  button.more {
    padding: 0;
    border: 0;
    background: none;
    font-family: inherit;
    cursor: pointer;
  }
  .figs {
    display: grid;
    grid-template-columns: repeat(3, minmax(0, 1fr));
    margin: var(--space-3) 0 0;
  }
  .figs div {
    display: grid;
    gap: var(--space-1);
    align-content: start;
  }
  .figs dd {
    margin: 0;
    display: grid;
    gap: var(--space-1);
  }
  /* Stat size, per the stat grid: load is context, so it stays under the
     verdict's score and no bigger than it needs to be. */
  .figs .num {
    font-size: var(--size-stat);
  }
  .steps {
    margin: var(--space-4) 0 0;
    padding-top: var(--space-3);
    border-top: var(--rule-w) solid var(--line);
  }
  .steps div {
    display: grid;
    gap: var(--space-1);
  }
  .steps dd {
    margin: 0;
    white-space: nowrap;
  }
  .steps .num {
    font-size: var(--size-heading);
  }
  /* With no training load to sit under, steps lead their own block. */
  .form > .steps:first-child {
    margin-top: 0;
    padding-top: 0;
    border-top: 0;
  }
  .week {
    display: grid;
    grid-template-columns: repeat(7, minmax(0, 1fr)) auto;
    align-items: end;
    gap: var(--space-2);
    margin-top: var(--space-4);
  }
  .wday {
    display: grid;
    justify-items: center;
    gap: var(--space-1);
  }
  .wbar {
    display: flex;
    flex-direction: column-reverse;
    gap: 2px;
    width: min(100%, 24px);
    height: 2.5rem;
    border-bottom: var(--edge-w) solid var(--line-strong);
  }
  .seg {
    display: block;
    width: 100%;
    min-height: 2px;
  }
  .seg:last-child {
    border-radius: 4px 4px 0 0;
  }
  .seg-ride {
    background: var(--sport-ride);
  }
  .seg-strength {
    background: var(--sport-strength);
  }
  .seg-other {
    background: var(--sport-other);
  }
  .wn {
    font-size: var(--size-label);
    color: var(--text-muted);
  }
  .wday.now .wn {
    color: var(--text);
    font-weight: 500;
    text-decoration: underline;
    text-underline-offset: 3px;
  }
  .wday.future .wbar {
    border-bottom-style: dashed;
  }
  .wsum {
    align-self: center;
    padding-left: var(--space-2);
    font-size: var(--size-label);
    color: var(--text-muted);
    text-align: right;
  }
  .wsum .label {
    display: block;
  }
  .wsum .num {
    display: block;
    font-size: var(--size-heading);
    color: var(--text);
  }
  .legend {
    display: flex;
    gap: var(--space-4);
    margin-top: var(--space-2);
    color: var(--text-muted);
  }
  .legend span {
    display: inline-flex;
    align-items: center;
    gap: var(--space-1);
  }
  .lk {
    width: 0.5rem;
    height: 0.5rem;
    border-radius: 2px;
  }

  /* Plan */
  .plan {
    margin-top: var(--space-5);
  }
  .plan-name {
    font-size: var(--size-heading);
  }
  .plan-meta {
    margin-top: var(--space-1);
    font-size: var(--size-small);
    color: var(--text-muted);
  }
  .sheet {
    list-style: none;
    margin: var(--space-3) 0 0;
    padding: 0;
    border-top: var(--edge-w) solid var(--line-strong);
  }
  .sheet li {
    display: grid;
    grid-template-columns: minmax(0, 1fr) auto auto;
    align-items: baseline;
    column-gap: var(--space-4);
    padding: var(--space-3) 0;
    border-bottom: var(--rule-w) solid var(--line);
  }
  .ex-name {
    font-weight: 600;
  }
  .ex-count {
    font-size: var(--size-small);
    color: var(--text-muted);
  }
  .ex-kg .num {
    font-size: var(--size-heading);
  }
  .ex-kg {
    text-align: right;
    white-space: nowrap;
  }
  .ex-notes,
  .ex-change {
    grid-column: 1 / -1;
    font-size: var(--size-small);
    margin-top: var(--space-1);
  }
  .ex-change {
    color: var(--text-muted);
  }
  .ex-change.up::before {
    content: '▲ ' / '';
    color: var(--text);
    font-size: 0.7em;
  }
  .picks {
    display: flex;
    flex-wrap: wrap;
    gap: var(--space-2);
    margin-top: var(--space-3);
  }
  .picks .pick {
    margin-top: 0;
  }
  /* The sport, painted like a team-car door panel, as on an activity. */
  .sport-tag {
    display: inline-block;
    margin-right: var(--space-1); /* plus the real space after it */
    padding: 0.0625rem 0.4375rem;
    border-radius: var(--radius-s);
    font-family: var(--font-ui);
    font-size: var(--size-label);
    font-weight: 700;
    letter-spacing: 0.02em;
    color: var(--on-sport);
    background: var(--sport-ride);
    vertical-align: 0.0625rem;
  }
  .plan-acts {
    display: inline-flex;
    gap: var(--space-4);
  }
  /* The evening's Start: in the plan, outlined, away from Change. */
  .start-inline {
    width: 100%;
    margin-top: var(--space-3);
  }
  .sec-h h2 {
    font-size: inherit;
  }
  .ride-done {
    display: flex;
    align-items: center;
    gap: var(--space-2);
    min-height: 2.75rem;
    margin-top: var(--space-2);
    font-weight: 600;
    color: var(--text);
    text-decoration: none;
  }
  .ride-check {
    margin-top: var(--space-1);
    color: var(--text-muted);
  }
  .ride-done .tick {
    color: var(--rec-green);
    font-weight: 700;
  }
  .ride-ease {
    margin-top: var(--space-3);
    padding: var(--space-3) var(--space-4);
    border: var(--edge-w) solid var(--line-strong);
    background: var(--surface-raised);
    border-radius: var(--radius-m);
  }
  .ride-ease .mono {
    margin-top: var(--space-1);
    color: var(--text-muted);
  }
  .ride-notes {
    margin-top: var(--space-2);
    white-space: pre-line;
    max-width: 60ch;
  }
  .no-lift {
    margin-top: var(--space-3);
  }
  .note {
    margin-top: var(--space-3);
  }
  .rides {
    margin-top: var(--space-6);
  }
  .ride-list {
    list-style: none;
    margin: 0;
    padding: 0;
  }
  .ride-list li + li {
    border-top: var(--rule-w) solid var(--line);
  }
  .ride-row {
    display: grid;
    grid-template-columns: 6.5rem minmax(0, 1fr) auto;
    align-items: baseline;
    gap: var(--space-3);
    width: 100%;
    min-height: 2.75rem;
    padding: var(--space-2) 0;
    border: 0;
    background: none;
    color: var(--text);
    font: inherit;
    text-align: left;
    cursor: pointer;
  }
  /* The smallest phones: the date gives the name room for a whole word. */
  @media (max-width: 22.5rem) {
    .ride-row {
      grid-template-columns: 5.25rem minmax(0, 1fr) auto;
    }
  }
  .rd,
  .rm {
    font-size: var(--size-small);
    color: var(--text-muted);
  }
  .rn {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    font-weight: 600;
  }
  /* A route's name tells it from its reverse, so it isn't cut short. */
  .rn.whole {
    white-space: normal;
    text-overflow: clip;
    overflow-wrap: anywhere;
  }
  /* The route gets the rest of the row under the name, and wraps. */
  .rr {
    grid-column: 2 / -1;
    margin-top: calc(var(--space-2) * -1);
    font-size: var(--size-small);
    color: var(--text-muted);
  }
  .rides-none {
    margin-top: var(--space-4);
  }
  /* Reads as a link in the sentence, like "Choose a workout" beside it. */
  .text-link {
    padding: 0;
    border: 0;
    background: none;
    color: inherit;
    font: inherit;
    text-decoration: underline;
    cursor: pointer;
  }
  /* A check-in that can wait: one row after Latest, opened in place. */
  .rate {
    display: grid;
    grid-template-columns: minmax(0, 1fr) auto;
    align-items: center;
    column-gap: var(--space-3);
    width: 100%;
    min-height: var(--tap-min);
    margin-top: var(--space-5);
    padding: var(--space-2) 0;
    border: 0;
    border-top: var(--edge-w) solid var(--line-strong);
    background: none;
    color: var(--text);
    font: inherit;
    text-align: left;
    cursor: pointer;
  }
  .rate-q {
    font-weight: 600;
  }
  .rate-sub {
    grid-row: 2;
    font-size: var(--size-small);
    color: var(--text-muted);
  }
  .rate :global(svg) {
    grid-row: 1 / 3;
    grid-column: 2;
    color: var(--text-muted);
  }
  .rate:hover .rate-q {
    text-decoration: underline;
    text-underline-offset: 0.15em;
  }
  .rate:focus-visible {
    outline: 2px solid var(--focus);
    outline-offset: 2px;
  }
  .plan-head {
    display: flex;
    justify-content: space-between;
    align-items: baseline;
    gap: var(--space-3);
  }
  .pick {
    margin-top: var(--space-3);
  }
  .empty-plan .small {
    margin-top: var(--space-2);
  }
  .empty {
    display: grid;
    gap: var(--space-3);
    justify-items: start;
    margin-top: var(--space-6);
  }
  .empty h1 {
    font-size: var(--size-heading);
  }
  .recent {
    margin-top: var(--space-6);
  }
</style>
