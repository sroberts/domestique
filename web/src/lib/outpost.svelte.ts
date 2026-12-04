// The Outpost frame, read once per load and shared: the portal bar links home
// from it, and Settings posts sign-out where it says.
import { fetchFrame, type Frame } from './frame';

class OutpostFrame {
  value = $state<Frame | null>(null);
  #started = false;

  load(): void {
    if (this.#started) return;
    this.#started = true;
    void fetchFrame().then((f) => (this.value = f));
  }
}

export const frame = new OutpostFrame();
