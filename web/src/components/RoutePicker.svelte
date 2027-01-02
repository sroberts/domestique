<script lang="ts">
  // Find a Zwift route by name, by how long it takes, or by its climbing.
  import { onMount } from 'svelte';
  import { findRoutes, minutesText, routeMinutes, routeRide, routeText, type RouteSort } from '../lib/rides';
  import type { ZwiftRoute } from '../lib/types';

  let { routes, minutes, recent, current, onpick }: {
    routes: ZwiftRoute[];
    minutes: number; // how long a ride to fit
    recent: string[]; // slugs planned lately, newest first
    current: string; // the slug on the ride now, or ''
    onpick: (r: ZwiftRoute, laps: number) => void;
  } = $props();

  const SORTS: { k: RouteSort; label: string }[] = $derived([
    { k: 'fit', label: `Fits ${minutes} min` },
    { k: 'flat', label: 'Flattest' },
    { k: 'hilly', label: 'Hilliest' },
    { k: 'name', label: 'Name' },
  ]);
  let q = $state('');
  let sort = $state<RouteSort>('fit');
  let found = $derived(findRoutes(routes, q, sort, minutes, recent));

  // A new search or order starts from its top.
  let list = $state<HTMLUListElement>();
  $effect(() => {
    void [q, sort];
    if (list) list.scrollTop = 0;
  });

  let search = $state<HTMLInputElement>();
  onMount(() => search?.focus());

  // Enter would plan the ride, as the field sits in the sheet's form. Here it
  // picks the first route found.
  function enter(e: KeyboardEvent) {
    if (e.key !== 'Enter') return;
    e.preventDefault();
    if (q.trim() && found[0]) onpick(found[0].route, found[0].laps);
  }
</script>

<div class="picker">
  <input
    type="search"
    bind:this={search}
    bind:value={q}
    aria-label="Find a Zwift route"
    placeholder="Route or world"
    autocomplete="off"
    onkeydown={enter}
  />
  <div class="sorts" role="radiogroup" aria-label="Order routes by">
    {#each SORTS as s (s.k)}
      <label class:on={sort === s.k}><input type="radio" name="route-sort" bind:group={sort} value={s.k} /> {s.label}</label>
    {/each}
  </div>
  <p class="help" role="status">
    {#if found.length}{found.length} {found.length === 1 ? 'route' : 'routes'}, {sort === 'name' ? 'each for one lap with the lead-in' : `${sort === 'fit' ? '' : `${sort === 'flat' ? 'flattest' : 'hilliest'} near ${minutes} min first, `}each for the laps closest to ${minutes} min`}{:else}No route or world matches. Try part of the name.{/if}
  </p>
  {#if found.length}
    <ul bind:this={list}>
      {#each found as { route: r, laps, recent: lately } (r.slug)}
        <li>
          <button type="button" class="row" aria-current={r.slug === current || undefined} onclick={() => onpick(r, laps)}>
            <span class="name">{r.name}</span>
            <span class="mono len">{routeText(routeRide(r, laps))}</span>
            <span class="world">{r.world}{laps > 1 ? ` · ${laps} laps` : ''}{r.event_only ? ' · events only' : ''}{r.slug === current ? ' · on this ride' : lately ? ' · planned lately' : ''}</span>
            <span class="mono time">about {minutesText(routeMinutes(r, laps))}</span>
          </button>
        </li>
      {/each}
    </ul>
  {/if}
</div>

<style>
  .picker {
    display: grid;
    align-content: start;
    min-height: 70dvh; /* so the sheet, held at the bottom, keeps its height as routes drop out */
    gap: var(--space-2);
  }
  input[type='search'] {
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
    grid-template-columns: 1.5fr auto auto auto;
    border: var(--edge-w) solid var(--line-strong);
    border-radius: var(--radius-m);
    overflow: hidden;
  }
  .sorts label {
    display: flex;
    align-items: center;
    justify-content: center;
    min-height: 2.75rem;
    padding: 0 var(--space-2);
    white-space: nowrap;
    color: var(--text-muted);
    font-size: var(--size-small);
    font-weight: 600;
    cursor: pointer;
  }
  .sorts input {
    position: absolute;
    opacity: 0;
    pointer-events: none;
  }
  .sorts label + label {
    border-left: var(--edge-w) solid var(--line-strong);
  }
  .sorts label.on {
    background: var(--text);
    color: var(--bg);
  }
  .sorts label:has(:focus-visible),
  .row:focus-visible {
    outline: var(--focus-w) solid var(--focus);
    outline-offset: calc(var(--focus-w) * -1);
  }
  ul {
    max-height: 55dvh;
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
    overflow-wrap: anywhere; /* "WhatYumeziWe'reLost?" on a small phone */
  }
  .world,
  .time,
  .help {
    font-size: var(--size-label);
    color: var(--text-muted);
  }
  .len {
    font-size: var(--size-small);
  }
  .len,
  .time {
    text-align: right;
  }
</style>
