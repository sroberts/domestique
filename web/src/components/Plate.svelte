<script lang="ts">
  // A painted race-number plate: the current set number, the one thing you
  // look for from across the gym.
  interface Props {
    n: number;
    /** Out of how many; null in an AMRAP circuit, which has no end set. */
    of: number | null;
    active?: boolean;
    /** What's being counted: sets, or rounds of a circuit. */
    unit?: 'Set' | 'Round';
  }
  let { n, of, active = false, unit = 'Set' }: Props = $props();
</script>

<p class="plate-row">
  <span class="visually-hidden">{unit} {n}{of === null ? `, as many rounds as possible, ${n - 1} done` : ` of ${of}`}</span>
  <span class="plate num" class:active aria-hidden="true">{n}</span>
  <!-- Circuits say "rounds" so the plate never reads as the exercise count. -->
  {#if of === null}
    <!-- No total to count to: AMRAP stands where "of 4" would. The rounds
         done show on the rest screen, where the go-again call is made. -->
    <span class="num total amrap" aria-hidden="true">AMRAP</span>
  {:else}
    <span class="num total" aria-hidden="true">of {of}{unit === 'Round' ? (of === 1 ? ' round' : ' rounds') : ''}</span>
  {/if}
</p>

<style>
  .plate-row {
    display: flex;
    align-items: center;
    gap: var(--space-3);
  }
  .plate {
    display: grid;
    place-items: center;
    min-width: 4.5rem;
    height: 4.5rem;
    padding: 0 var(--space-3);
    background: var(--plate);
    color: var(--on-plate);
    font-size: calc(var(--size-body) * 3.5);
    font-weight: 700;
    border-radius: var(--radius-s);
    /* safety-pin holes, like a number pinned to a jersey */
    background-image:
      radial-gradient(circle at 7px 7px, var(--bg) 2px, transparent 2.5px),
      radial-gradient(circle at calc(100% - 7px) 7px, var(--bg) 2px, transparent 2.5px),
      radial-gradient(circle at 7px calc(100% - 7px), var(--bg) 2px, transparent 2.5px),
      radial-gradient(circle at calc(100% - 7px) calc(100% - 7px), var(--bg) 2px, transparent 2.5px);
    transition: box-shadow var(--dur-state) var(--ease-out);
  }
  /* In a set the plate is painted signal, ringed in the mark colour:
     readable from the bench. Under a theme the fill is its ink, like the
     plate at rest, so the ring alone says "in a set", drawn in ink too; the
     theme's accent neither fills nor rings it, where it could pass for go
     or for data. */
  .plate.active {
    background-color: var(--signal);
    color: var(--on-signal);
    box-shadow: 0 0 0 3px var(--bg), 0 0 0 5px var(--signal-mark-data);
  }
  .total.amrap {
    white-space: nowrap;
  }
  .total {
    font-size: var(--size-target);
    font-weight: 600;
    color: var(--text-muted);
  }
</style>
