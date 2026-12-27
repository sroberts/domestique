<script lang="ts">
  import { tick } from 'svelte';
  import Sun from '@lucide/svelte/icons/sun';
  import Moon from '@lucide/svelte/icons/moon';
  import ExportRange from '../components/ExportRange.svelte';
  import { AuthError, HTTPError, deleteJSON, getJSON, localDate, putJSON } from '../lib/api';
  import { fetchConnections } from '../lib/data';
  import { restSound, theme } from '../lib/device.svelte';
  import { frame } from '../lib/outpost.svelte';
  import { relDay, time } from '../lib/format';
  import type { GoalView, NotificationSettings, ProviderStatus } from '../lib/types';
  import { formRange, goalWhen } from '../lib/goal';
  import { NUDGES, type NudgeKey } from '../lib/nudges';
  import ProviderCredentials from '../components/ProviderCredentials.svelte';

  const params = new URLSearchParams(location.search);
  let flash = $state<{ ok: boolean; text: string } | null>(
    params.get('error')
      ? { ok: false, text: `${cap(params.get('provider') ?? '')} didn't connect: ${params.get('error')}` }
      : params.get('connected')
        ? { ok: true, text: `${cap(params.get('provider') ?? '')} connected. The first sync is running now.` }
        : null,
  );
  if (params.size) history.replaceState(null, '', '/settings');

  function cap(s: string) {
    return s.charAt(0).toUpperCase() + s.slice(1);
  }

  interface Me {
    gateway: boolean;
    user: { username: string; name: string; email: string } | null;
  }
  let me = $state<Me | null>(null);
  frame.load();
  async function loadMe() {
    try {
      me = await getJSON<Me>('/v1/me');
    } catch {
      /* offline */
    }
  }

  let providers = $state<ProviderStatus[]>([]);
  let soundOn = $state(restSound.on);
  let base = $state('');
  let offline = $state(false);

  async function loadConnections() {
    const r = await fetchConnections();
    if (r.data) {
      providers = r.data.providers;
      base = r.data.redirect_base;
    }
    offline = !!r.stale || r.error;
  }

  // Thresholds
  interface AthleteResp {
    current: { ftp: number; ftp_source: string; max_hr: number; max_hr_source: string; rest_hr: number };
    ftp_override: number | null;
    ftp_detected: number | null;
    max_hr_override: number | null;
    max_hr_detected: number | null;
    max_hr_whoop: number | null;
  }
  let ath = $state<AthleteResp | null>(null);
  let ftpInput = $state('');
  let hrInput = $state('');
  let savingAth = $state(false);
  let athMsg = $state('');

  async function loadAthlete() {
    try {
      ath = await getJSON<AthleteResp>('/v1/athlete');
      ftpInput = ath.ftp_override ? String(ath.ftp_override) : '';
      hrInput = ath.max_hr_override ? String(ath.max_hr_override) : '';
    } catch {
      /* offline: section shows a note */
    }
  }

  // Goal event: one date to be ready by, and the form wanted on the day.
  let goal = $state<GoalView | null>(null);
  let goalLoaded = $state(false);
  let goalForm = $state({ date: '', name: '', min: '5', max: '15' });
  let savingGoal = $state(false);
  let goalMsg = $state('');
  const goalToday = localDate();

  function fillGoal(g: GoalView | null) {
    goal = g;
    goalForm = g ? { date: g.date, name: g.name, min: String(g.form_min), max: String(g.form_max) } : { date: '', name: '', min: '5', max: '15' };
  }
  async function loadGoal() {
    try {
      fillGoal((await getJSON<{ goal: GoalView | null }>(`/v1/goal?today=${goalToday}`)).goal);
      goalLoaded = true;
    } catch {
      /* offline: section shows a note */
    }
  }
  async function saveGoal(e: SubmitEvent) {
    e.preventDefault();
    if (savingGoal) return;
    const min = Number(goalForm.min);
    const max = Number(goalForm.max);
    if (!goalForm.date || !goalForm.name.trim()) {
      goalMsg = 'Give the event a name and a day.';
      return;
    }
    if (!Number.isInteger(min) || !Number.isInteger(max) || min >= max) {
      goalMsg = 'Form wanted: two whole numbers, the first below the second.';
      return;
    }
    savingGoal = true;
    goalMsg = '';
    try {
      await putJSON(`/v1/goal?today=${goalToday}`, { date: goalForm.date, name: goalForm.name.trim(), form_min: min, form_max: max });
      await loadGoal();
      goalMsg = goal ? `Saved: ${goal.name}, ${goalWhen(goal.days_out)}. Today shows how the plan gets there.` : 'Saved.';
    } catch (err) {
      goalMsg = err instanceof AuthError ? 'Sign in again to save.' : err instanceof HTTPError ? `Couldn't save: ${err.message}` : "Couldn't save. Check the connection and try again.";
    } finally {
      savingGoal = false;
    }
  }
  async function clearGoal() {
    if (!goal || savingGoal) return;
    savingGoal = true;
    try {
      await deleteJSON('/v1/goal');
      const was = goal.name;
      fillGoal(null);
      goalMsg = `${was} is no longer the goal.`;
    } catch {
      goalMsg = "Couldn't remove it. Check the connection and try again.";
    } finally {
      savingGoal = false;
    }
  }

  // Wake times, by weekday: the bedtime counts back from these. Blank is
  // the usual from recent nights.
  const WAKE_DAYS = [
    ['mon', 'Monday'],
    ['tue', 'Tuesday'],
    ['wed', 'Wednesday'],
    ['thu', 'Thursday'],
    ['fri', 'Friday'],
    ['sat', 'Saturday'],
    ['sun', 'Sunday'],
  ] as const;
  let wake = $state<Record<string, string> | null>(null);
  // What the bedtime falls back to for each day left blank: the usual wake
  // on that kind of morning over the last two weeks.
  let usualWake = $state<Record<string, string>>({});
  let savingWake = $state(false);
  let wakeMsg = $state('');
  // A problem with one day's time, shown under that day's field.
  let wakeErr = $state<Record<string, string>>({});
  // The window wake times must fall in, written the way the time fields
  // show times on this device (3:00 AM or 03:00), so the two agree.
  const clockFmt = new Intl.DateTimeFormat(undefined, { hour: 'numeric', minute: '2-digit' });
  const WAKE_FROM = clockFmt.format(new Date(2000, 0, 1, 3, 0));
  const WAKE_TO = clockFmt.format(new Date(2000, 0, 1, 12, 59));
  // A time kept on one line in the narrow error under a field.
  const nb = (t: string) => t.replace(/\s/g, '\u00a0');
  /** "06:40" written the way this device's time fields show times. */
  const clockOn = (t: string) => {
    const [h, m] = t.split(':').map(Number) as [number, number];
    return clockFmt.format(new Date(2000, 0, 1, h, m));
  };
  /** What's wrong with a day's field, or '' when it's fine (blank is fine). */
  function wakeProblem(input: HTMLInputElement): string {
    if (input.validity.badInput) return 'Unfinished. Finish it or delete it.';
    const t = input.value;
    if (!t) return '';
    // Say which way it's out: on a 12-hour clock, "too late" is usually PM.
    if (!/^\d\d:\d\d$/.test(t) || t > '12:59') return `Too late: wake by ${nb(WAKE_TO)}.`;
    if (t < '03:00') return `Too early: from ${nb(WAKE_FROM)}.`;
    return '';
  }
  const notSaved = (n: number) => (n === 1 ? 'Not saved: 1 day needs fixing.' : `Not saved: ${n} days need fixing.`);
  /** Re-check a day being edited. Problems are only reported on Save
   * (reporting on blur moved Save under the pointer mid-click); here one
   * that's been put right goes at once, even when deleting a half-typed
   * time fires no input event. The count by Save follows. */
  function recheck(input: HTMLInputElement, k: string) {
    if (wakeErr[k] && !wakeProblem(input)) delete wakeErr[k];
    const n = Object.keys(wakeErr).length;
    wakeMsg = n ? notSaved(n) : '';
  }
  async function loadWake() {
    try {
      const r = await getJSON<{ wake_times: Record<string, string>; usual?: Record<string, string> }>('/v1/wake-times');
      wake = r.wake_times;
      usualWake = r.usual ?? {};
    } catch {
      /* offline: section shows a note */
    }
  }
  async function saveWake(e: SubmitEvent) {
    e.preventDefault();
    wakeMsg = '';
    // Checked here, field by field, rather than by the browser's bubble,
    // so every bad day says so under its own field and the rest are kept.
    const inputs = [...(e.currentTarget as HTMLFormElement).querySelectorAll<HTMLInputElement>('input[data-day]')];
    const errs: Record<string, string> = {};
    for (const i of inputs) {
      const p = wakeProblem(i);
      if (p) errs[i.dataset.day!] = p;
    }
    wakeErr = errs;
    const first = inputs.find((i) => errs[i.dataset.day!]);
    if (first) {
      wakeMsg = notSaved(Object.keys(errs).length);
      await tick(); // mark the field invalid before focus lands on it
      first.focus();
      return;
    }
    savingWake = true;
    try {
      await putJSON('/v1/wake-times', { wake_times: $state.snapshot(wake) });
      await loadWake();
      wakeMsg = 'Saved.';
    } catch (err) {
      // The server names the day it refused ("mon: …"): show it under that day.
      const day = err instanceof HTTPError && err.status === 400 ? (err.message.split(':')[0] ?? '') : '';
      const bad = inputs.find((i) => i.dataset.day === day);
      if (bad) {
        // It passed the check above, so the reason isn't one we know of.
        wakeErr = { [day]: 'Not accepted. Try another time, or delete it.' };
        wakeMsg = notSaved(1);
        await tick();
        bad.focus();
      } else {
        wakeMsg = err instanceof AuthError ? 'Sign in again to save.' : `Couldn't save: ${(err as Error).message}`;
      }
    } finally {
      savingWake = false;
    }
  }

  async function saveAthlete(e: SubmitEvent) {
    e.preventDefault();
    savingAth = true;
    athMsg = '';
    try {
      await putJSON('/v1/athlete', { ftp_override: Number(ftpInput) || 0, max_hr_override: Number(hrInput) || 0 });
      await loadAthlete();
      athMsg = 'Saved. Every activity has been rescored.';
    } catch (err) {
      athMsg = err instanceof AuthError ? 'Sign in again to save.' : `Couldn't save: ${(err as Error).message}`;
    } finally {
      savingAth = false;
    }
  }

  // Imports
  interface Job {
    id: string;
    name: string;
    state: 'running' | 'done' | 'failed';
    progress: { Total: number; Done: number; Imported: number; Merged: number; Duplicates: number; Failed: number };
    error?: string;
  }
  let jobs = $state<Job[]>([]);
  let uploading = $state(false);
  let uploadMsg = $state('');
  let poll: ReturnType<typeof setInterval> | null = null;

  async function loadJobs() {
    try {
      jobs = (await getJSON<{ jobs: Job[] }>('/v1/imports')).jobs;
      if (!jobs.some((j) => j.state === 'running') && poll) {
        clearInterval(poll);
        poll = null;
      }
    } catch {
      /* ignore */
    }
  }

  async function upload(e: Event) {
    const input = e.currentTarget as HTMLInputElement;
    const files = input.files;
    if (!files?.length) return;
    uploading = true;
    uploadMsg = '';
    const form = new FormData();
    for (const f of files) form.append('file', f, f.name);
    try {
      const res = await fetch('/v1/imports', { method: 'POST', body: form, credentials: 'same-origin' });
      if (res.status === 401) throw new AuthError();
      const body = (await res.json()) as { results?: { file: string; error?: string; result?: { duplicate: boolean; merged: boolean } }[]; error?: string };
      if (!res.ok) throw new Error(body.error ?? `HTTP ${res.status}`);
      const r = body.results ?? [];
      const bad = r.filter((x) => x.error);
      const fresh = r.filter((x) => x.result && !x.result.duplicate);
      const zips = r.filter((x) => !x.result && !x.error);
      uploadMsg = [
        fresh.length ? `${fresh.length} imported` : '',
        r.filter((x) => x.result?.duplicate).length ? `${r.filter((x) => x.result?.duplicate).length} already here` : '',
        zips.length ? 'Strava archive importing in the background' : '',
        bad.length ? `${bad.length} couldn't be read (${bad.map((b) => b.file).join(', ')})` : '',
      ].filter(Boolean).join(' · ');
      await loadJobs();
      if (zips.length && !poll) poll = setInterval(loadJobs, 2000);
    } catch (err) {
      uploadMsg = err instanceof AuthError ? 'Sign in again to upload.' : `Upload failed: ${(err as Error).message}`;
    } finally {
      uploading = false;
      input.value = '';
    }
  }

  async function syncNow(p: string) {
    await fetch(`/v1/connections/${p}/sync`, { method: 'POST', credentials: 'same-origin' });
    setTimeout(loadConnections, 1500);
  }

  async function disconnect(p: string) {
    if (!confirm(`Disconnect ${cap(p)}? Data already imported stays.`)) return;
    await fetch(`/v1/oauth/${p}`, { method: 'DELETE', credentials: 'same-origin' });
    await loadConnections();
  }

  // Phone nudges, through Outpost's push service.
  let nudges = $state<NotificationSettings | null>(null);
  let nudgeMsg = $state('');
  let savingNudges = $state(false);
  async function loadNudges() {
    try {
      nudges = await getJSON<NotificationSettings>('/v1/notifications');
    } catch {
      nudges = null;
    }
  }
  async function saveNudges() {
    if (!nudges) return;
    savingNudges = true;
    nudgeMsg = '';
    try {
      const { available: _, ...body } = $state.snapshot(nudges);
      await putJSON('/v1/notifications', body);
      await loadNudges();
      nudgeMsg = 'Saved.';
    } catch (err) {
      nudgeMsg = err instanceof AuthError ? 'Sign in again to save.' : `Couldn't save: ${(err as Error).message}`;
      await loadNudges();
    } finally {
      savingNudges = false;
    }
  }
  function toggleNudge(k: NudgeKey) {
    if (!nudges) return;
    nudges[k] = !nudges[k];
    void saveNudges();
  }

  $effect(() => {
    void loadMe();
    void loadNudges();
    void loadConnections();
    void loadAthlete();
    void loadGoal();
    void loadWake();
    void loadJobs();
    return () => poll && clearInterval(poll);
  });

  const blurb: Record<string, string> = {
    whoop: 'Recovery, HRV, resting heart rate, sleep, workout strain and max heart rate. Checked every 30 minutes.',
    wahoo: 'The original FIT file of every ride from your ELEMNT: power, heart rate, cadence, GPS. Checked every 15 minutes.',
  };
  let hrURL = $derived(`${base || location.origin}/v1/hr`);
</script>

<main class="page">
  <header class="top"><h1>Settings</h1></header>

  {#if flash}
    <p class="flash" class:bad={!flash.ok} role="status">{flash.text}</p>
  {/if}

  {#if me}
    <section class="block account" aria-labelledby="acct-h">
      <h2 id="acct-h" class="visually-hidden">Account</h2>
      {#if me.gateway && me.user}
        <p>Signed in to Outpost as <strong>{me.user.name || me.user.username}</strong>{#if me.user.email}<span class="muted"> · {me.user.email}</span>{/if}</p>
        <!-- Outpost owns sign-in: a same-origin POST to its own path ends the
             whole Outpost login, not only Domestique's. The frame says where;
             before it has loaded, the path Outpost has always used. -->
        <form method="post" action={frame.value?.signOut?.url ?? '/.outpost/logout'}>
          <button class="btn" type="submit">Sign out of Outpost</button>
        </form>
      {:else if !me.gateway}
        <p class="warn small" role="note"><strong>No sign-in in front of Domestique.</strong> Anyone who can reach this address can use it. Run it under Outpost with the login gateway on.</p>
      {/if}
    </section>
  {/if}

  <section class="block" aria-labelledby="thr-h">
    <h2 id="thr-h">Thresholds</h2>
    {#if ath}
      <form class="thr" onsubmit={saveAthlete}>
        <label>
          <span class="label">FTP</span>
          <span class="field">
            <input class="mono" inputmode="numeric" pattern="[0-9]*" placeholder={ath.ftp_detected ? `Auto · ${ath.ftp_detected}` : 'Auto'} bind:value={ftpInput} aria-describedby="ftp-help" />
            <span class="unit">W</span>
          </span>
          <span id="ftp-help" class="muted small">
            {ath.ftp_detected ? `Detected ${ath.ftp_detected} W from your best 20 minutes.` : 'Detected once you ride with power.'} Leave blank to keep detecting.
          </span>
        </label>
        <label>
          <span class="label">Max heart rate</span>
          <span class="field">
            <input class="mono" inputmode="numeric" pattern="[0-9]*" placeholder={`Auto · ${ath.max_hr_whoop ?? ath.max_hr_detected ?? 190}`} bind:value={hrInput} aria-describedby="hr-help" />
            <span class="unit">bpm</span>
          </span>
          <span id="hr-help" class="muted small">
            {ath.max_hr_whoop ? `Whoop says ${ath.max_hr_whoop}.` : ath.max_hr_detected ? `Highest seen: ${ath.max_hr_detected}.` : ''} Zones and heart-rate load use this.
          </span>
        </label>
        <div class="thr-act">
          <button class="btn" type="submit" disabled={savingAth}>{savingAth ? 'Rescoring…' : 'Save'}</button>
          {#if athMsg}<span class="small" role="status">{athMsg}</span>{/if}
        </div>
      </form>
    {:else}
      <p class="muted small">Needs a connection to the Mac Mini.</p>
    {/if}
  </section>

  <section class="block" aria-labelledby="goal-h">
    <h2 id="goal-h">Goal event</h2>
    <p class="muted small">The day to be ready for. The plan's rides and lifts are run forward to it, and inside two weeks Today's call turns to the taper.</p>
    {#if goalLoaded}
      <form class="thr" onsubmit={saveGoal} novalidate>
        <label>
          <span class="label">Event</span>
          <span class="field"><input class="goal-name" maxlength="80" placeholder="Spring gran fondo" bind:value={goalForm.name} /></span>
        </label>
        <label>
          <span class="label">Day</span>
          <span class="field"><input class="mono goal-date" type="date" min={goalToday} bind:value={goalForm.date} /></span>
        </label>
        <div class="goal-form" role="group" aria-labelledby="goal-form-l" aria-describedby="goal-form-help">
          <span id="goal-form-l" class="label">Form wanted on the day</span>
          <span class="field">
            <input class="mono" inputmode="numeric" aria-label="Lowest form" bind:value={goalForm.min} />
            <span class="unit">to</span>
            <input class="mono" inputmode="numeric" aria-label="Highest form" bind:value={goalForm.max} />
          </span>
          <span id="goal-form-help" class="muted small">Form is fitness minus fatigue (TSB). +5 to +15 is fresh without losing fitness; a long event can start lower.</span>
        </div>
        <div class="thr-act">
          <button class="btn" type="submit" disabled={savingGoal}>{savingGoal ? 'Saving…' : 'Save'}</button>
          {#if goal}<button class="btn" type="button" onclick={clearGoal} disabled={savingGoal}>Remove</button>{/if}
          {#if goalMsg}<span class="small" role="status">{goalMsg}</span>{/if}
        </div>
        {#if goal && goal.on_the_day && !goalMsg}
          <p class="muted small">{goal.lines[0] ?? `Wanted: ${formRange(goal)}.`}</p>
        {/if}
      </form>
    {:else}
      <p class="muted small">Needs a connection to the Mac Mini.</p>
    {/if}
  </section>

  <section class="block" aria-labelledby="wake-h">
    <h2 id="wake-h">Wake times</h2>
    <p class="muted small">Today's bedtime counts back from when you get up: Monday is the morning you wake on Monday. Set a time between {WAKE_FROM} and {WAKE_TO}, or leave a day blank to use your usual from recent nights.</p>
    {#if wake}
      <form class="thr wake" onsubmit={saveWake} novalidate>
        {#each WAKE_DAYS as [k, name] (k)}
          {@const usual = !wake[k] && usualWake[k] ? clockOn(usualWake[k]) : ''}
          <div class="day">
            <label>
              <span class="label">{name}</span>
              <span class="field"><input class="mono" type="time" min="03:00" max="12:59" data-day={k} bind:value={wake[k]}
                aria-invalid={wakeErr[k] ? 'true' : undefined} aria-describedby={wakeErr[k] ? `wake-err-${k}` : usual ? `wake-usual-${k}` : undefined}
                oninput={(e) => recheck(e.currentTarget, k)}
                onkeyup={(e) => recheck(e.currentTarget, k)} /></span>
            </label>
            {#if wakeErr[k]}<p class="small err" id={`wake-err-${k}`} role="alert">{wakeErr[k]}</p>
            {:else if usual}<p class="small usual" id={`wake-usual-${k}`}>Usual {usual}</p>{/if}
          </div>
        {/each}
        <div class="thr-act">
          <button class="btn" type="submit" disabled={savingWake}>{savingWake ? 'Saving…' : 'Save wake times'}</button>
          {#if wakeMsg}<span class="small" role="status">{wakeMsg}</span>{/if}
        </div>
      </form>
    {:else}
      <p class="muted small">Needs a connection to the Mac Mini.</p>
    {/if}
  </section>

  <section class="block" aria-labelledby="nudge-h">
    <h2 id="nudge-h">Phone notifications</h2>
    {#if !nudges}
      <p class="muted small">Needs a connection to the Mac Mini.</p>
    {:else if !nudges.available}
      <p class="muted small">Notifications go through Outpost, which sends them only with its login gateway on and push set up. Once it is, they can be turned on here.</p>
    {:else}
      <p class="muted small">Each is off until you turn it on, and goes at most once a day. Turn notifications on for this device, and allow Domestique, on your Outpost account page.</p>
      {#each NUDGES as n (n.key)}
        <div class="pref">
          <button class="btn" role="switch" aria-checked={nudges[n.key]} aria-describedby={`nudge-${n.key}`} disabled={savingNudges} onclick={() => toggleNudge(n.key)}>
            {n.label} <span class="sw-state" class:on={nudges[n.key]} aria-hidden="true">{nudges[n.key] ? 'On' : 'Off'}</span>
          </button>
          <p id={`nudge-${n.key}`} class="muted small">{n.note}</p>
          {#if n.key === 'evening' && nudges.evening}
            <label class="nudge-at">
              <span class="label">Send at</span>
              <input class="mono" type="time" min="18:00" max="23:59" bind:value={nudges.evening_at} onchange={() => saveNudges()} />
            </label>
          {/if}
        </div>
      {/each}
      {#if nudgeMsg}<p class="small" role="status">{nudgeMsg}</p>{/if}
    {/if}
  </section>

  <section class="block" aria-labelledby="conn-h">
    <h2 id="conn-h">Connections</h2>
    {#if offline}<p class="muted small">No connection to the Mac Mini, so this may be out of date.</p>{/if}
    <ul class="list">
      {#each providers as p (p.provider)}
        <li class="conn">
          <div class="conn-main">
            <p class="conn-name">
              {cap(p.provider)}
              {#if p.connected}<span class="conn-state on">Connected</span>{:else if p.configured}<span class="conn-state">Not connected</span>{:else}<span class="conn-state">Not set up</span>{/if}
            </p>
            <p class="muted small">{blurb[p.provider]}</p>
            {#if p.connected}
              <p class="mono small muted">
                {p.syncing ? 'Syncing now…' : p.last_sync ? `Last synced ${relDay(p.last_sync)} ${time(p.last_sync)}` : 'Waiting for first sync'}
              </p>
              <p class="small muted">
                {p.last_webhook
                  ? `Webhooks on: last update pushed ${relDay(p.last_webhook)} ${time(p.last_webhook)}.`
                  : `No webhooks yet, so new data arrives by checking every ${p.provider === 'whoop' ? 30 : 15} minutes.`}
              </p>
            {/if}
            {#if p.last_error}<p class="mono small err">{p.last_error}</p>{/if}
          </div>
          {#if p.connected || p.configured}
          <div class="conn-act">
            {#if p.connected}
              <button class="btn" onclick={() => syncNow(p.provider)} disabled={p.syncing}>Sync now</button>
              <button class="btn btn-quiet" onclick={() => disconnect(p.provider)}>Disconnect</button>
            {:else if p.configured}
              <!-- A full navigation: the provider's sign-in page, then back here. -->
              <a class="btn btn-connect" href={`/v1/oauth/${p.provider}/start`}>Connect {cap(p.provider)}</a>
            {/if}
          </div>
          {/if}
          <ProviderCredentials {p} {base} onchange={loadConnections} />
        </li>
      {/each}
    </ul>
  </section>

  <section class="block" aria-labelledby="imp-h">
    <h2 id="imp-h">Import</h2>
    <p class="muted small">
      FIT, GPX or TCX files, or your whole Strava archive (the zip from Strava's "Download your account"). Duplicates are
      recognised and merged, so importing twice is harmless.
    </p>
    <label class="btn file">
      <input type="file" multiple accept=".fit,.gpx,.tcx,.gz,.zip" onchange={upload} disabled={uploading} />
      {uploading ? 'Uploading…' : 'Choose files'}
    </label>
    {#if uploadMsg}<p class="small" role="status">{uploadMsg}</p>{/if}
    {#each jobs as j (j.id)}
      <div class="job">
        <p class="small"><strong>{j.name}</strong> · {j.state === 'running' ? 'importing' : j.state}</p>
        {#if j.progress.Total}
          <div class="meter" role="progressbar" aria-valuemin={0} aria-valuemax={j.progress.Total} aria-valuenow={j.progress.Done}>
            <span style:transform={`scaleX(${j.progress.Done / j.progress.Total})`}></span>
          </div>
          <p class="mono small muted">
            {j.progress.Done} of {j.progress.Total} · {j.progress.Imported} new · {j.progress.Merged} merged · {j.progress.Duplicates} already here{j.progress.Failed ? ` · ${j.progress.Failed} unreadable` : ''}
          </p>
        {/if}
        {#if j.error}<p class="mono small err">{j.error}</p>{/if}
      </div>
    {/each}
    <p class="muted small">
      Large archives import faster from the Mac Mini itself:
      <code class="mono">domestique import ~/Downloads/export_*.zip</code>. Folders of FIT files (Wahoo's Dropbox folder,
      Zwift's Activities folder) are watched when listed in <code class="mono">DOMESTIQUE_WATCH_DIRS</code>.
    </p>
  </section>

  <section class="block" aria-labelledby="exp-h">
    <h2 id="exp-h">Export</h2>
    <p class="muted small">Everything in standard formats, for Strava, Garmin Connect, intervals.icu or a spreadsheet.</p>
    <ExportRange />
  </section>

  <section class="block" aria-labelledby="hr-h2">
    <h2 id="hr-h2">Heart rate for lifting</h2>
    <p class="small">
      Whoop's API gives workout summaries but not second-by-second heart rate, which per-set analysis needs. If Whoop's
      Apple Health integration is on (Whoop app → Settings → Integrations → Apple Health, with heart rate allowed), an iOS
      Shortcut can forward the samples after each session:
    </p>
    <details class="setup">
      <summary>Set up the Apple Health shortcut</summary>
    <ol class="steps small">
      <li>Shortcuts → new shortcut → <strong>Find Health Samples</strong>: Heart Rate, start date in the last 3 hours.</li>
      <li><strong>Get Contents of URL</strong>: <code class="mono">{hrURL}</code>, method POST, JSON body
        <code class="mono">{'{"source":"health","samples":[{"t":<Start Date>,"bpm":<Value>}…]}'}</code>, with an
        <code class="mono">Authorization: Bearer opat_…</code> header from <code class="mono">outpost token create</code>.</li>
      <li>Add it as a Personal Automation when a Whoop workout ends, or run it from the session summary.</li>
    </ol>
    </details>
    <p class="muted small">A chest strap recorded by the Wahoo app or head unit works too: import its file and the sets pick up its heart rate.</p>
  </section>

  <section class="block" aria-labelledby="app-h">
    <h2 id="app-h">Preferences</h2>
    <div class="pref">
      <button class="btn" role="switch" aria-checked={soundOn} aria-describedby="chime-note" onclick={() => { soundOn = !soundOn; restSound.set(soundOn); }}>
        Rest timer chime <span class="sw-state" class:on={soundOn} aria-hidden="true">{soundOn ? 'On' : 'Off'}</span>
      </button>
      <p id="chime-note" class="muted small">Plays when rest is over. iPhones can't vibrate from a web app, so this is the cue that reaches a phone on the bench.</p>
    </div>
    <div class="pref">
      {#if theme.outpost}
        {#if theme.outpostMode === 'auto'}
          <p class="muted small">Light or dark follows this device, as your Outpost's theme is set to. Whoever runs your Outpost can change its theme there.</p>
        {:else}
          <p class="muted small">Your Outpost's theme is fixed to {theme.outpostMode}. Whoever runs your Outpost can change it there.</p>
        {/if}
      {:else}
        <button class="btn" onclick={() => theme.toggle()}>
          {#if theme.value === 'dark'}<Sun size={18} aria-hidden="true" /> Use light theme{:else}<Moon size={18} aria-hidden="true" /> Use dark theme{/if}
        </button>
      {/if}
    </div>
  </section>
</main>

<style>
  .page {
    max-width: var(--page-list);
    margin: 0 auto;
    padding: calc(var(--safe-top) + var(--space-2)) var(--gutter) 0;
  }
  .top {
    min-height: 2.75rem;
    display: flex;
    align-items: center;
  }
  h1 {
    font-size: var(--size-heading);
  }
  h2 {
    font-size: var(--size-lead);
    margin-bottom: var(--space-2);
  }
  .small {
    font-size: var(--size-small);
    margin-top: var(--space-2);
  }
  .err {
    color: var(--danger-ink);
  }
  code {
    font-size: 0.875em;
    overflow-wrap: anywhere;
  }
  /* A notice like any other: the words carry the warning, not zone colour. */
  .warn {
    padding: var(--space-3) var(--space-4);
    border: var(--edge-w) solid var(--line-strong);
    border-radius: var(--radius-m);
  }
  .flash {
    margin-top: var(--space-3);
    padding: var(--space-3) var(--space-4);
    border: var(--edge-w) solid var(--op-ok, var(--zone-3));
    border-radius: var(--radius-m);
    font-size: var(--size-small);
  }
  .flash.bad {
    border-color: var(--danger);
  }
  .block {
    margin-top: var(--space-6);
    padding-top: var(--space-5);
    border-top: var(--rule-w) solid var(--line);
  }
  .block:first-of-type {
    border-top: 0;
  }
  .account {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: var(--space-3);
    margin-top: var(--space-4);
    padding-top: 0;
    border-top: 0;
  }
  .account + .block {
    border-top: var(--rule-w) solid var(--line);
  }
  .list {
    list-style: none;
    margin: var(--space-2) 0 0;
    padding: 0;
  }
  .conn {
    display: grid;
    gap: var(--space-3);
    padding: var(--space-4) 0;
    border-bottom: var(--rule-w) solid var(--line);
  }
  .conn:last-child {
    border-bottom: 0; /* the next section's rule is the divider */
  }
  .conn-name {
    display: flex;
    align-items: center;
    gap: var(--space-2);
    font-weight: 700;
  }
  /* Plain words until connected; connected is a solid tag, the one state
     worth spotting down the list. */
  .conn-state {
    font-size: var(--size-label);
    font-weight: 600;
    color: var(--text-muted);
  }
  .conn-state.on {
    padding: 0 0.375rem;
    border-radius: var(--radius-s);
    background: var(--text);
    color: var(--bg);
  }
  .conn-act {
    display: flex;
    flex-wrap: wrap;
    gap: var(--space-2);
  }
  /* Several providers can need connecting at once, so this is a plain
     button: signal is for the single action on screen (Tape Rule). */
  .btn-connect {
    min-height: var(--tap-min);
  }
  .file {
    position: relative;
    margin-top: var(--space-3);
    min-height: var(--tap-min);
  }
  .file input {
    position: absolute;
    inset: 0;
    opacity: 0;
    cursor: pointer;
  }
  .job {
    margin-top: var(--space-3);
  }
  .meter {
    height: 0.5rem;
    margin-top: var(--space-2);
    background: var(--line);
    border-radius: 4px;
    overflow: hidden;
  }
  .meter span {
    display: block;
    height: 100%;
    background: var(--text);
    transform-origin: left center;
    transition: transform 300ms linear;
  }
  .thr {
    display: grid;
    gap: var(--space-4);
    margin-top: var(--space-3);
  }
  .thr label {
    display: grid;
    gap: var(--space-1);
  }
  .field {
    display: flex;
    align-items: center;
    gap: var(--space-2);
  }
  .field input {
    width: 9rem;
    min-height: var(--control-h);
    padding: 0 var(--space-3);
    border: var(--edge-w) solid var(--line-strong);
    border-radius: var(--radius-m);
    background: var(--surface);
    color: var(--text);
    font-size: var(--size-lead);
  }
  .field input::placeholder {
    color: var(--text-muted);
  }
  .unit {
    color: var(--text-muted);
    font-size: var(--size-small);
  }
  .wake {
    grid-template-columns: repeat(2, minmax(0, 11rem));
    gap: var(--space-3) var(--space-4);
  }
  .wake .field,
  .wake .field input {
    width: 100%;
  }
  /* Two pixels of red, so it still reads as wrong inside the focus ring. */
  .wake .field input[aria-invalid='true'] {
    border-color: var(--danger-ink);
    box-shadow: inset 0 0 0 1px var(--danger-ink);
  }
  .wake .usual {
    margin-top: var(--space-1);
    color: var(--text-muted);
  }
  .wake .err {
    margin-top: var(--space-1);
  }
  .wake .thr-act {
    grid-column: 1 / -1;
  }
  .field .goal-name {
    width: min(100%, 20rem);
  }
  .field .goal-date {
    width: 11rem;
  }
  .goal-form {
    display: grid;
    gap: var(--space-1);
  }
  .goal-form .field input {
    width: 5rem;
  }
  .thr-act {
    display: flex;
    align-items: center;
    gap: var(--space-3);
  }
  .thr-act .btn {
    flex-shrink: 0; /* a long status wraps, not the button */
  }
  .setup {
    margin-top: var(--space-2);
    font-size: var(--size-small);
  }
  .setup summary {
    /* list-item keeps the disclosure triangle; padding keeps a 44px target */
    display: list-item;
    padding: 0.7rem 0;
    font-weight: 600;
    cursor: pointer;
  }
  .pref {
    display: grid;
    justify-items: start;
    gap: var(--space-2);
    margin-top: var(--space-3);
  }
  .nudge-at {
    display: flex;
    align-items: center;
    gap: var(--space-2);
  }
  .sw-state {
    margin-left: var(--space-2);
    padding: 0 var(--space-2);
    border-radius: var(--radius-s);
    font-size: var(--size-label);
    font-weight: 700;
    background: var(--line);
    color: var(--text-muted);
  }
  .sw-state.on {
    background: var(--text);
    color: var(--bg);
  }
  .steps {
    padding-left: 1.25rem;
    display: grid;
    gap: var(--space-2);
  }
</style>
