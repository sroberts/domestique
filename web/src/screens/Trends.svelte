<script lang="ts">
  import ChevronRight from '@lucide/svelte/icons/chevron-right';
  import CoachNote from '../components/CoachNote.svelte';
  import CurveChart from '../components/CurveChart.svelte';
  import ExerciseAliases from '../components/ExerciseAliases.svelte';
  import ExerciseGroups from '../components/ExerciseGroups.svelte';
  import LoadChart from '../components/LoadChart.svelte';
  import AskLink from '../components/AskLink.svelte';
  import SyncStatus from '../components/SyncStatus.svelte';
  import WeekBars from '../components/WeekBars.svelte';
  import { cachedGet, fetchLoad, fetchSleep, fetchTrends } from '../lib/data';
  import { Recheck } from '../lib/recheck';
  import { compareLine } from '../lib/durability';
  import { groupTotals, keyLine, weeklyAvg } from '../lib/groups';
  import { spanLine } from '../lib/rides';
  import { day, hm, time } from '../lib/format';
  import { link } from '../lib/router.svelte';
  import type { LiftPR, LoadDay, SleepTrends, Trends, WeekNote } from '../lib/types';

  const ranges = [
    { days: 90, label: '3 months' },
    { days: 182, label: '6 months' },
    { days: 365, label: '1 year' },
  ];
  let range = $state(90);
  let load = $state<LoadDay[]>([]);
  /** Days exist but carry no load (lifts waiting on heart rate, no rides
   * with power): a flat line at zero says nothing, so say why instead. */
  let flat = $derived(load.every((d) => !d.ctl && !d.atl && !d.tsb));
  /** Days since the first day with any load in range. Fitness is a 42-day
   * average, so under four weeks the chart is a line hugging zero that
   * reads as "no fitness" rather than "not enough history yet". */
  let historyDays = $derived.by(() => {
    const i = load.findIndex((d) => d.tss > 0);
    return i < 0 ? 0 : load.length - i;
  });
  const SHORT_DAYS = 28;
  let trends = $state<Trends | null>(null);
  let stale = $state<number | null>(null);
  let empty = $state(false);

  $effect(() => {
    const days = range;
    fetchLoad(days).then((r) => {
      if (r.data) load = r.data.days;
      stale = r.stale ?? stale;
    });
  });
  $effect(() => {
    fetchTrends().then((r) => {
      trends = r.data;
      stale = r.stale ?? stale;
      empty = !!r.data && r.data.weeks.every((w) => w.count === 0) && r.data.lifts.length === 0;
    });
  });

  // Two weeks of sleep, as a line that opens the Sleep screen.
  let sleep = $state<SleepTrends | null>(null);
  $effect(() => {
    fetchSleep(2).then((r) => (sleep = r.data));
  });

  // Last week's note from Outpost's LLM, when there's a model.
  let week = $state<WeekNote | null>(null);
  let weekTick = $state(0);
  const recheck = new Recheck(() => weekTick++);
  $effect(() => () => recheck.stop());
  $effect(() => {
    void weekTick;
    cachedGet<WeekNote>('/v1/week-note').then((r) => {
      if (r.data) week = r.data;
      recheck.after(!!r.data?.note?.pending && !r.stale);
    });
  });

  let curveDurations = $derived(trends?.curve_all_time.map((c) => c.duration) ?? []);
  let hasPower = $derived(!!trends?.curve_all_time.some((c) => c.watts > 0));
  // When every best is recent, two identical lines would be one line and a legend lie.
  let sameCurve = $derived(!!trends && trends.curve_90d.every((c, i) => c.watts === (trends!.curve_all_time[i]?.watts ?? 0)));
  let ftpMax = $derived(Math.max(1, ...(trends?.ftp_history.map((f) => f.ftp) ?? [1])));
  let ftpMin = $derived(Math.min(...(trends?.ftp_history.map((f) => f.ftp) ?? [0])));

  /** How a lift's best has moved since its first session, said plainly
   * ("up 4 kg since Tue 3 Oct"). Nothing for a lift done once: there's no
   * earlier best to measure against. */
  function changeText(l: LiftPR): string {
    const first = l.history[0];
    if (!first || l.sessions < 2) return '';
    const d = Math.round(l.best_e1rm - first[1]);
    const since = `since ${day(first[0])}`;
    return d > 0 ? `up ${d} kg ${since}` : `level ${since}`;
  }

  /** minSpan is the least range drawn top to bottom, so small changes
   * (a lift's kilo, an efficiency's hundredth) don't fill the height. */
  function spark(h: [number, number][], w = 72, ht = 28, minSpan = 1): string {
    if (h.length < 2) return '';
    const vs = h.map((p) => p[1]);
    const lo = Math.min(...vs);
    const hi = Math.max(...vs);
    return h
      .map((p, i) => `${i ? 'L' : 'M'}${((i / (h.length - 1)) * w).toFixed(1)},${(ht - 2 - ((p[1] - lo) / Math.max(minSpan, hi - lo)) * (ht - 4)).toFixed(1)}`)
      .join('');
  }
</script>

<main class="page">
  <header class="top">
    <h1>Trends</h1>
    <AskLink />
    <SyncStatus />
  </header>
  {#if stale}<p class="notice">No connection. Showing trends as of {time(stale)}.</p>{/if}
  {#if week?.note?.text}<CoachNote label={`Week of ${day(new Date(`${week.week}T12:00:00`).getTime())}`} text={week.note.text} />{/if}
  {#if week?.keeps_coming_up?.length}
    <p class="recurring"><span class="label">Keeps coming up in your notes</span> {week.keeps_coming_up.join('; ')}</p>
  {/if}

  {#if empty}
    <section class="empty">
      <h2>Nothing to trend yet</h2>
      <p class="muted">Fitness, fatigue and power curves build from your rides. Import your Strava archive to start with years of history.</p>
      <a class="btn" href="/settings" use:link>Set up imports</a>
    </section>
  {:else}
    <section class="block" aria-labelledby="load-h">
      <div class="block-top">
        <h2 id="load-h" class="block-h">Fitness, fatigue and form</h2>
        <div class="seg" role="radiogroup" aria-label="Range">
          {#each ranges as r (r.days)}
            <button role="radio" aria-checked={range === r.days} class:on={range === r.days} onclick={() => (range = r.days)}>{r.label}</button>
          {/each}
        </div>
      </div>
      {#if load.length > 1 && flat}
        <p class="note flat-note">No training load in this range yet. It builds from rides with power and lifts with heart rate or Whoop strain, so it fills in as those sync.</p>
      {:else if load.length > 1 && historyDays < SHORT_DAYS}
        <p class="note flat-note">
          {historyDays} {historyDays === 1 ? 'day' : 'days'} of training load so far. Fitness is a six-week average, so its chart appears once there are four weeks to draw. Weekly load below shows what's in so far.
        </p>
      {:else if load.length > 1}
        <LoadChart days={load} />
        <p class="note">
          Fitness is a 42-day average of daily load, fatigue a 7-day one, and form is yesterday's fitness minus yesterday's fatigue (how fresh you start the day), so it can differ from today's two numbers. Rides count
          by power, lifts by Whoop strain or heart rate.
        </p>
      {/if}
    </section>

    {#if sleep?.last && sleep.nights.length}
      <section class="block" aria-labelledby="sleep-h">
        <h2 id="sleep-h" class="block-h">Sleep <span class="muted sub-h">last 2 weeks</span></h2>
        <a class="sleep-row" href="/sleep" use:link>
          <span><span class="num">{hm(sleep.avg_asleep_s)}</span><span class="unit">a night</span></span>
          {#if sleep.avg_baseline_s}<span><span class="num">{hm(sleep.avg_baseline_s)}</span><span class="unit">your usual need</span></span>{/if}
          {#if sleep.debt.nights}<span><span class="num">{hm(sleep.debt.s)}</span><span class="unit">short, last 7 nights</span></span>{/if}
          <span class="sleep-go muted">Sleep <ChevronRight size={16} aria-hidden="true" /></span>
        </a>
      </section>
    {/if}

    {#if trends}
      <section class="block" aria-labelledby="wk-h">
        <h2 id="wk-h" class="block-h">Weekly load</h2>
        <WeekBars weeks={trends.weeks.slice(Math.max(0, Math.min(trends.weeks.findIndex((w) => w.count > 0), trends.weeks.length - 8)))} />
      </section>

      {#if hasPower}
        <section class="block" aria-labelledby="pc-h">
          <h2 id="pc-h" class="block-h">Power curve <span class="mono muted">FTP {trends.athlete.ftp} W ({trends.athlete.ftp_source})</span></h2>
          <CurveChart
            durations={curveDurations}
            series={sameCurve
              ? [{ label: 'All time, same as the last 90 days', values: trends.curve_all_time.map((c) => c.watts), style: 'primary' }]
              : [
                  { label: 'Last 90 days', values: trends.curve_90d.map((c) => c.watts), style: 'primary' },
                  { label: 'All time', values: trends.curve_all_time.map((c) => c.watts), style: 'compare' },
                ]}
          />
          <ul class="bests">
            {#each trends.curve_all_time.filter((c) => [5, 60, 300, 1200, 3600].includes(c.duration) && c.watts > 0) as c (c.duration)}
              <li>
                <span class="dlabel">{c.duration < 60 ? `${c.duration} s` : c.duration < 3600 ? `${c.duration / 60} min` : '1 hour'}</span>
                <span class="num">{c.watts}</span><span class="unit">W</span>
                {#if c.activity_id}<a class="mono when" href={`/activity/${c.activity_id}`} use:link>{day(c.at ?? 0)}</a>{/if}
              </li>
            {/each}
          </ul>
        </section>
      {/if}

      {#if trends.durability?.rides.length}
        {@const dur = trends.durability}
        {@const span = dur.last_4_weeks.rides ? dur.last_4_weeks : dur.weeks_5_to_12}
        <section class="block" aria-labelledby="dur-h">
          <h2 id="dur-h" class="block-h">Aerobic durability <span class="muted sub-h">endurance rides, last 12 weeks</span></h2>
          <div class="sleep-row dur-row">
            {#if span.ef != null}<span><span class="num">{span.ef.toFixed(2)}</span><span class="unit">efficiency</span></span>{/if}
            {#if span.decoupling_pct != null}<span><span class="num">{span.decoupling_pct.toFixed(1)}%</span><span class="unit">drift</span></span>{/if}
            <span class="muted dur-n">{dur.last_4_weeks.rides ? 'last 4 weeks' : 'weeks 5 to 12'}, median of {span.rides} {span.rides === 1 ? 'ride' : 'rides'}</span>
            {#if dur.rides.length > 1}
              <svg class="spark dur-spark" width="72" height="28" aria-hidden="true">
                <path d={spark(dur.rides.map((x) => [x.at, x.ef] as [number, number]), 72, 28, 0.1)} />
              </svg>
            {/if}
          </div>
          {#if compareLine(dur)}<p class="note">{compareLine(dur)}</p>{/if}
          <p class="note">Efficiency is normalised power per beat; drift is how far it fell from the first half of a ride to the second. A rising efficiency and a drift under 5% mean the base is building.</p>
        </section>
      {/if}

      {#if trends.plans?.last_12_weeks.planned}
        {@const pl = trends.plans}
        {@const span = pl.last_4_weeks.planned ? pl.last_4_weeks : pl.last_12_weeks}
        <section class="block" aria-labelledby="plan-h">
          <h2 id="plan-h" class="block-h">Rides against the plan <span class="muted sub-h">{pl.last_4_weeks.planned ? 'last 4 weeks' : 'last 12 weeks'}</span></h2>
          <div class="sleep-row">
            <span><span class="num">{Math.round((span.as_planned / span.planned) * 100)}%</span><span class="unit">as planned</span></span>
          </div>
          <p class="note">{spanLine(span)}</p>
          {#if pl.last_4_weeks.planned && pl.last_12_weeks.planned > pl.last_4_weeks.planned}<p class="note">Over 12 weeks: {spanLine(pl.last_12_weeks)}</p>{/if}
          <p class="note">As planned means as long, near enough, and at the planned intensity, read from power or, without it, heart rate. On a Zwift route, its distance and climbing have to match too.</p>
        </section>
      {/if}

      {#if trends.ftp_history.length > 1}
        <section class="block" aria-labelledby="ftp-h">
          <h2 id="ftp-h" class="block-h">FTP by month <span class="muted sub-h">95% of best 20 minutes, rolling 120 days</span></h2>
          <ol class="ftp">
            {#each trends.ftp_history.slice(-12) as f (f.month)}
              <li>
                <span class="bar" style:height={`${20 + ((f.ftp - ftpMin) / Math.max(1, ftpMax - ftpMin)) * 60}%`}></span>
                <span class="num v">{f.ftp}</span>
                <span class="mono m">{new Date(f.month + '-15').toLocaleString('en-GB', { month: 'short' })}</span>
              </li>
            {/each}
          </ol>
        </section>
      {/if}

      {#if trends.muscle_groups && Object.values(groupTotals(trends.muscle_groups)).some((n) => n > 0)}
        {@const mg = trends.muscle_groups}
        {@const totals = groupTotals(mg)}
        <section class="block" aria-labelledby="mg-h">
          <h2 id="mg-h" class="block-h">Sets by muscle group <span class="muted sub-h">working sets a week, last 12 weeks</span></h2>
          <ul class="lifts">
            {#each mg.groups.filter((g) => (totals[g.key] ?? 0) > 0) as g (g.key)}
              <li>
                <span class="l-name">{g.label}</span>
                <svg class="spark" width="72" height="28" aria-hidden="true"><path d={spark(mg.weeks.map((w, i) => [i, w.sets[g.key] ?? 0] as [number, number]))} /></svg>
                <span class="l-best"><span class="num">{weeklyAvg(mg, g.key)}</span><span class="unit">a week</span></span>
                <span class="mono muted l-meta"><span class="piece">average of the last 4 weeks</span><span class="dot" aria-hidden="true">·</span><span class="piece">{totals[g.key]} sets in 12 weeks</span></span>
              </li>
            {/each}
          </ul>
          {#if keyLine(mg)}<p class="note">{keyLine(mg)} A comparison, not a cause.</p>{/if}
        </section>
      {/if}

      {#if trends.lifts.length > 0}
        <section class="block" aria-labelledby="lift-h">
          <h2 id="lift-h" class="block-h">Lifts <span class="muted sub-h">estimated one-rep max</span></h2>
          <ul class="lifts">
            {#each trends.lifts as l (l.exercise)}
              {@const change = changeText(l)}
              <!-- No PR badge: the change since the first session says it the
                   way a director would ("up 4 kg since Tue 3 Oct"). -->
              <li>
                <span class="l-name">{l.exercise}</span>
                <svg class="spark" width="72" height="28" aria-hidden="true"><path d={spark(l.history)} /></svg>
                <span class="l-best"><span class="num">{l.best_e1rm.toFixed(0)}</span><span class="unit">kg</span></span>
                <!-- Each piece keeps its words together; the line breaks between them. -->
                <span class="mono muted l-meta">
                  {#if change}<span class="piece l-change">{change}</span><span class="dot" aria-hidden="true">·</span>{/if}<span class="piece">best {l.best_set}, {day(l.best_at)}</span><span class="dot" aria-hidden="true">·</span><span class="piece">{l.sessions} {l.sessions === 1 ? 'session' : 'sessions'}</span>
                </span>
              </li>
            {/each}
          </ul>
          <ExerciseAliases onchange={() => fetchTrends().then((r) => (trends = r.data ?? trends))} />
          <ExerciseGroups onchange={() => fetchTrends().then((r) => (trends = r.data ?? trends))} />
        </section>
      {/if}
    {/if}
  {/if}
</main>

<style>
  .page {
    max-width: var(--page-list);
    margin: 0 auto;
    padding: calc(var(--safe-top) + var(--space-2)) var(--gutter) 0;
  }
  @media (min-width: 900px) {
    .page {
      max-width: var(--page-wide);
    }
  }
  .top {
    display: flex;
    justify-content: space-between;
    align-items: center;
    min-height: 2.75rem;
  }
  h1 {
    font-size: var(--size-heading);
  }
  .recurring {
    margin: var(--space-2) 0 0;
    font-size: var(--size-small);
    max-width: 62ch;
  }
  .recurring .label {
    display: block;
  }
  .notice {
    margin-top: var(--space-3);
    padding: var(--space-3) var(--space-4);
    border: var(--edge-w) solid var(--line-strong);
    border-radius: var(--radius-m);
    font-size: var(--size-small);
  }
  .empty {
    display: grid;
    gap: var(--space-3);
    justify-items: start;
    margin-top: var(--space-7);
  }
  .block {
    margin-top: var(--space-6);
  }
  .block-top {
    display: flex;
    flex-wrap: wrap;
    justify-content: space-between;
    align-items: center;
    gap: var(--space-2);
    margin-bottom: var(--space-3);
  }
  .block-top .block-h {
    margin: 0;
  }
  .block-h {
    display: flex;
    flex-wrap: wrap;
    justify-content: space-between;
    align-items: baseline;
    gap: var(--space-2);
    font-size: var(--size-body);
    margin-bottom: var(--space-3);
  }
  .block-h .mono,
  .block-h .sub-h {
    font-size: var(--size-label);
    font-weight: 400;
  }
  .seg {
    display: inline-flex;
    border: var(--edge-w) solid var(--line-strong);
    border-radius: var(--radius-m);
    overflow: hidden;
  }
  .seg button {
    min-height: var(--control-h);
    padding: 0 var(--space-3);
    border: 0;
    background: transparent;
    font-size: var(--size-label);
    font-weight: 600;
    color: var(--text-muted);
    cursor: pointer;
  }
  .seg button + button {
    border-left: var(--edge-w) solid var(--line-strong);
  }
  .seg button.on {
    background: var(--text);
    color: var(--bg);
  }
  .sleep-row {
    display: flex;
    flex-wrap: wrap;
    align-items: baseline;
    gap: var(--space-2) var(--space-5);
    min-height: 2.75rem;
    padding: var(--space-2) 0;
    border-top: var(--rule-w) solid var(--line);
    border-bottom: var(--rule-w) solid var(--line);
    color: inherit;
    text-decoration: none;
  }
  .sleep-row .num {
    font-size: var(--size-stat);
    line-height: 1;
  }
  .sleep-row .unit {
    margin-left: var(--space-1);
    font-size: var(--size-small);
    color: var(--text-muted);
  }
  .sleep-go {
    display: inline-flex;
    align-items: center;
    margin-left: auto;
    font-size: var(--size-small);
    font-weight: 600;
  }
  .sleep-row:hover .sleep-go {
    color: var(--text);
  }
  .flat-note {
    font-size: var(--size-small);
  }
  .note {
    margin-top: var(--space-3);
    font-size: var(--size-label);
    color: var(--text-muted);
    max-width: 62ch;
  }
  .bests {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(6rem, 1fr));
    gap: var(--space-3);
    list-style: none;
    margin: var(--space-4) 0 0;
    padding: var(--space-3) 0 0;
    border-top: var(--rule-w) solid var(--line);
  }
  .bests li {
    display: grid;
    grid-template-columns: auto 1fr;
    align-items: baseline;
    column-gap: 0.25rem;
  }
  .bests .dlabel {
    grid-column: 1 / -1;
    font-size: var(--size-label);
    font-weight: 600;
    color: var(--text-muted);
  }
  .bests .num {
    font-size: var(--size-heading);
  }
  .unit {
    font-size: var(--size-label);
    color: var(--text-muted);
  }
  .bests .when {
    grid-column: 1 / -1;
    display: inline-flex;
    align-items: center;
    min-height: 2.75rem;
    margin-top: -0.5rem;
    font-size: var(--size-label);
    color: var(--text-muted);
  }
  .ftp {
    display: flex;
    align-items: flex-end;
    gap: var(--space-2);
    height: 8rem;
    list-style: none;
    margin: 0;
    padding: 0;
    border-bottom: var(--edge-w) solid var(--line-strong);
  }
  .ftp li {
    flex: 1;
    max-width: 3rem;
    height: 100%;
    display: flex;
    flex-direction: column;
    justify-content: flex-end;
    align-items: center;
    gap: 0.25rem;
    position: relative;
  }
  .ftp .bar {
    width: min(100%, 24px);
    background: var(--text-muted);
    border-radius: 4px 4px 0 0;
    order: 2;
  }
  .ftp li:last-child .bar {
    background: var(--text);
  }
  .ftp .v {
    order: 1;
    font-size: var(--size-small);
  }
  .ftp .m {
    position: absolute;
    bottom: -1.4rem;
    font-size: var(--size-label);
    color: var(--text-muted);
  }
  .lifts {
    list-style: none;
    margin: var(--space-6) 0 0;
    padding: 0;
  }
  .block:has(.ftp) {
    padding-bottom: var(--space-5);
  }
  .block:has(.ftp) + .block .lifts,
  .lifts {
    margin-top: 0;
  }
  /* Name, trend and best on one line; the detail runs full width under
     them so nothing wraps into a narrow column. */
  .lifts li {
    display: grid;
    grid-template-columns: minmax(0, 1fr) 72px auto;
    align-items: center;
    column-gap: var(--space-3);
    row-gap: var(--space-1);
    padding: var(--space-3) 0;
    border-bottom: var(--rule-w) solid var(--line);
  }
  .l-name {
    font-weight: 600;
    min-width: 0;
  }
  .l-meta {
    grid-column: 1 / -1;
    display: flex;
    flex-wrap: wrap;
    column-gap: 0.5em;
    font-size: var(--size-label);
  }
  .l-meta .piece {
    white-space: nowrap;
  }
  .l-change {
    color: var(--text);
  }
  .dur-n {
    font-size: var(--size-small);
  }
  .dur-spark {
    margin-left: auto;
    align-self: center;
  }
  .spark path {
    fill: none;
    stroke: var(--text-muted);
    stroke-width: 1.5;
  }
  .l-best {
    display: flex;
    align-items: baseline;
    justify-content: flex-end;
    gap: 0.25rem;
  }
  .l-best .num {
    font-size: var(--size-heading);
  }
</style>
