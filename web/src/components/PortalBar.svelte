<script lang="ts">
  // The way home to the Outpost portal, at the start of the page (spec §18,
  // "Linking back to the portal"). Only with a frame from the gateway: outside
  // Outpost there is no portal, and nothing is drawn. Who is signed in and
  // sign-out stay in Settings, where Domestique already shows them.
  import ChevronLeft from '@lucide/svelte/icons/chevron-left';
  import { frame } from '../lib/outpost.svelte';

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
    <a href={f.portal.url}>
      <ChevronLeft size={18} aria-hidden="true" />
      <span><span class="visually-hidden">Back to </span>{f.portal.name}</span>
    </a>
  </nav>
{/if}

<style>
  .portal {
    padding: env(safe-area-inset-top) var(--gutter) 0;
    border-bottom: var(--rule-w) solid var(--line);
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
