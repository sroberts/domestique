// Run with `npm test`.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

// A floating layer is ringed in the theme's layer edge. The rule it took
// before is 1.07:1 on the raised surface in night's dark, so in a flat theme
// the sheets and the export menu had no edge.
test('a floating layer is edged in the theme’s layer edge, in both modes', () => {
  const css = readFileSync(new URL('../src/styles/tokens.css', import.meta.url), 'utf8');
  const edges = [...css.matchAll(/--layer-edge:\s*([^;]+);/g)].map((m) => m[1]);
  assert.equal(edges.length, 2);
  for (const e of edges) assert.match(e, /^var\(--op-layer-edge, var\(--op-rule, #[0-9a-f]{6}\)\)$/);
});
