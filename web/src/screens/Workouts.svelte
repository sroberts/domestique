<script lang="ts">
  import Plus from '@lucide/svelte/icons/plus';
  import ActionBar from '../components/ActionBar.svelte';
  import SyncStatus from '../components/SyncStatus.svelte';
  import { getJSON, localDate } from '../lib/api';
  import { activeSession } from '../lib/db';
  import { relDay, time } from '../lib/format';
  import { link, router } from '../lib/router.svelte';
  import { fetchPlan, fetchTemplates, shapeText, startTemplate, type TemplateRow } from '../lib/templates';
  import { sizeOf, sizeText } from '../lib/workout.svelte';
  import type { LocalSession } from '../lib/types';

  const date = localDate();
  let rows = $state<TemplateRow[]>([]);
  let planId = $state<string | null>(null);
  let loading = $state(true);
  let stale = $state<number | null>(null);
  let failed = $state(false);
  let auth = $state(false);
  let active = $state<LocalSession | null>(null);
  let busy = $state<string | null>(null);
  let status = $state('');

  // A message left by the editor ("Saved Push.").
  try {
    const flash = sessionStorage.getItem('domestique:flash');
    if (flash) {
      status = flash;
      sessionStorage.removeItem('domestique:flash');
    }
  } catch {
    /* ignore */
  }

  $effect(() => {
    void load();
  });

  // Logging a finished workout from text needs Outpost's LLM.
  let aiOn = $state(false);
  $effect(() => {
    getJSON<{ ai?: boolean }>('/v1/me').then(
      (m) => (aiOn = !!m.ai),
      () => (aiOn = false),
    );
  });

  async function load() {
    active = (await activeSession()) ?? null;
    const [t, p] = await Promise.all([fetchTemplates(), fetchPlan(date)]);
    if (t.data) rows = t.data;
    planId = p.data?.template_id ?? null;
    stale = t.stale;
    failed = t.error;
    auth = t.auth;
    loading = false;
  }

  async function start(t: TemplateRow) {
    if (busy) return;
    busy = t.id;
    try {
      const s = await startTemplate(t);
      router.go(`/session/${s.id}`);
    } catch {
      status = `Couldn't start ${t.name}. Try again.`;
      busy = null;
    }
  }

  function lastDone(at: number | null): string {
    if (!at) return 'Not done yet';
    const d = relDay(at);
    return `Last done ${d === 'Today' || d === 'Yesterday' ? d.toLowerCase() : d}`;
  }

  // Today's plan gets its own section and the one primary Start; the rest
  // keep the server's order.
  let planRow = $derived(rows.find((r) => r.id === planId) ?? null);
  let others = $derived(rows.filter((r) => r.id !== planId));
</script>

<main class="page">
  <header class="top">
    <h1>Workouts</h1>
    <div class="top-end">
      <SyncStatus />
      <a class="btn new" href="/workouts/new" use:link><Plus size={20} aria-hidden="true" />New</a>
    </div>
  </header>

  {#if stale}
    <p class="notice">No connection. Showing workouts as of {time(stale)}. You can start one; editing needs the Mac Mini.</p>
  {:else if auth}
    <div class="notice">
      <p>Your Outpost sign-in has expired.</p>
      <button class="btn" onclick={() => location.reload()}>Sign in again</button>
    </div>
  {/if}

  {#if active}
    <div class="notice">
      <p>{active.name} is in progress. Finish it before starting another.</p>
    </div>
  {/if}

  <p class="status" role="status">{status}</p>

  {#if !loading && rows.length === 0}
    <section class="empty">
      {#if failed}
        <h2>No connection</h2>
        <p class="muted">Domestique can't reach the Mac Mini, and no workouts are saved on this device yet.</p>
        <button class="btn" onclick={() => load()}>Try again</button>
      {:else}
        <h2>No workouts yet</h2>
        <p class="muted">Make one here, or ask Claude to write one.</p>
      {/if}
    </section>
  {/if}

  {#snippet row(t: TemplateRow, hero: boolean)}
    {@const more = t.exercises.length - 3}
    {@const size = sizeOf(t.exercises)}
    {@const amrapText = size.cap ? `AMRAP ${size.cap} min` : 'AMRAP'}
    <li class="row" class:hero>
      <a
        class="open"
        href={`/workouts/${t.id}`}
        use:link
        aria-labelledby={`w-${t.id}`}
        aria-describedby={`w-${t.id}-meta w-${t.id}-lifts`}
      >
        <h3 class="name" id={`w-${t.id}`}>{t.name}</h3>
        {#if hero}
          <span class="figs" id={`w-${t.id}-meta`}>
            <!-- An AMRAP circuit has no set count: its rounds come on top, and
                 open-ended, the minutes are a floor; capped, it names its cap. -->
            <span
              >{#if size.sets || !size.amrap}<span class="num">{size.sets}</span> {size.sets === 1 ? 'set' : 'sets'}{/if}{size.amrap
                ? size.sets ? ` + ${amrapText}` : amrapText
                : ''}</span
            >
            <span>{size.open ? '' : 'about '}<span class="num">{size.minutes}{size.open ? '+' : ''}</span> min</span>
            <span class="mono shape">{shapeText(t.exercises)}</span>
          </span>
        {:else}
          <span class="meta mono" id={`w-${t.id}-meta`}
            >{sizeText(t.exercises)} · <span>{shapeText(t.exercises)}</span></span
          >
        {/if}
        <span class="lifts" id={`w-${t.id}-lifts`}
          >{lastDone(t.last_done_at)} · {t.exercises.slice(0, 3).map((e) => e.name).join(', ')}{more > 0 ? `, +${more} more` : ''}</span
        >
      </a>
      <!-- Today's plan starts from the bar on a phone, inline on wider screens. -->
      <button
        class="btn start"
        class:btn-primary={hero}
        onclick={() => start(t)}
        disabled={!!busy || !!active}
        aria-label={`Start ${t.name}`}
      >
        {busy === t.id ? 'Starting…' : 'Start'}
      </button>
    </li>
  {/snippet}

  {#if rows.length > 0}
    <section aria-labelledby="plan-h">
      <h2 id="plan-h" class="sec-h">Today's plan</h2>
      {#if planRow}
        <ul class="list">{@render row(planRow, true)}</ul>
      {:else}
        <p class="no-plan">Nothing planned today. Open a workout to make it today's plan.</p>
      {/if}
    </section>
    {#if others.length > 0}
      <section aria-labelledby="others-h">
        <h2 id="others-h" class="sec-h">{planRow ? 'Other workouts' : 'All workouts'}</h2>
        <ul class="list">
          {#each others as t (t.id)}{@render row(t, false)}{/each}
        </ul>
      </section>
    {/if}
  {/if}

  {#if aiOn}
    <p class="log-done">
      Lifted without the app? <a href="/workouts/log" use:link>Log a finished workout from text</a>
    </p>
  {/if}
</main>

{#if active}
  <ActionBar label="Session in progress">
    <a class="btn btn-primary" href={`/session/${active.id}`} use:link>Resume {active.name}</a>
  </ActionBar>
{:else if planRow}
  {@const p = planRow}
  <div class="phone-bar">
    <ActionBar label="Start today's plan">
      <button class="btn btn-primary" onclick={() => start(p)} disabled={!!busy}>
        {busy === p.id ? 'Starting…' : `Start ${p.name}`}
      </button>
    </ActionBar>
  </div>
{/if}


<style>
  .page {
    max-width: var(--page-list);
    margin: 0 auto;
    padding: calc(var(--safe-top) + var(--space-2)) var(--gutter) 0;
  }
  .top {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: var(--space-3);
    min-height: 2.75rem;
  }
  h1 {
    font-size: var(--size-heading);
  }
  .top-end {
    display: flex;
    align-items: center;
    gap: var(--space-3);
  }
  .new {
    gap: var(--space-1);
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
  .status {
    margin-top: var(--space-3);
    font-size: var(--size-small);
  }
  .status:empty {
    margin: 0;
  }
  .sec-h {
    margin-top: var(--space-5);
    padding-bottom: var(--space-2);
    font-size: var(--size-body);
    border-bottom: var(--edge-w) solid var(--line-strong);
  }
  .empty {
    display: grid;
    gap: var(--space-3);
    justify-items: start;
    margin-top: var(--space-6);
  }
  .empty h2 {
    font-size: var(--size-heading);
  }
  .list {
    list-style: none;
    margin: var(--space-4) 0 0;
    padding: 0;
    border-top: var(--edge-w) solid var(--line-strong);
  }
  .sec-h + .list {
    margin-top: 0;
    border-top: 0;
  }
  .row {
    display: grid;
    grid-template-columns: minmax(0, 1fr) auto;
    align-items: center;
    gap: var(--space-4);
    border-bottom: var(--rule-w) solid var(--line);
  }
  .open {
    display: grid;
    gap: 0.25rem;
    min-width: 0;
    padding: var(--space-3) 0;
    color: inherit;
    text-decoration: none;
  }
  .open:hover .name {
    text-decoration: underline;
    text-underline-offset: 3px;
  }
  .name {
    font-size: var(--size-lead);
    font-weight: 600;
    overflow-wrap: anywhere;
  }
  .meta {
    font-size: var(--size-label);
    color: var(--text-muted);
  }
  .meta > span {
    white-space: nowrap;
  }
  .lifts {
    font-size: var(--size-small);
    color: var(--text-muted);
    display: -webkit-box;
    -webkit-line-clamp: 2;
    line-clamp: 2;
    -webkit-box-orient: vertical;
    overflow: hidden;
  }
  /* A workout action: the 56px floor for sweaty hands. */
  .start {
    min-width: 5rem;
    min-height: 3.5rem;
  }
  .no-plan {
    padding: var(--space-3) 0;
    font-size: var(--size-small);
    color: var(--text-muted);
    border-bottom: var(--rule-w) solid var(--line);
  }
  /* Today's plan: the name and its numbers lead. */
  .hero .name {
    font-size: var(--size-heading);
  }
  .figs {
    display: flex;
    flex-wrap: wrap;
    align-items: baseline;
    gap: 0 var(--space-4);
    font-size: var(--size-small);
    color: var(--text-muted);
  }
  .figs .num {
    font-family: var(--font-num);
    font-size: var(--size-stat);
    font-weight: 600;
    line-height: 1.1;
    color: var(--text);
    font-variant-numeric: tabular-nums;
  }
  .figs .shape {
    font-size: var(--size-label);
  }
  /* On a phone today's plan starts from the bar in the thumb zone; wider,
     the bar would sit far from its row, so the row carries it. */
  .hero .start {
    display: none;
  }
  @media (min-width: 768px) {
    .phone-bar {
      display: none;
    }
    .hero .start {
      display: inline-flex;
      min-width: 8rem;
    }
  }
  .log-done {
    margin-top: var(--space-5);
    font-size: var(--size-small);
    color: var(--text-muted);
  }
  .log-done a {
    color: var(--text);
    font-weight: 600;
  }
</style>
