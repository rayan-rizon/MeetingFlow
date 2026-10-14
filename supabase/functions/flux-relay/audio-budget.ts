/**
 * How much audio a socket may send ahead of real time.
 *
 * A resumed (or recycled) lane replays the app's 1.5s pre-roll ring and then
 * flushes everything captured while the socket was still handshaking. From a
 * distant client that handshake is 1-2s of network plus ~0.6s of relay
 * admission, so the first burst is routinely 3s+ of audio. The old 2s allowance
 * rejected that burst: the relay closed the fresh socket about a second after
 * it opened, the app fell back to short batch fragments, and the start of the
 * sentence was lost (3 of 4 resumes in a live test).
 *
 * The allowance is still tiny next to the 120s reservation, and billing comes
 * from server wall time, so a larger burst allowance cannot buy free audio.
 */
export const PRE_ROLL_ALLOWANCE_SECONDS = 6;

/** Linear16 mono 16kHz: duration comes from bytes, never client timestamps. */
export class AudioBudget {
  private acceptedBytes = 0;
  private forwardedBytes = 0;
  constructor(
    private readonly startedAt: number,
    private readonly reservedSeconds = 120,
    private readonly preRollSeconds = PRE_ROLL_ALLOWANCE_SECONDS,
  ) {}

  accept(bytes: number, now: number): boolean {
    if (!Number.isInteger(bytes) || bytes <= 0 || bytes % 2 !== 0) return false;
    const next = this.acceptedBytes + bytes;
    // One bounded pre-roll/jitter allowance for the entire socket, not each frame.
    const seconds = Math.min(
      this.reservedSeconds,
      Math.max(0, (now - this.startedAt) / 1000) + this.preRollSeconds,
    );
    if (next > seconds * 32_000) return false;
    this.acceptedBytes = next;
    return true;
  }

  forwarded(bytes: number): void { this.forwardedBytes += bytes; }
  get audioSeconds(): number { return this.forwardedBytes / 32_000; }
  get acceptedSeconds(): number { return this.acceptedBytes / 32_000; }
}
