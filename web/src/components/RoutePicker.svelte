<script lang="ts">
  // Find a Zwift route by name, length or climbing. Lengths are one lap with
  // the lead-in.
  import { findRoutes, routeOnce, routeText, type RouteSort } from '../lib/rides';
  import type { ZwiftRoute } from '../lib/types';

  let { routes, onpick }: { routes: ZwiftRoute[]; onpick: (r: ZwiftRoute) => void } = $props();

  const SORTS: { k: RouteSort; label: string }[] = [
    { k: 'name', label: 'Name' },
    { k: 'distance', label: 'Shortest' },
    { k: 'climb', label: 'Flattest' },
  ];
  let q = $state('');
  let sort = $state<RouteSort>('name');
  let found = $derived(findRoutes(routes, q, sort));
</script>

<div class="picker">
  <!-- Enter here would plan the ride: the field sits in the sheet's form. -->
  <input
    type="search"
    bind:value={q}
    aria-label="Find a Zwift route"
    placeholder="Route or world"
    autocomplete="off"
    onkeydown={(e) => e.key === 'Enter' && e.preventDefault()}
  />
  <div class="sorts" role="group" aria-label="Order routes by">
    {#each SORTS as s (s.k)}
      <button type="button" class:on={sort === s.k} aria-pressed={sort === s.k} onclick={() => (sort = s.k)}>{s.label}</button>
    {/each}
  </div>
  {#if found.length}
    <ul>
      {#each found as r (r.slug)}
        <li>
          <button type="button" class="row" onclick={() => onpick(r)}>
            <span class="name">{r.name}</span>
            <span class="world">{r.world}{r.event_only ? ' · events only' : ''}</span>
            <span class="mono len">{routeText(routeOnce(r))}</span>
          </button>
        </li>
      {/each}
    </ul>
  {:else}
    <p class="none">No route by that name.</p>
  {/if}
</div>

<style>
  .picker {
    display: grid;
    gap: var(--space-2);
  }
  input {
    width: 100%;
    min-height: var(--control-h);
    padding: 0 var(--space-3);
    border: var(--edge-w) solid var(--line-strong);
    border-radius: var(--radius-m);
    background: var(--bg);
    color: var(--text);
    font: inherit;
  }
  input::placeholder {
    color: var(--text-muted);
  }
  .sorts {
    display: grid;
    grid-template-columns: repeat(3, 1fr);
    border: var(--edge-w) solid var(--line-strong);
    border-radius: var(--radius-m);
    overflow: hidden;
  }
  .sorts button {
    min-height: 2.75rem;
    border: 0;
    background: none;
    color: var(--text-muted);
    font: inherit;
    font-size: var(--size-small);
    font-weight: 600;
    cursor: pointer;
  }
  .sorts button + button {
    border-left: var(--edge-w) solid var(--line-strong);
  }
  .sorts button.on {
    background: var(--text);
    color: var(--bg);
  }
  .sorts button:focus-visible,
  .row:focus-visible {
    outline: var(--focus-w) solid var(--focus);
    outline-offset: calc(var(--focus-w) * -1);
  }
  ul {
    max-height: 15rem;
    margin: 0;
    padding: 0;
    overflow-y: auto;
    list-style: none;
  }
  li + li {
    border-top: var(--rule-w) solid var(--line);
  }
  .row {
    display: grid;
    grid-template-columns: minmax(0, 1fr) auto;
    column-gap: var(--space-3);
    align-items: center;
    width: 100%;
    min-height: var(--tap-min);
    padding: var(--space-2) var(--space-1);
    border: 0;
    background: none;
    color: var(--text);
    font: inherit;
    text-align: left;
    cursor: pointer;
  }
  .name {
    font-weight: 600;
  }
  .world {
    grid-row: 2;
    font-size: var(--size-label);
    color: var(--text-muted);
  }
  .len {
    grid-column: 2;
    grid-row: 1 / span 2;
    font-size: var(--size-small);
  }
  .none {
    font-size: var(--size-small);
    color: var(--text-muted);
  }
</style>
