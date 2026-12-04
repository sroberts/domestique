<script lang="ts">
  // The way home to the Outpost portal, at the start of the page (spec §18,
  // "Linking back to the portal"). Only with a frame from the gateway: outside
  // Outpost there is no portal, and nothing is drawn. Who is signed in and
  // sign-out stay in Settings, where Domestique already shows them.
  import ChevronLeft from '@lucide/svelte/icons/chevron-left';
  import { frame } from '../lib/outpost.svelte';
  import { router } from '../lib/router.svelte';

  // The link lines up with the screen's own column: the same widths the
  // screens set (narrow or list on a phone, some widening to wide from
  // 900px), while the bar's rule runs the full width.
  const column: Record<string, string> = {
    today: 'narrow wide', summary: 'narrow wide',
    activities: 'list wide', activity: 'list wide', sleep: 'list wide', trends: 'list wide', workouts: 'list wide', workout: 'list wide',
    gear: 'list', log: 'list', settings: 'list',
  };
  let col = $derived(column[router.route.name] ?? 'narrow');

  frame.load();
  let f = $derived(frame.value);

  // The bar takes the safe area at the top, so the screen under it doesn't
  // (tokens.css, --safe-top).
  $effect(() => {
    const root = document.documentElement;
    root.toggleAttribute('data-portal-bar', !!f);
    return () => root.removeAttribute('data-portal-bar');
  });
</script>

{#if f}
  <nav class="portal" aria-label="Outpost">
    <div class="col" class:list={col.startsWith('list')} class:wide={col.endsWith('wide')}>
      <a href={f.portal.url}>
        <ChevronLeft size={18} aria-hidden="true" />
        <span><span class="visually-hidden">Back to </span>{f.portal.name}</span>
      </a>
    </div>
  </nav>
{/if}

<style>
  .portal {
    padding-top: env(safe-area-inset-top);
    border-bottom: var(--rule-w) solid var(--line);
  }
  .col {
    max-width: var(--page-narrow);
    margin: 0 auto;
    padding: 0 var(--gutter);
  }
  .col.list {
    max-width: var(--page-list);
  }
  @media (min-width: 900px) {
    .col.wide {
      max-width: var(--page-wide);
    }
  }
  a {
    display: inline-flex;
    align-items: center;
    gap: var(--space-1);
    min-height: var(--control-h);
    margin-left: calc(var(--space-1) * -1);
    padding: 0 var(--space-2) 0 var(--space-1);
    border-radius: var(--radius-m);
    color: var(--text-muted);
    font-size: var(--size-small);
    font-weight: 600;
    text-decoration: none;
    transition: color var(--dur-state) var(--ease-out);
  }
  a:hover {
    color: var(--text);
  }
</style>
