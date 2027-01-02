// Planned rides: the words and numbers Today and the plan sheet show. No
// imports, so Node's test runner can load it.
import type { PlanCheck, PlanSpan, RideIntensity, RidePlan, RouteInfo, ZwiftRoute } from './types';

export const INTENSITIES: { k: RideIntensity; label: string; hint: string }[] = [
  { k: 'recovery', label: 'Recovery', hint: 'Zone 1, spin the legs' },
  { k: 'endurance', label: 'Endurance', hint: 'Zone 2, all day pace' },
  { k: 'tempo', label: 'Tempo', hint: 'Zone 3, or sweet spot' },
  { k: 'threshold', label: 'Threshold', hint: 'Efforts around FTP' },
  { k: 'vo2', label: 'VO2 max', hint: 'Short, hard efforts above FTP' },
];

export function intensityLabel(k: RideIntensity | ''): string {
  return INTENSITIES.find((i) => i.k === k)?.label ?? '';
}

/** "90 min", "2 h 30". */
export function minutesText(min: number): string {
  if (min < 60) return `${min} min`;
  const h = Math.floor(min / 60);
  const m = min % 60;
  return m ? `${h} h ${String(m).padStart(2, '0')}` : `${h} h`;
}

/** "Indoor · 90 min · Threshold · 95 TSS"; the kind or the time left out when it's shown elsewhere. */
export function rideMeta(p: Pick<RidePlan, 'kind' | 'duration_min' | 'intensity' | 'tss'>, withKind = true, withTime = true): string {
  const parts = withTime ? [minutesText(p.duration_min)] : [];
  if (withKind) parts.unshift(p.kind === 'indoor' ? 'Indoor' : 'Outdoor');
  if (p.intensity) parts.push(intensityLabel(p.intensity));
  if (p.tss > 0) parts.push(`${p.tss} TSS`);
  return parts.join(' · ');
}

/** "29.5 km · 266 m up", each figure kept on one line with its unit. */
export function routeText(r: Pick<RouteInfo, 'distance_km' | 'climb_m'>): string {
  return `${r.distance_km.toFixed(1)}\u00a0km · ${r.climb_m.toLocaleString('en-GB')}\u00a0m\u00a0up`;
}

/** The plan's Zwift route: "Jungle Circuit · 3 laps · 29.5 km · 266 m up", without the route when the plan is named for it, or the figures when they're shown elsewhere. */
export function routeLine(p: Pick<RidePlan, 'name' | 'laps' | 'route_info'>, withFigures = true): string {
  const r = p.route_info;
  if (!r) return '';
  const parts = withFigures ? [routeText(r)] : [];
  if ((p.laps ?? 1) > 1) parts.unshift(`${p.laps} laps`);
  if (!p.name.toLowerCase().includes(r.name.toLowerCase())) parts.unshift(r.name);
  return parts.join(' · ');
}

/** A route for some laps, lead-in included. */
export function routeRide(r: ZwiftRoute, laps: number): RouteInfo {
  return {
    name: r.name,
    world: r.world,
    distance_km: Math.round((r.lead_in_km + laps * r.lap_km) * 10) / 10,
    climb_m: Math.round(r.lead_in_climb_m + laps * r.lap_climb_m),
    event_only: r.event_only,
  };
}

/** About how many minutes a route takes, at least the 10 a plan needs. */
export function routeMinutes(r: ZwiftRoute, laps: number): number {
  return Math.max(10, Math.round(r.lead_in_min + laps * r.lap_min));
}

/** How Zwift names a route: "Tempus Fugit in Watopia". */
export const routeTitle = (r: Pick<ZwiftRoute, 'name' | 'world'>) => `${r.name} in ${r.world}`;

export type RouteSort = 'name' | 'fit' | 'flat' | 'hilly';

/** A route as the picker offers it: for how many laps, and why it is near the top. */
export interface RouteOffer {
  route: ZwiftRoute;
  laps: number;
  recent: boolean;
}

/** The laps that bring a route closest to a length; 1 when it isn't a loop. */
export function lapsFor(r: ZwiftRoute, minutes: number): number {
  if (!r.loop || !(r.lap_min > 0)) return 1;
  return Math.min(20, Math.max(1, Math.round((minutes - r.lead_in_min) / r.lap_min)));
}

/** Text as it is searched: no case, accents or apostrophes, and hyphens as spaces. */
function plain(s: string): string {
  return s
    .normalize('NFD')
    .replace(/[\u0300-\u036f'\u2019]/g, '')
    .replace(/[-\u2013]/g, ' ')
    .toLowerCase();
}

/** The routes with every word of q in their name or world, those only open in
 * events last. By name, each is for one lap. Otherwise each is for the laps
 * that bring it closest to minutes: nearest first to fit, and for flat or
 * hilly the climbing per km, with the routes near that length ahead. While
 * nothing is searched for, those planned lately (recent, newest first) lead. */
export function findRoutes(routes: ZwiftRoute[], q: string, sort: RouteSort, minutes = 60, recent: string[] = []): RouteOffer[] {
  const words = plain(q).split(/\s+/).filter(Boolean);
  const found = routes
    .filter((r) => {
      const text = plain(`${r.name} ${r.world}`);
      return words.every((w) => text.includes(w));
    })
    .map((route) => {
      const laps = sort === 'name' ? 1 : lapsFor(route, minutes);
      const off = Math.abs(routeMinutes(route, laps) - minutes);
      const ride = routeRide(route, laps);
      const steep = ride.climb_m / Math.max(ride.distance_km, 0.1);
      // By name: all alike, so the server's order stays.
      const key = sort === 'fit' ? off : sort === 'flat' ? steep : sort === 'hilly' ? -steep : 0;
      const far = (sort === 'flat' || sort === 'hilly') && off > Math.max(10, minutes * 0.2);
      return { route, laps, recent: false, far, key };
    })
    .sort((a, b) => Number(a.route.event_only) - Number(b.route.event_only) || Number(a.far) - Number(b.far) || a.key - b.key)
    .map(({ route, laps, recent }) => ({ route, laps, recent }));
  if (words.length || sort === 'flat' || sort === 'hilly') return found;
  const first = recent.flatMap((slug) => found.filter((o) => o.route.slug === slug)).map((o) => ({ ...o, recent: true }));
  return [...first, ...found.filter((o) => !recent.includes(o.route.slug))];
}

/** The last few different routes planned, newest first. */
export function recentRoutes(plans: Pick<RidePlan, 'date' | 'route'>[], n = 3): string[] {
  const slugs = [...plans].sort((a, b) => (a.date < b.date ? 1 : -1)).flatMap((p) => p.route || []);
  return [...new Set(slugs)].slice(0, n);
}

/** The YYYY-MM-DD n days after date (local calendar days). */
export function addDays(date: string, n: number): string {
  const [y, m, d] = date.split('-').map(Number) as [number, number, number];
  const t = new Date(y, m - 1, d + n);
  return `${t.getFullYear()}-${String(t.getMonth() + 1).padStart(2, '0')}-${String(t.getDate()).padStart(2, '0')}`;
}

/** Noon on a YYYY-MM-DD, for formatting it as a day. */
export function dateMs(date: string): number {
  const [y, m, d] = date.split('-').map(Number) as [number, number, number];
  return new Date(y, m - 1, d, 12).getTime();
}

export interface RideForm {
  date: string;
  name: string;
  kind: 'indoor' | 'outdoor';
  minutes: string;
  intensity: RideIntensity | '';
  tss: string;
  notes: string;
  /** A Zwift route's slug, for an indoor ride; "": none. */
  route: string;
  laps: string;
}

/** The form's values as a plan, or what's wrong with them. */
export function formToPlan(f: RideForm, today: string): RidePlan | string {
  const name = f.name.trim().replace(/\s+/g, ' ');
  const minutes = Number(f.minutes.trim());
  const tss = f.tss.trim() === '' ? 0 : Number(f.tss.trim());
  if (!/^\d{4}-\d{2}-\d{2}$/.test(f.date)) return 'Pick a day.';
  if (f.date < today) return 'Pick today or a day to come.';
  if (!name) return 'Give the ride a name.';
  if (name.length > 80) return 'Keep the name under 80 characters.';
  if (!Number.isInteger(minutes) || minutes < 10 || minutes > 600) return 'Length is 10 to 600 minutes.';
  const route = f.kind === 'indoor' ? f.route : '';
  const laps = route ? Number(f.laps.trim()) : 0;
  if (route && (!Number.isInteger(laps) || laps < 1 || laps > 20)) return 'Laps is a whole number from 1 to 20.';
  if (!Number.isInteger(tss) || tss < 0 || tss > 600) return 'Target TSS is a whole number up to 600, or blank.';
  return { date: f.date, name, kind: f.kind, duration_min: minutes, tss, intensity: f.intensity, notes: f.notes.trim(), route, laps };
}

/** "34 min in zone 4", the time a ride spent at the planned intensity. */
export function zoneText(c: Pick<PlanCheck, 'zone' | 'zone_seconds'>): string {
  if (!c.zone || c.zone_seconds == null) return '';
  return `${minutesText(Math.round(c.zone_seconds / 60))} in zone ${c.zone}.`;
}

/** "5 of 7 planned rides ridden as planned; 1 harder, 1 missed." */
export function spanLine(s: PlanSpan): string {
  if (!s.planned) return '';
  const head = `${s.as_planned} of ${s.planned} planned ${s.planned === 1 ? 'ride' : 'rides'} ridden as planned`;
  const rest: string[] = [];
  if (s.harder) rest.push(`${s.harder} harder`);
  if (s.easier) rest.push(`${s.easier} easier`);
  if (s.short) rest.push(`${s.short} cut short`);
  if (s.off_route) rest.push(`${s.off_route} off the planned route`);
  if (s.planned - s.ridden) rest.push(`${s.planned - s.ridden} missed`);
  if (s.unknown) rest.push(`${s.unknown} with no power or heart rate`);
  return rest.length ? `${head}; ${rest.join(', ')}.` : `${head}.`;
}
