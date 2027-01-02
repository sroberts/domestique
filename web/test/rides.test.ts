// Run with `npm test` (Node's own test runner; Node strips the types).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { addDays, findRoutes, formToPlan, lapsFor, minutesText, recentRoutes, rideMeta, routeLine, routeMinutes, routeRide, spanLine, zoneText, type RideForm } from '../src/lib/rides.ts';
import type { ZwiftRoute } from '../src/lib/types.ts';

test('the ride reads as kind, length, intensity and target', () => {
  assert.equal(rideMeta({ kind: 'indoor', duration_min: 90, intensity: 'threshold', tss: 95 }), 'Indoor · 1 h 30 · Threshold · 95 TSS');
  assert.equal(rideMeta({ kind: 'outdoor', duration_min: 45, intensity: '', tss: 0 }), 'Outdoor · 45 min');
  assert.equal(rideMeta({ kind: 'outdoor', duration_min: 120, intensity: 'vo2', tss: 0 }, false), '2 h · VO2 max');
  assert.equal(minutesText(185), '3 h 05');
});

test('days count on across months and years', () => {
  assert.equal(addDays('2026-11-30', 1), '2026-12-01');
  assert.equal(addDays('2026-12-31', 1), '2027-01-01');
  assert.equal(addDays('2026-11-13', 13), '2026-11-26');
});

const form = (o: Partial<RideForm> = {}): RideForm => ({
  date: '2026-11-14', name: ' Zwift:  Jungle Circuit ', kind: 'indoor', minutes: '60', intensity: 'tempo', tss: '', notes: ' ', route: '', laps: '1', ...o,
});

test('the form becomes a plan', () => {
  assert.deepEqual(formToPlan(form(), '2026-11-13'), {
    date: '2026-11-14', name: 'Zwift: Jungle Circuit', kind: 'indoor', duration_min: 60, tss: 0, intensity: 'tempo', notes: '', route: '', laps: 0,
  });
  assert.equal((formToPlan(form({ tss: '70' }), '2026-11-13') as { tss: number }).tss, 70);
});

test('the form says what is wrong', () => {
  assert.match(formToPlan(form({ date: '2026-11-12' }), '2026-11-13') as string, /today or a day to come/);
  assert.match(formToPlan(form({ name: '  ' }), '2026-11-13') as string, /name/);
  assert.match(formToPlan(form({ minutes: '5' }), '2026-11-13') as string, /10 to 600/);
  assert.match(formToPlan(form({ minutes: '1.5' }), '2026-11-13') as string, /10 to 600/);
  assert.match(formToPlan(form({ tss: 'lots' }), '2026-11-13') as string, /TSS/);
});

test('a span of planned rides reads in words', () => {
  const s = { planned: 7, ridden: 6, as_planned: 4, harder: 1, easier: 0, short: 1, off_route: 0, unknown: 0 };
  assert.equal(spanLine(s), '4 of 7 planned rides ridden as planned; 1 harder, 1 cut short, 1 missed.');
  assert.equal(spanLine({ ...s, planned: 1, ridden: 1, as_planned: 1, harder: 0, short: 0 }), '1 of 1 planned ride ridden as planned.');
  assert.equal(spanLine({ ...s, as_planned: 3, off_route: 1 }), '3 of 7 planned rides ridden as planned; 1 harder, 1 cut short, 1 off the planned route, 1 missed.');
  assert.equal(spanLine({ ...s, planned: 0 }), '');
});

test('time in the planned zone reads in minutes', () => {
  assert.equal(zoneText({ zone: 4, zone_seconds: 2040 }), '34 min in zone 4.');
  assert.equal(zoneText({ zone: 2, zone_seconds: 5430 }), '1 h 31 in zone 2.');
  assert.equal(zoneText({}), '');
});

const route = (o: Partial<ZwiftRoute>): ZwiftRoute => ({
  slug: 'loop', name: 'Jungle Circuit', world: 'Watopia', lap_km: 7.862, lap_climb_m: 83, lead_in_km: 5.937, lead_in_climb_m: 17,
  loop: true, event_only: false, lead_in_min: 12, lap_min: 20, ...o,
});

test('a route counts its lead-in once, however many laps', () => {
  const r = routeRide(route({}), 3);
  assert.equal(r.distance_km, 29.5);
  assert.equal(r.climb_m, 266);
  assert.equal(routeMinutes(route({}), 3), 72);
  assert.equal(routeMinutes(route({ lead_in_min: 1, lap_min: 2 }), 1), 10);
});

test('the route line leaves out what the plan already says', () => {
  const route_info = routeRide(route({}), 3);
  assert.equal(routeLine({ name: 'Jungle Circuit in Watopia', laps: 3, route_info }), '3 laps · 29.5\u00a0km · 266\u00a0m\u00a0up');
  assert.equal(routeLine({ name: 'Tempo', laps: 1, route_info }), 'Jungle Circuit · 29.5\u00a0km · 266\u00a0m\u00a0up');
  assert.equal(routeLine({ name: 'Tempo' }), '');
  assert.equal(routeLine({ name: 'Tempo', laps: 3, route_info }, false), 'Jungle Circuit · 3 laps');
});

test('routes are found by name or world, and ordered', () => {
  const all = [route({ slug: 'a', name: 'Long Flat', lap_km: 40, lap_climb_m: 50 }), route({ slug: 'b', name: 'Short Climb', world: 'France', lap_km: 9, lap_climb_m: 700 })];
  const slugs = (...a: Parameters<typeof findRoutes>) => findRoutes(...a).map((o) => o.route.slug);
  assert.deepEqual(slugs(all, ' FRANCE climb ', 'name'), ['b']);
  assert.deepEqual(slugs(all, '', 'flat'), ['a', 'b']);
  assert.deepEqual(slugs(all, '', 'hilly'), ['b', 'a']);
  assert.deepEqual(slugs(all, 'nowhere', 'name'), []);
  const withEvent = [route({ slug: 'e', name: 'A Race', lap_climb_m: 0, event_only: true }), ...all];
  assert.deepEqual(slugs(withEvent, '', 'flat'), ['a', 'b', 'e'], 'events last');
  assert.deepEqual(slugs(all, '', 'name', 60, ['b', 'gone']), ['b', 'a'], 'planned lately first');
  assert.deepEqual(slugs(all, 'l', 'name', 60, ['b']), ['a', 'b'], 'but not in a search');
});

test('a search needs no accents, apostrophes or hyphens', () => {
  const r = [route({ slug: 'x', name: "Watopia's Champs-\u00c9lys\u00e9es" })];
  for (const q of ['champs elysees', 'Champs-\u00c9lys\u00e9es', 'watopia\u2019s', 'watopias']) assert.equal(findRoutes(r, q, 'name').length, 1, q);
});

test('routes fit a length by their laps', () => {
  const r = route({}); // 12 min, then 20 a lap
  assert.deepEqual([10, 60, 75, 900].map((m) => lapsFor(r, m)), [1, 2, 3, 20]);
  assert.equal(lapsFor(route({ loop: false }), 90), 1);
  const long = route({ slug: 'long', loop: false, lap_min: 100 });
  assert.deepEqual(findRoutes([long, r], '', 'fit', 75).map((o) => [o.route.slug, o.laps]), [['loop', 3], ['long', 1]]);
});

test('flat and hilly put routes near the length first, by climbing per km', () => {
  const near = route({ slug: 'near', loop: false, lap_min: 50, lap_climb_m: 300 });
  const nearFlat = route({ slug: 'nearflat', loop: false, lap_min: 45, lap_climb_m: 30 });
  const short = route({ slug: 'short', loop: false, lap_min: 2, lap_climb_m: 0 });
  const slugs = (k: 'flat' | 'hilly') => findRoutes([short, near, nearFlat], '', k, 60).map((o) => o.route.slug);
  assert.deepEqual(slugs('flat'), ['nearflat', 'near', 'short']);
  assert.deepEqual(slugs('hilly'), ['near', 'nearflat', 'short']);
});

test('recent routes are the last different ones planned', () => {
  const p = (date: string, route?: string) => ({ date, route });
  assert.deepEqual(recentRoutes([p('2026-11-01', 'a'), p('2026-11-03', 'b'), p('2026-11-05'), p('2026-11-04', 'a'), p('2026-10-01', 'c')], 2), ['a', 'b']);
});

test('the form keeps a route only for an indoor ride', () => {
  const p = (o: Partial<RideForm>) => formToPlan(form({ route: 'loop', laps: '3', ...o }), '2026-11-13') as { route: string; laps: number };
  assert.deepEqual([p({}).route, p({}).laps], ['loop', 3]);
  assert.deepEqual([p({ kind: 'outdoor' }).route, p({ kind: 'outdoor' }).laps], ['', 0]);
  assert.match(formToPlan(form({ route: 'loop', laps: '0' }), '2026-11-13') as string, /Laps/);
});
