// Device services: a ticking clock, the screen wake lock, haptics, theme.

class Clock {
  now = $state(Date.now());
  #users = 0;
  #id: ReturnType<typeof setInterval> | null = null;

  /** Tick while at least one caller needs it. Returns a release function. */
  use(): () => void {
    this.#users++;
    if (!this.#id) {
      this.now = Date.now();
      this.#id = setInterval(() => (this.now = Date.now()), 250);
    }
    return () => {
      this.#users--;
      if (this.#users === 0 && this.#id) {
        clearInterval(this.#id);
        this.#id = null;
      }
    };
  }
}

export const clock = new Clock();

/** Keep the screen on during a session (iOS 18.4+ in home-screen apps). */
export function keepAwake(): () => void {
  let lock: WakeLockSentinel | null = null;
  let released = false;
  const acquire = async () => {
    if (released || document.visibilityState !== 'visible' || !('wakeLock' in navigator)) return;
    try {
      lock = await navigator.wakeLock.request('screen');
    } catch {
      /* low battery mode or unsupported: the session still works */
    }
  };
  const onVis = () => void acquire();
  document.addEventListener('visibilitychange', onVis);
  void acquire();
  return () => {
    released = true;
    document.removeEventListener('visibilitychange', onVis);
    void lock?.release().catch(() => {});
  };
}

// Rest-over chime. iOS Safari has no Vibration API, so sound is the cue a
// phone propped on a bench can deliver. Audio must be unlocked by a tap, so
// the session primes it on "Finish set".
let audio: AudioContext | null = null;

export const restSound = {
  get on(): boolean {
    try {
      return localStorage.getItem('domestique:rest-sound') !== 'off';
    } catch {
      return true;
    }
  },
  set(on: boolean) {
    try {
      localStorage.setItem('domestique:rest-sound', on ? 'on' : 'off');
    } catch {
      /* ignore */
    }
  },
};

/** Call from a tap handler so a later chime is allowed to play. */
export function primeAudio(): void {
  if (!restSound.on) return;
  try {
    audio ??= new AudioContext();
    if (audio.state === 'suspended') void audio.resume();
  } catch {
    /* no Web Audio */
  }
}

/** Two short tones, like a team-car horn. */
export function chime(): void {
  if (!restSound.on || !audio) return;
  const t0 = audio.currentTime + 0.02;
  for (const [i, f] of [880, 1175].entries()) {
    const o = audio.createOscillator();
    const g = audio.createGain();
    o.type = 'triangle';
    o.frequency.value = f;
    const s = t0 + i * 0.22;
    g.gain.setValueAtTime(0.0001, s);
    g.gain.exponentialRampToValueAtTime(0.5, s + 0.02);
    g.gain.exponentialRampToValueAtTime(0.0001, s + 0.2);
    o.connect(g).connect(audio.destination);
    o.start(s);
    o.stop(s + 0.22);
  }
}

/** A short buzz where supported (Android; iOS Safari has no Vibration API). */
export function buzz(pattern: number | number[] = [180, 90, 180]): void {
  try {
    navigator.vibrate?.(pattern);
  } catch {
    /* unsupported */
  }
}

export type Theme = 'dark' | 'light';

/** Set by index.html when Outpost's theme loaded: the rendition it fixes, or
 *  'auto' when it follows the device. Absent without Outpost. It's a guess
 *  from the stylesheet; theme.json's mode confirms it (spec §18). */
const outpost = typeof document === 'undefined' ? undefined : document.documentElement.dataset.outpost;

class ThemeState {
  value = $state<Theme>('dark');

  /** Behind an Outpost theme, which decides light or dark; the toggle is off. */
  readonly outpost = outpost === 'auto' || outpost === 'light' || outpost === 'dark';

  /** How the Outpost theme sets light or dark: following the device, or
   *  fixed to one rendition. Undefined without Outpost. */
  outpostMode = $state<'auto' | Theme | undefined>(
    outpost === 'auto' || outpost === 'light' || outpost === 'dark' ? outpost : undefined,
  );

  /** True once the athlete has picked a theme; until then it follows the OS. */
  #chosen = false;

  constructor() {
    const os = typeof matchMedia === 'function' ? matchMedia('(prefers-color-scheme: light)') : null;
    // Registered whatever the guess, since theme.json may yet say the theme
    // follows the device. A fixed rendition's --op-* don't change, so
    // neither do we.
    os?.addEventListener('change', (e) => {
      if (this.#chosen || this.outpostMode === 'light' || this.outpostMode === 'dark') return;
      this.value = e.matches ? 'light' : 'dark';
      this.#apply();
    });
    if (outpost === 'light' || outpost === 'dark') {
      this.value = outpost;
      this.#apply();
      void this.#confirm();
      return;
    }
    // With the theme following the device, so does Domestique, whatever was
    // picked here before: the theme's colours change with the device, and
    // the sport and zone colours have to stay on the same ground.
    if (!this.outpost) {
      try {
        const saved = localStorage.getItem('domestique:theme');
        if (saved === 'light' || saved === 'dark') {
          this.value = saved;
          this.#chosen = true;
        }
      } catch {
        /* storage blocked: follow the OS */
      }
    }
    if (!this.#chosen && os?.matches) this.value = 'light';
    this.#apply();
    if (this.outpost) void this.#confirm();
  }

  /** index.html guessed the mode from the stylesheet's color-scheme and its
   *  media rules; theme.json says it (spec §18), so take its word when it
   *  differs. Only behind a theme: without one the path doesn't exist. */
  async #confirm(): Promise<void> {
    let mode: unknown;
    try {
      const res = await fetch('/.outpost/theme.json', { cache: 'no-cache' });
      if (!res.ok) return;
      mode = ((await res.json()) as { mode?: unknown }).mode;
    } catch {
      return; // offline or not JSON: the guess stands
    }
    if ((mode !== 'auto' && mode !== 'light' && mode !== 'dark') || mode === this.outpostMode) return;
    document.documentElement.dataset.outpost = mode;
    this.outpostMode = mode;
    this.value = mode === 'auto' ? (matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark') : mode;
    this.#apply();
  }

  toggle(): void {
    if (this.outpost) return;
    this.value = this.value === 'dark' ? 'light' : 'dark';
    this.#chosen = true;
    try {
      localStorage.setItem('domestique:theme', this.value);
    } catch {
      /* ignore */
    }
    this.#apply();
  }

  #apply(): void {
    document.documentElement.dataset.theme = this.value;
    const bg = this.outpost ? getComputedStyle(document.documentElement).getPropertyValue('--op-bg').trim() : '';
    document.querySelector('meta[name="theme-color"]')?.setAttribute('content', bg || (this.value === 'dark' ? '#16171a' : '#f4f1ea'));
    // Under a theme the ground can be light, where black-translucent's white
    // status-bar text disappears (index.html sets it first, for install).
    if (this.outpost) {
      document
        .querySelector('meta[name="apple-mobile-web-app-status-bar-style"]')
        ?.setAttribute('content', this.value === 'light' ? 'default' : 'black-translucent');
    }
  }
}

export const theme = new ThemeState();
