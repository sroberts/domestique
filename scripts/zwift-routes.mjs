// Writes internal/zwift/routes.json from an unpacked zwift-data package:
//   node scripts/zwift-routes.mjs <package dir> > internal/zwift/routes.json
// `make zwift-routes` downloads the package and runs this.
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const load = (f) => import(pathToFileURL(resolve(process.argv[2], 'lib', f)).href);
const { routes } = await load('routes.js');
const { worlds } = await load('worlds.js');
const worldName = new Map(worlds.map((w) => [w.slug, w.name]));

const rows = routes
  // No climbing at all means zwift-data has none recorded, not a flat route.
  .filter((r) => r.sports.includes('cycling') && r.distance > 0 && r.elevation > 0)
  .map((r) => ({
    slug: r.slug,
    name: r.name,
    world: worldName.get(r.world) ?? r.world,
    lap_km: r.distance,
    lap_climb_m: r.elevation,
    // Riding alone starts from the free-ride pens; events have their own.
    lead_in_km: (r.eventOnly ? undefined : r.leadInDistanceFreeRide) ?? r.leadInDistance ?? 0,
    lead_in_climb_m: (r.eventOnly ? undefined : r.leadInElevationFreeRide) ?? r.leadInElevation ?? 0,
    loop: r.lap,
    event_only: r.eventOnly,
  }))
  .sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));

console.log(`[\n${rows.map((r) => JSON.stringify(r)).join(',\n')}\n]`);
