/**
 * Moderation for the system instruction (profile, CV, job description).
 *
 * It is up to 60k characters and identical for every answer in a meeting, so
 * re-screening it per answer would add latency to the live path. It still has
 * to be screened on every request type, though: warm-up is the honest client's
 * habit, not a gate, and a modified client can skip it and send anything here.
 *
 * So each isolate remembers the instructions it has already seen pass. Warm-up
 * fills the cache; answers in the same meeting then hit it. Only a positive
 * "clear" verdict is remembered — an instruction that went through while
 * moderation was unavailable is screened again next time.
 */

export type ModerationVerdict = "clear" | "flagged" | "unavailable";

const DEFAULT_TTL_MS = 6 * 60 * 60 * 1000;
const DEFAULT_MAX_ENTRIES = 500;

async function sha256Hex(text: string): Promise<string> {
  const bytes = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return Array.from(new Uint8Array(bytes), (b) => b.toString(16).padStart(2, "0")).join("");
}

export class ScreenedInstructionCache {
  private readonly cleared = new Map<string, number>();

  constructor(
    private readonly ttlMs = DEFAULT_TTL_MS,
    private readonly maxEntries = DEFAULT_MAX_ENTRIES,
    private readonly now: () => number = Date.now,
  ) {}

  /**
   * Screens `text`, consulting and filling the cache. `moderate` is called
   * only on a miss.
   */
  async screen(
    text: string,
    moderate: (text: string) => Promise<ModerationVerdict>,
  ): Promise<ModerationVerdict> {
    if (!text.trim()) return "clear";
    const key = await sha256Hex(text);
    const expiresAt = this.cleared.get(key);
    if (expiresAt !== undefined) {
      if (expiresAt > this.now()) return "clear";
      this.cleared.delete(key);
    }

    const verdict = await moderate(text);
    if (verdict === "clear") {
      // Map preserves insertion order, so the first key is the oldest.
      if (this.cleared.size >= this.maxEntries) {
        const oldest = this.cleared.keys().next().value;
        if (oldest !== undefined) this.cleared.delete(oldest);
      }
      this.cleared.set(key, this.now() + this.ttlMs);
    }
    return verdict;
  }

  get size(): number {
    return this.cleared.size;
  }
}
