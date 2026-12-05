<script lang="ts">
  import CalendarDays from '@lucide/svelte/icons/calendar-days';
  import Dumbbell from '@lucide/svelte/icons/dumbbell';
  import List from '@lucide/svelte/icons/list';
  import TrendingUp from '@lucide/svelte/icons/trending-up';
  import Bike from '@lucide/svelte/icons/bike';
  import Settings from '@lucide/svelte/icons/settings-2';
  import { link, router } from '../lib/router.svelte';

  const tabs = [
    { href: '/', label: 'Today', icon: CalendarDays, match: ['today', 'sleep'] },
    { href: '/workouts', label: 'Workouts', icon: Dumbbell, match: ['workouts', 'workout'] },
    { href: '/activities', label: 'Activities', icon: List, match: ['activities', 'activity', 'summary'] },
    { href: '/trends', label: 'Trends', icon: TrendingUp, match: ['trends'] },
    { href: '/gear', label: 'Gear', icon: Bike, match: ['gear'] },
    { href: '/settings', label: 'Settings', icon: Settings, match: ['settings'] },
  ];
</script>

<nav class="tabbar" aria-label="Sections">
  <ul>
    {#each tabs as t (t.href)}
      {@const current = t.match.includes(router.route.name)}
      <li>
        <a href={t.href} use:link aria-current={current ? 'page' : undefined} class:current>
          <t.icon size={22} strokeWidth={current ? 2.25 : 1.75} aria-hidden="true" data-icon-fixed />
          <span>{t.label}</span>
        </a>
      </li>
    {/each}
  </ul>
</nav>

<style>
  .tabbar {
    position: fixed;
    inset: auto 0 0 0;
    z-index: var(--z-sticky);
    background: var(--bg);
    border-top: var(--rule-w) solid var(--line);
    padding-bottom: env(safe-area-inset-bottom);
  }
  ul {
    display: grid;
    grid-auto-flow: column;
    grid-auto-columns: minmax(0, 1fr);
    max-width: 35rem;
    margin: 0 auto;
    padding: 0;
    list-style: none;
  }
  a {
    display: grid;
    justify-items: center;
    align-content: center;
    gap: 0.125rem;
    height: var(--tabbar-h);
    color: var(--text-muted);
    text-decoration: none;
    font-size: var(--size-label);
    font-weight: 600;
    letter-spacing: 0.02em;
  }
  a.current {
    color: var(--text);
  }
  a:active {
    background: var(--band);
  }
  /* Under a theme the icons take its stroke (base.css); the current tab's
     stays a step heavier, as it is without one. */
  :global(:root[data-outpost]) a.current :global(svg) {
    stroke-width: calc(var(--op-icon-stroke, 1.75) * 9 / 7);
  }
  /* Six tabs on the narrowest phones: drop the tracking and a size step so
     "Workouts" and "Activities" don't run together. */
  @media (max-width: 374px) {
    a {
      font-size: 0.6875rem;
      letter-spacing: 0;
    }
  }
  /* An Outpost theme with a monospace face: "Activities" is ten full-width
     cells, so the labels scale with the screen to stay inside their tab. */
  :global(:root[data-outpost-mono]) a {
    font-size: clamp(0.5625rem, 2.6vw, var(--size-label));
    letter-spacing: 0;
  }
</style>
