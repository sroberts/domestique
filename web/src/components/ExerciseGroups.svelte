<script lang="ts">
  import { HTTPError, OfflineError, deleteJSON, getJSON, putJSON } from '../lib/api';
  import type { ExerciseGroups } from '../lib/types';

  // Each lift's muscle group, suggested from its name and changeable here,
  // so Today can tell a leg day from an upper-body one.
  let { onchange }: { onchange?: () => void } = $props();

  let data = $state<ExerciseGroups | null>(null);
  let busy = $state('');
  let status = $state('');

  function load() {
    getJSON<ExerciseGroups>('/v1/exercise-groups').then(
      (d) => (data = d),
      () => (data = null),
    );
  }
  $effect(load);

  async function choose(name: string, value: string) {
    if (busy) return;
    busy = name;
    status = '';
    try {
      if (value === 'suggested') await deleteJSON(`/v1/exercise-groups/${encodeURIComponent(name)}`);
      else await putJSON(`/v1/exercise-groups/${encodeURIComponent(name)}`, { group: value });
      load();
      onchange?.();
    } catch (err) {
      status =
        err instanceof OfflineError ? 'No connection. Try again when you can reach the Mac Mini.'
        : err instanceof HTTPError ? err.message
        : "Couldn't save that. Try again.";
    } finally {
      busy = '';
    }
  }
</script>

{#if data?.exercises.length}
  <details class="groups">
    <summary class="muted head">Muscle groups</summary>
    <ul>
      {#each data.exercises as e, i (e.name)}
        <li>
          <label for={`grp-${i}`} class="name">{e.name}</label>
          <select id={`grp-${i}`} value={e.group} disabled={!!busy} onchange={(ev) => choose(e.name, ev.currentTarget.value)}>
            {#each data.groups as g (g.key)}<option value={g.key}>{g.label}</option>{/each}
            <option value="">None</option>
            {#if e.chosen}<option value="suggested">Back to the suggestion</option>{/if}
          </select>
        </li>
      {/each}
    </ul>
  </details>
{/if}
<p class="status" role="status">{status}</p>

<style>
  .groups {
    margin-top: var(--space-4);
    font-size: var(--size-small);
  }
  .head {
    font-weight: 600;
    cursor: pointer;
    min-height: 2.75rem;
    display: flex;
    align-items: center;
  }
  ul {
    list-style: none;
    margin: var(--space-1) 0 0;
    padding: 0;
  }
  li {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: var(--space-2);
    padding: var(--space-1) 0;
    border-bottom: var(--rule-w) solid var(--line);
  }
  .name {
    font-weight: 600;
  }
  select {
    min-height: 2.75rem;
    font: inherit;
  }
  .status {
    font-size: var(--size-small);
  }
  .status:empty {
    display: none;
  }
</style>
