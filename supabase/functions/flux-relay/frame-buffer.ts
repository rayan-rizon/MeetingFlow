/**
 * Holds client audio while the outbound provider socket is still opening.
 *
 * Flux startup includes authentication, a metered lease, and a provider
 * WebSocket handshake. The client may already be sending 80 ms audio frames by
 * then, so dropping frames here would clip the first word. The queue is
 * deliberately byte-bounded: a provider that never opens must not turn the
 * relay into an unbounded audio sink.
 */
export class BoundedAudioFrameBuffer {
  private readonly frames: ArrayBuffer[] = [];
  private bytes = 0;

  constructor(private readonly maxBytes: number) {}

  get byteLength(): number {
    return this.bytes;
  }

  enqueue(frame: ArrayBuffer): boolean {
    if (frame.byteLength < 1 || this.bytes + frame.byteLength > this.maxBytes) {
      return false;
    }
    this.frames.push(frame);
    this.bytes += frame.byteLength;
    return true;
  }

  drain(): ArrayBuffer[] {
    const frames = this.frames.splice(0);
    this.bytes = 0;
    return frames;
  }
}
