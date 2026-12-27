// Run with `npm test`.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

// The fallback hex of each token in tokens.css, per theme: the last hex in
// its value, so `var(--op-field-edge, #6e7483)` reads as #6e7483.
const css = readFileSync(new URL('../src/styles/tokens.css', import.meta.url), 'utf8');
const lightAt = css.indexOf(":root[data-theme='light']");

function tokens(block: string): Map<string, string> {
  const out = new Map<string, string>();
  for (const m of block.matchAll(/--([a-z0-9-]+):\s*([^;]+);/g)) {
    const hexes = m[2].match(/#[0-9a-f]{6}/gi);
    if (hexes && !out.has(m[1])) out.set(m[1], hexes[hexes.length - 1]);
  }
  return out;
}

const themes = { dark: tokens(css.slice(0, lightAt)), light: tokens(css.slice(lightAt)) };

function luminance(hex: string): number {
  const [r, g, b] = [1, 3, 5].map((i) => {
    const c = parseInt(hex.slice(i, i + 2), 16) / 255;
    return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

function contrast(a: string, b: string): number {
  const [hi, lo] = [luminance(a), luminance(b)].sort((x, y) => y - x);
  return (hi + 0.05) / (lo + 0.05);
}

function pair(theme: 'dark' | 'light', fg: string, bg: string): number {
  const t = themes[theme];
  const f = t.get(fg) ?? themes.dark.get(fg);
  const g = t.get(bg) ?? themes.dark.get(bg);
  assert.ok(f && g, `${theme}: --${fg} or --${bg} has no hex`);
  return contrast(f, g);
}

for (const theme of ['dark', 'light'] as const) {
  test(`${theme}: a strong line and a layer's edge reach 3:1 on every surface`, () => {
    for (const line of ['line-strong', 'layer-edge']) {
      for (const s of ['bg', 'surface', 'surface-raised']) {
        const r = pair(theme, line, s);
        assert.ok(r >= 3, `--${line} on --${s}: ${r.toFixed(2)}`);
      }
    }
  });

  test(`${theme}: the green and amber slabs stand off the page, and ink reads on them`, () => {
    for (const slab of ['rec-green', 'rec-amber']) {
      const page = pair(theme, slab, 'bg');
      assert.ok(page >= 3, `--${slab} on --bg: ${page.toFixed(2)}`);
      const ink = pair(theme, 'on-color', slab);
      assert.ok(ink >= 4.5, `--on-color on --${slab}: ${ink.toFixed(2)}`);
    }
  });

  test(`${theme}: the signal mark and zone 4 reach 3:1 on the page`, () => {
    for (const mark of ['signal-mark', 'signal-mark-data', 'zone-4']) {
      const r = pair(theme, mark, 'bg');
      assert.ok(r >= 3, `--${mark} on --bg: ${r.toFixed(2)}`);
    }
  });
}
