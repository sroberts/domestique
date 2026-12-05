// Run with `npm test`.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseFrame } from '../src/lib/frame.ts';
import { parseTime } from '../src/lib/motion.ts';

const origin = 'https://domestique.example.ts.net';

test('a signed-in frame gives the portal, the user and a same-origin sign-out', () => {
  const f = parseFrame(
    {
      portal: { name: 'Outpost', url: 'https://outpost.example.ts.net/' },
      app: { name: 'domestique', title: 'Domestique' },
      user: { username: 'alice', name: 'Alice Liddell' },
      sign_out: { url: '/.outpost/logout', method: 'POST' },
    },
    origin,
  );
  assert.deepEqual(f, {
    portal: { name: 'Outpost', url: 'https://outpost.example.ts.net/' },
    app: { name: 'domestique', title: 'Domestique' },
    user: { username: 'alice', name: 'Alice Liddell' },
    signOut: { url: '/.outpost/logout' },
  });
});

test('an anonymous frame still links home, with no user or sign-out', () => {
  const f = parseFrame({ portal: { name: 'Home', url: 'https://outpost.example.ts.net/' }, app: { name: 'd', title: '' }, user: null, sign_out: null }, origin);
  assert.equal(f?.portal.url, 'https://outpost.example.ts.net/');
  assert.equal(f?.app?.title, 'd');
  assert.equal(f?.user, null);
  assert.equal(f?.signOut, null);
});

test('no usable portal URL means no frame: never a guessed link home', () => {
  for (const body of [null, 'x', {}, { portal: {} }, { portal: { url: '/' } }, { portal: { url: 'javascript:alert(1)' } }, { portal: { url: 'data:text/html,hi' } }]) {
    assert.equal(parseFrame(body, origin), null, JSON.stringify(body));
  }
});

test('the portal name falls back when empty', () => {
  assert.equal(parseFrame({ portal: { name: ' ', url: 'http://outpost.local/' } }, origin)?.portal.name, 'Outpost');
});

test('sign-out elsewhere than this origin is dropped', () => {
  const f = parseFrame({ portal: { url: 'https://outpost.example.ts.net/' }, sign_out: { url: 'https://evil.example/logout' } }, origin);
  assert.equal(f?.signOut, null);
});

test('CSS times read as milliseconds, with the fallback otherwise', () => {
  assert.equal(parseTime('150ms', 1), 150);
  assert.equal(parseTime(' 0.2s ', 1), 200);
  assert.equal(parseTime('0ms', 1), 0);
  assert.equal(parseTime('', 150), 150);
  assert.equal(parseTime('var(--x)', 150), 150);
  assert.equal(parseTime('-5ms', 150), 150);
});
