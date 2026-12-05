<script lang="ts">
  // The Session Summary trace: heart rate over time with every set shaded as a
  // band, like a stage profile with its climbs marked. Lifts are labelled along
  // the foot like towns on the route. A circuit's rounds sit behind its sets
  // as wider, fainter bands, so a round reads as one climb with its sets
  // marked inside it.
  import { link } from '../lib/router.svelte';
  import { roundsOf } from '../lib/workout.svelte';
  import type { Summary } from '../lib/types';

  interface Props {
    summary: Summary;
    selected: string | null;
    onselect: (id: string) => void;
  }
  let { summary, selected, onselect }: Props = $props();

  let width = $state(0);
  let height = $derived(width >= 640 ? 280 : 220);
  const PAD = { top: 22, right: 28, bottom: 46, left: 0 };

  let sets = $derived(summary.sets);
  let circ = $derived(roundsOf(summary.session.plan, sets));
  let selRound = $derived(circ.rounds.find((r) => selected && r.ids.includes(selected)));
  let start = $derived(summary.session.started_at);
  let end = $derived(summary.session.finished_at ?? sets.at(-1)?.ended_at ?? start);
  let t0 = $derived(start - 60_000);
  let t1 = $derived(end + 60_000);

  let visible = $derived(summary.hr.filter((h) => h.t >= t0 && h.t <= t1));
  let lo = $derived.by(() => {
    const min = visible.length ? Math.min(...visible.map((h) => h.bpm)) : summary.zones[0];
    return Math.floor((Math.min(min, summary.zones[0]) - 6) / 10) * 10;
  });
  let hi = $derived.by(() => {
    const max = visible.length ? Math.max(...visible.map((h) => h.bpm)) : summary.zones[3];
    return Math.max(max + 8, summary.zones[3] + 6);
  });

  let plotW = $derived(Math.max(0, width - PAD.left - PAD.right));
  /** Set numbers over the bands, thinned so none overlap: each sits at its
   * band's centre at least LABEL_GAP from the last one drawn, and the
   * selected set's number always shows, its close neighbours making way. */
  const LABEL_GAP = 18;
  let plotH = $derived(height - PAD.top - PAD.bottom);
  const x = (t: number) => PAD.left + ((t - t0) / (t1 - t0)) * plotW;
  const y = (bpm: number) => PAD.top + (1 - (bpm - lo) / (hi - lo)) * plotH;

  function zoneOf(bpm: number): number {
    for (let i = 4; i >= 0; i--) if (bpm >= summary.zones[i]!) return i + 1;
    return 0;
  }

  // Split the trace into runs of one zone, so color follows effort. Each run
  // shares its first point with the previous run's last, keeping the line whole.
  let setLabels = $derived.by(() => {
    const all = sets
      .filter((s) => !circ.places.has(s.id))
      .map((s) => ({ id: s.id, n: s.set_index + 1, cx: x(s.started_at) + Math.max(2, x(s.ended_at) - x(s.started_at)) / 2 }));
    const sel = all.find((l) => l.id === selected);
    const out: typeof all = [];
    let last = -Infinity;
    for (const l of all) {
      if (l !== sel && (l.cx - last < LABEL_GAP || (sel && Math.abs(l.cx - sel.cx) < LABEL_GAP))) continue;
      out.push(l);
      last = l.cx;
    }
    return out;
  });

  let runs = $derived.by(() => {
    const out: { zone: number; d: string }[] = [];
    let cur: { zone: number; pts: string[] } | null = null;
    for (const h of visible) {
      const z = zoneOf(h.bpm);
      const p = `${x(h.t).toFixed(1)},${y(h.bpm).toFixed(1)}`;
      if (!cur || cur.zone !== z) {
        if (cur) {
          cur.pts.push(p);
          out.push({ zone: cur.zone, d: 'M' + cur.pts.join('L') });
        }
        cur = { zone: z, pts: [p] };
      } else cur.pts.push(p);
    }
    if (cur) out.push({ zone: cur.zone, d: 'M' + cur.pts.join('L') });
    return out;
  });

  let zoneLines = $derived(
    summary.zones.map((bpm, i) => ({ zone: i + 1, bpm })).filter((z) => z.bpm > lo + 4 && z.bpm < hi - 2),
  );

  // Lift labels along the foot, on two rows so a short lift doesn't cut off
  // its neighbour's name. A label shortens only at the chart's edge; where
  // both rows are taken it's left to the table below.
  const CHAR = 6.6;
  let lifts = $derived.by(() => {
    const groups: { name: string; from: number }[] = [];
    for (const s of sets) {
      // A circuit is one stretch of the route, however many lifts it rotates.
      const p = circ.places.get(s.id);
      const name = p ? `Circuit ${p.letter}` : s.exercise_name;
      if (!groups.length || groups.at(-1)!.name !== name) groups.push({ name, from: s.started_at });
    }
    const plotEnd = PAD.left + plotW;
    const free = [-Infinity, -Infinity]; // x where each row is next free
    return groups.map((g) => {
      const left = x(g.from);
      const fits = (n: string) => n.length * CHAR + 10;
      let row = free.findIndex((f) => f <= left);
      let label = '';
      if (row !== -1) {
        // Room runs to the chart's right edge; the next lift is on the other row.
        const room = plotEnd + PAD.right - left;
        const maxChars = Math.floor((room - 10) / CHAR);
        label = g.name.length <= maxChars ? g.name : maxChars >= 4 ? g.name.slice(0, maxChars - 1).trimEnd() + '…' : '';
        if (label) free[row] = left + fits(label);
      } else row = 0; // both rows busy here: tick only, the table names it
      return { left, label, row, full: g.name };
    });
  });

  // Hit-testing: a set owns its band plus the rest after it.
  function pick(clientX: number, rect: DOMRect) {
    const px = clientX - rect.left;
    const t = t0 + ((px - PAD.left) / plotW) * (t1 - t0);
    let best: string | null = null;
    for (let i = 0; i < sets.length; i++) {
      const s = sets[i]!;
      const until = sets[i + 1]?.started_at ?? t1;
      if (t >= s.started_at - 20_000 && t < until - 20_000) best = s.id;
    }
    if (!best && sets.length) best = sets[0]!.id;
    if (best && best !== selected) onselect(best);
  }

  const onmove = (e: PointerEvent) => pick(e.clientX, (e.currentTarget as SVGElement).getBoundingClientRect());

  let bandsText = $derived(
    `${sets.length} sets shown as shaded bands` +
      (circ.rounds.length ? `, with ${circ.rounds.length} circuit ${circ.rounds.length === 1 ? 'round' : 'rounds'} shaded behind them` : ''),
  );
  let label = $derived(
    summary.hr_status === 'ready'
      ? `Heart rate across the session, peaking at ${summary.peak_bpm} bpm. ${bandsText}. The table below lists each set.`
      : summary.hr_status === 'pending' ? `${bandsText}. Heart rate not available yet.` : `${bandsText}. No heart rate was recorded.`,
  );
</script>

<div class="trace" bind:clientWidth={width}>
  {#if width > 0}
    <svg {width} {height} role="img" aria-label={label} onpointermove={onmove} onpointerdown={onmove}>
      <!-- zone guides -->
      {#each zoneLines as z (z.zone)}
        <line class="guide" x1={PAD.left} x2={PAD.left + plotW} y1={y(z.bpm)} y2={y(z.bpm)} />
        <text class="guide-label" x={PAD.left + plotW + 6} y={y(z.bpm) + 4}>Z{z.zone}</text>
      {/each}

      <!-- circuit rounds: one climb each, behind the sets done in it -->
      {#each circ.rounds as r, i (`${r.letter}${r.round}`)}
        {@const rx = x(r.from)}
        {@const rw = Math.max(2, x(r.to) - rx)}
        {@const prev = circ.rounds[i - 1]}
        {@const active = r === selRound}
        <rect class="round" class:active x={rx} y={PAD.top} width={rw} height={plotH} />
        <line class="round-cap" class:active x1={rx} x2={rx + rw} y1={PAD.top - 0.5} y2={PAD.top - 0.5} />
        {#if !prev || rx + rw / 2 - (x(prev.from) + x(prev.to)) / 2 >= 24 || active}
          <text class="set-n" class:active x={rx + rw / 2} y={PAD.top - 8}>R{r.round}</text>
        {/if}
      {/each}

      <!-- set bands: the climbs -->
      {#each sets as s (s.id)}
        {@const bx = x(s.started_at)}
        {@const bw = Math.max(2, x(s.ended_at) - bx)}
        <rect class="band" class:active={s.id === selected} x={bx} y={PAD.top} width={bw} height={plotH} />
        {#if s.id === selected}
          <rect class="band-cap" x={bx} y={PAD.top - 3} width={bw} height="3" />
        {/if}
      {/each}
      {#each setLabels as l (l.id)}
        <text class="set-n" class:active={l.id === selected} x={l.cx} y={PAD.top - 8}>{l.n}</text>
      {/each}

      <!-- the trace -->
      {#each runs as r, i (i)}
        <path class="hr" d={r.d} style:stroke={`var(--zone-${Math.max(1, r.zone)})`} />
      {/each}

      <!-- the foot: baseline and lift names -->
      <line class="foot" x1={PAD.left} x2={PAD.left + plotW} y1={PAD.top + plotH} y2={PAD.top + plotH} />
      {#each lifts as l (l.left)}
        <line class="tick" x1={l.left} x2={l.left} y1={PAD.top + plotH} y2={PAD.top + plotH + 6} />
        {#if l.label}
          <text class="lift" x={l.left + 3} y={PAD.top + plotH + 20 + l.row * 16}><title>{l.full}</title>{l.label}</text>
        {/if}
      {/each}
    </svg>
  {/if}
  {#if summary.hr_status === 'pending'}
    <div class="pending">
      <div class="pending-card">
        <p>Heart rate arrives when your watch syncs.</p>
        <p class="muted">This page checks every 10 seconds.</p>
      </div>
    </div>
  {:else if summary.hr_status === 'none'}
    <div class="pending">
      <div class="pending-card">
        <p>No heart rate for this session.</p>
        <p class="muted"><a href="/settings#hr-h2" use:link>Set up heart rate for lifting</a></p>
      </div>
    </div>
  {/if}
</div>

<style>
  .trace {
    position: relative;
    touch-action: pan-y;
  }
  svg {
    display: block;
    overflow: visible;
    cursor: crosshair;
    user-select: none;
    -webkit-user-select: none;
  }
  .guide {
    stroke: var(--line);
    stroke-dasharray: 2 4;
  }
  .guide-label,
  .set-n,
  .lift {
    font-family: var(--font-mono);
    font-size: 12px;
    fill: var(--text-muted);
  }
  .lift {
    font-family: var(--font-ui);
    font-weight: 600;
  }
  .set-n {
    text-anchor: middle;
  }
  .set-n.active {
    fill: var(--text);
    font-weight: 500;
  }
  .round {
    fill: var(--round-band);
  }
  .round-cap {
    stroke: var(--line-strong);
  }
  .round-cap.active {
    stroke: var(--text-muted);
  }
  .band {
    fill: var(--set-band);
    transition: fill var(--dur-state) var(--ease-out);
  }
  .band.active {
    fill: var(--set-band-active);
  }
  .band-cap {
    fill: var(--text);
  }
  .hr {
    fill: none;
    stroke-width: 2;
    stroke-linejoin: round;
    stroke-linecap: round;
  }
  .foot,
  .tick {
    stroke: var(--line-strong);
  }
  .pending {
    position: absolute;
    inset: 0 0 46px;
    display: grid;
    place-content: center;
    gap: var(--space-1);
    text-align: center;
    padding: var(--space-4);
    font-size: var(--size-small);
  }
  .pending-card {
    display: grid;
    gap: var(--space-1);
    padding: var(--space-3) var(--space-4);
    background: var(--bg);
    border: var(--rule-w) solid var(--line);
    border-radius: var(--radius-m);
  }
  .pending p:first-child {
    font-weight: 600;
    font-size: var(--size-body);
  }
</style>
