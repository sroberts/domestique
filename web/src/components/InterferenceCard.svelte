<script lang="ts">
  // A leg day and a hard ride too close together: what the server saw, and
  // a day to move one of them to. Moving keeps the plan the same plan.
  import { HTTPError, OfflineError, postJSON } from '../lib/api';
  import { day } from '../lib/format';
  import { dateMs } from '../lib/rides';
  import type { Interference } from '../lib/types';

  let { it, onmoved }: { it: Interference; onmoved: () => void } = $props();

  let busy = $state(false);
  let error = $state('');

  const what = $derived(it.move?.kind === 'ride' ? 'ride' : 'leg day');

  async function move() {
    const m = it.move;
    if (!m || busy) return;
    busy = true;
    error = '';
    try {
      const base = m.kind === 'ride' ? '/v1/ride-plans/' : '/v1/plans/';
      await postJSON(`${base}${m.from}/move`, { to: m.to });
      onmoved();
    } catch (err) {
      error =
        err instanceof OfflineError ? 'No connection. Try again when you can reach the Mac Mini.'
        : err instanceof HTTPError ? err.message
        : "Couldn't move it. Try again.";
    } finally {
      busy = false;
    }
  }
</script>

<aside class="clash" aria-label="Lifting and riding too close together">
  <p class="label who">Legs and the bike</p>
  <p class="reason">{it.text}</p>
  {#if it.move}
    <div class="acts">
      <button class="btn" onclick={move} disabled={busy}>{busy ? 'Moving…' : `Move the ${what} to ${day(dateMs(it.move.to))}`}</button>
    </div>
  {/if}
</aside>
{#if error}<p class="small err" role="alert">{error}</p>{/if}

<style>
  .clash {
    margin: var(--space-3) 0;
    padding: var(--space-3) var(--space-4);
    background: var(--surface-raised);
    border: var(--rule-w) solid var(--line);
    border-radius: var(--radius-m);
  }
  .who {
    margin: 0 0 var(--space-1);
    color: var(--text-muted);
  }
  .reason {
    margin: 0;
    text-wrap: pretty;
  }
  .acts {
    margin-top: var(--space-3);
  }
  .err {
    color: var(--danger-ink);
  }
</style>
