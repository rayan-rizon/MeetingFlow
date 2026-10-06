/** Linear16 mono 16kHz: duration comes from bytes, never client timestamps. */
export class AudioBudget {
  private acceptedBytes = 0;
  private forwardedBytes = 0;
  constructor(private readonly startedAt: number, private readonly reservedSeconds = 120) {}

  accept(bytes: number, now: number): boolean {
    if (!Number.isInteger(bytes) || bytes <= 0 || bytes % 2 !== 0) return false;
    const next = this.acceptedBytes + bytes;
    // One bounded pre-roll/jitter allowance for the entire socket, not each frame.
    const seconds = Math.min(this.reservedSeconds, Math.max(0, (now - this.startedAt) / 1000) + 2);
    if (next > seconds * 32_000) return false;
    this.acceptedBytes = next;
    return true;
  }

  forwarded(bytes: number): void { this.forwardedBytes += bytes; }
  get audioSeconds(): number { return this.forwardedBytes / 32_000; }
}
