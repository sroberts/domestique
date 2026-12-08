<script lang="ts">
  import Plus from '@lucide/svelte/icons/plus';
  import SyncStatus from '../components/SyncStatus.svelte';
  import { getJSON, localDate } from '../lib/api';
  import { activeSession } from '../lib/db';
  import { relDay, time } from '../lib/format';
  import { link, router } from '../lib/router.svelte';
  import { fetchPlan, fetchTemplates, setCount, shapeText, startTemplate, type TemplateRow } from '../lib/templates';
  import { estimateMinutes } from '../lib/workout.svelte';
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

  // Today's plan first, then the rest by name (the server's order).
  let sorted = $derived([...rows].sort((a, b) => Number(b.id === planId) - Number(a.id === planId)));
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
      <a class="btn" href={`/session/${active.id}`} use:link>Resume</a>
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

  <ul class="list">
    {#each sorted as t (t.id)}
      <li class="row">
        <a
          class="open"
          href={`/workouts/${t.id}`}
          use:link
          aria-labelledby={t.id === planId ? `w-${t.id} w-${t.id}-tag` : `w-${t.id}`}
          aria-describedby={`w-${t.id}-meta w-${t.id}-lifts`}
        >
          <h2 class="name" id={`w-${t.id}`}>{t.name}</h2>
          {#if t.id === planId}<span class="tag" id={`w-${t.id}-tag`}>Today's plan</span>{/if}
          <span class="meta mono" id={`w-${t.id}-meta`}>{shapeText(t.exercises)} · {setCount(t.exercises)} sets · about {estimateMinutes(t.exercises)} min</span>
          <span class="lifts" id={`w-${t.id}-lifts`}>{lastDone(t.last_done_at)} · {t.exercises.map((e) => e.name).join(', ')}</span>
        </a>
        <button class="btn start" onclick={() => start(t)} disabled={!!busy || !!active} aria-label={`Start ${t.name}`}>
          {busy === t.id ? 'Starting…' : 'Start'}
        </button>
      </li>
    {/each}
  </ul>

  {#if aiOn}
    <p class="log-done">
      Lifted without the app? <a href="/workouts/log" use:link>Log a finished workout from text</a>
    </p>
  {/if}
</main>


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
    min-height: 1.3em;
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
    margin: var(--space-2) 0 0;
    padding: 0;
    border-top: var(--edge-w) solid var(--line-strong);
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
  /* Plain words, not a pill: a fact about the row. */
  .tag {
    font-size: var(--size-small);
    font-weight: 600;
    color: var(--text);
  }
  .meta {
    font-size: var(--size-label);
    color: var(--text-muted);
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
  .start {
    min-width: 5rem;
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
