// Outpost's frame: /.outpost/frame.json names the portal to link home to, and
// who is signed in (outpost-service-spec.md §18, "Linking back to the
// portal"). Outside Outpost it isn't there, and nothing links home.

export type Frame = {
  portal: { name: string; url: string };
  app: { name: string; title: string } | null;
  user: { username: string; name: string } | null;
  signOut: { url: string } | null;
};

const str = (v: unknown): string => (typeof v === 'string' ? v.trim() : '');

/** The frame from frame.json's body, or null when it isn't a usable one. The
 * link home must be an absolute http(s) URL, and sign-out a same-origin path
 * (it is posted to, with the session's cookie). */
export function parseFrame(body: unknown, origin: string): Frame | null {
  if (!body || typeof body !== 'object') return null;
  const b = body as Record<string, unknown>;
  const portal = (b.portal ?? {}) as Record<string, unknown>;
  let url: URL;
  try {
    url = new URL(str(portal.url));
  } catch {
    return null;
  }
  if (url.protocol !== 'https:' && url.protocol !== 'http:') return null;

  const app = b.app && typeof b.app === 'object' ? (b.app as Record<string, unknown>) : null;
  const user = b.user && typeof b.user === 'object' ? (b.user as Record<string, unknown>) : null;
  const so = b.sign_out && typeof b.sign_out === 'object' ? (b.sign_out as Record<string, unknown>) : null;

  let signOut: Frame['signOut'] = null;
  if (so && str(so.url)) {
    try {
      const u = new URL(str(so.url), origin);
      if (u.origin === origin) signOut = { url: u.pathname + u.search };
    } catch {
      // not a URL: no sign-out from the frame
    }
  }

  return {
    portal: { name: str(portal.name) || 'Outpost', url: url.href },
    app: app ? { name: str(app.name), title: str(app.title) || str(app.name) } : null,
    user: user && str(user.username) ? { username: str(user.username), name: str(user.name) } : null,
    signOut,
  };
}

/** Reads the frame from the gateway; null outside Outpost or offline. */
export async function fetchFrame(): Promise<Frame | null> {
  try {
    const res = await fetch('/.outpost/frame.json', {
      credentials: 'same-origin',
      cache: 'no-store',
      redirect: 'error',
      headers: { Accept: 'application/json' },
    });
    if (!res.ok || !/json/.test(res.headers.get('Content-Type') ?? '')) return null;
    return parseFrame(await res.json(), location.origin);
  } catch {
    return null;
  }
}
