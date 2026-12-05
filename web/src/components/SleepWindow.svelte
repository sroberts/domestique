<script lang="ts">
  // When each night was spent in bed: a bar from bedtime down to waking, so a
  // regular week reads as a level band and a late night sticks out. Times are
  // counted from noon, so a bar can cross midnight. Hover, tap or drag to read a night.
  import { slotAt } from '../lib/chart';
  import { day } from '../lib/format';
  import type { SleepNight } from '../lib/types';

  let { nights, bed, wake, selected = $bindable(null) }: { nights: SleepNight[]; bed: string; wake: string; selected?: number | null } = $props();
  let width = $state(0);
  const H = 176;
  const PAD = { top: 10, right: 16, bottom: 22, left: 40 }; // room for the last date

  /** Minutes after noon: bedtime before noon is the small hours. */
  function fromNoon(t: string, isWake: boolean): number {
    const [h, m] = t.split(':').map(Number) as [number, number];
    const min = h * 60 + m;
    if (isWake) return h < 18 ? min + 12 * 60 : min - 12 * 60;
    return h < 12 ? min + 12 * 60 : min - 12 * 60;
  }
  let rows = $derived(nights.map((n) => ({ n, from: fromNoon(n.bed, false), to: fromNoon(n.wake, true) })));
  let lo = $derived(Math.floor((Math.min(...rows.map((r) => r.from)) - 30) / 60) * 60);
  let hi = $derived(Math.ceil((Math.max(...rows.map((r) => r.to)) + 30) / 60) * 60);
  let slot = $derived((width - PAD.left - PAD.right) / Math.max(1, nights.length));
  let bw = $derived(Math.min(14, Math.max(2, slot - 2)));
  const y = (m: number) => PAD.top + ((m - lo) / Math.max(60, hi - lo)) * (H - PAD.top - PAD.bottom);
  let hours = $derived.by(() => {
    const step = hi - lo > 10 * 60 ? 180 : 120;
    const out: number[] = [];
    for (let m = Math.ceil(lo / step) * step; m <= hi; m += step) out.push(m);
    return out;
  });
  const clockOf = (m: number) => `${String((Math.floor(m / 60) + 12) % 24).padStart(2, '0')}:00`;
  // The night picked, shared with the other chart on the screen.
  let hover = $derived(selected);
  let cur = $derived(nights[hover ?? nights.length - 1]);
  const dayOf = (d: string) => day(new Date(`${d}T12:00`).getTime());
  // Hover, tap or drag a finger along the chart to pick a night; a touch
  // keeps the last night it was on, and only a mouse moving away lets go.
  // touch-action: pan-y leaves vertical swipes to the page.
  const plotX = (e: PointerEvent) => e.clientX - (e.currentTarget as SVGSVGElement).getBoundingClientRect().left - PAD.left;
  const pick = (e: PointerEvent) => {
    selected = slotAt(plotX(e), slot, nights.length);
  };
  const move = (e: PointerEvent) => {
    if (e.buttons) pick(e); // dragging: past either end keeps the first or last
    else if (e.pointerType === 'mouse') {
      const x = plotX(e);
      selected = x >= 0 && x < slot * nights.length ? slotAt(x, slot, nights.length) : null;
    }
  };
  const leave = (e: PointerEvent) => {
    if (e.pointerType === 'mouse') selected = null;
  };
  // Arrow keys step through the nights; Escape goes back to last night.
  function key(e: KeyboardEvent) {
    const last = nights.length - 1;
    const cur = selected ?? last;
    if (e.key === 'ArrowLeft') selected = Math.max(0, cur - 1);
    else if (e.key === 'ArrowRight') selected = Math.min(last, cur + 1);
    else if (e.key === 'Home') selected = 0;
    else if (e.key === 'End' || e.key === 'Escape') selected = null;
    else return;
    e.preventDefault();
  }
  let every = $derived(Math.max(1, Math.ceil(nights.length / 6)));
  let typical = $derived(bed && wake ? { from: fromNoon(bed, false), to: fromNoon(wake, true) } : null);
</script>

<div class="window" bind:clientWidth={width}>
  {#if cur}
    <p class="read" aria-live="polite">
      <span class="mono when">{hover == null ? 'Last night' : dayOf(cur.date)}</span>
      <strong class="num">{cur.bed}</strong> to <strong class="num">{cur.wake}</strong>
    </p>
  {/if}
  {#if width > 0 && rows.length}
    <!-- Stepped like a slider: each night is a value the readout above speaks. -->
    <svg {width} height={H} role="slider" tabindex="0" onkeydown={key}
      onpointerdown={pick} onpointermove={move} onpointerleave={leave}
      aria-label={`Bed and wake times for ${nights.length} nights; usually ${bed} to ${wake}`}
      aria-valuemin={0} aria-valuemax={nights.length - 1} aria-valuenow={hover ?? nights.length - 1}
      aria-valuetext={cur ? `${dayOf(cur.date)}: bed ${cur.bed}, up ${cur.wake}` : ''}>
      {#each hours as m (m)}
        <line class="grid" x1={PAD.left} x2={width - PAD.right} y1={y(m)} y2={y(m)} />
        <text class="axis" x={PAD.left - 6} y={y(m) + 4} text-anchor="end">{clockOf(m)}</text>
      {/each}
      {#if typical}
        <!-- The usual window, behind the nights: what "regular" means here. -->
        <rect class="usual" x={PAD.left} width={width - PAD.left - PAD.right} y={y(typical.from)} height={Math.max(1, y(typical.to) - y(typical.from))} />
      {/if}
      {#each rows as r, i (r.n.date)}
        {@const cx = PAD.left + slot * i + slot / 2}
        <rect class="inbed" class:dim={hover != null && hover !== i} x={cx - bw / 2} width={bw} y={y(r.from)}
          height={Math.max(2, y(r.to) - y(r.from))} rx={Math.min(3, bw / 2)} />
        <rect class="hit" x={PAD.left + slot * i} width={slot} y={PAD.top} height={H - PAD.top - PAD.bottom} />
        {#if (nights.length - 1 - i) % every === 0}
          <text class="axis" x={cx} y={H - 6} text-anchor="middle">{new Date(`${r.n.date}T12:00`).toLocaleString('en-GB', { day: 'numeric', month: 'short' })}</text>
        {/if}
      {/each}
    </svg>
    {#if typical}<p class="key-usual"><span class="sw" aria-hidden="true"></span>Shaded: your usual bed to wake, {bed}–{wake}</p>{/if}
  {/if}
</div>

<style>
  .read {
    min-height: 1.5rem;
    font-size: var(--size-small);
  }
  .read .num {
    font-size: var(--size-lead);
  }
  .when {
    font-size: var(--size-label);
    color: var(--text-muted);
    margin-right: var(--space-2);
  }
  svg:focus:not(:focus-visible) {
    outline: none; /* a tap picks a night; only the keyboard gets the ring */
  }
  svg:focus-visible {
    outline: var(--focus-w) solid var(--focus);
    outline-offset: calc(var(--focus-off) + 2px);
  }
  svg {
    display: block;
    overflow: visible;
    touch-action: pan-y;
    user-select: none; /* a drag picks nights, not the axis text */
    -webkit-user-select: none;
  }
  .grid {
    stroke: var(--grid);
  }
  .axis {
    font-family: var(--font-mono);
    font-size: 11px;
    fill: var(--text-muted);
  }
  .usual {
    fill: var(--band-active);
  }
  .key-usual {
    display: inline-flex;
    align-items: center;
    gap: var(--space-2);
    margin-top: var(--space-2);
    font-size: var(--size-small);
    color: var(--text-muted);
  }
  .key-usual .sw {
    width: 0.875rem;
    height: 0.625rem;
    border-radius: 2px;
    background: var(--band-active);
    border: var(--edge-w) solid var(--line-strong);
  }
  .inbed {
    fill: var(--sleep-deep);
    transition: opacity var(--dur-state) var(--ease-out);
  }
  .inbed.dim {
    opacity: 0.45;
  }
  .hit {
    fill: transparent;
    cursor: pointer;
  }
</style>
