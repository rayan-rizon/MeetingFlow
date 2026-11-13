import { AudioBudget } from "./audio-budget.ts";
import { BoundedAudioFrameBuffer } from "./frame-buffer.ts";
import { closeQuietly } from "./ws-close.ts";
import type {
  RelayProvider,
  RelaySocket,
  RelayUpdate,
} from "./relay-provider.ts";
import type { MeteredLease } from "../_shared/metered-call.ts";

const OPEN = 1;
const CLOSING = 2;
const MAX_BUFFERED_BYTES = 512 * 1024;
const MAX_SESSION_MS = 110_000;
const MAX_AUDIO_FRAME_BYTES = 16_384;
const SONIOX_DRAIN_MS = 1_500;

export type RelayTimer = number | ReturnType<typeof setTimeout>;
export interface RelayClock {
  now(): number;
  monotonic(): number;
  setTimeout(action: () => void, ms: number): RelayTimer;
  clearTimeout(id: RelayTimer): void;
}
const clock: RelayClock = {
  now: Date.now,
  monotonic: () => performance.now(),
  // Arrow wrappers: Deno's timers throw "Illegal invocation" when called with
  // this === clock, so they must not be installed as bare methods.
  setTimeout: (action, ms) => setTimeout(action, ms),
  clearTimeout: (id) => clearTimeout(id as number),
};

interface SessionOptions {
  engine: string;
  model: string;
  lane: string;
  startedAt: number;
}
interface SessionRuntime {
  provider: RelayProvider;
  upgrade(request: Request): { socket: RelaySocket; response: Response };
  recordHealth(status: "ok" | "error", errorCode?: string): Promise<void>;
  mark(stage: string): void;
  waitUntil(work: Promise<void>): void;
  clock?: RelayClock;
}

/** Owns preconnect promotion, audio order, provider drain and terminal retirement. */
export class RelaySession {
  private readonly clock: RelayClock;
  private readonly budget: AudioBudget;
  private readonly pendingAudio = new BoundedAudioFrameBuffer(
    MAX_BUFFERED_BYTES,
  );
  private readonly timers = new Set<RelayTimer>();
  private readonly observations: Promise<void>[] = [];
  private readonly earlyMessages: MessageEvent[] = [];
  private upstream: RelaySocket | null = null;
  private client?: RelaySocket;
  private lease?: MeteredLease;
  private used = false;
  private closed = false;
  private ending = false;
  private healthy = false;
  private failureRecorded = false;
  private firstLoudAt: number | null = null;
  private transcriptLogged = false;
  private complete?: () => void;

  constructor(
    private readonly options: SessionOptions,
    private readonly runtime: SessionRuntime,
  ) {
    this.clock = runtime.clock ?? clock;
    this.budget = new AudioBudget(options.startedAt);
  }

  async run(
    request: Request,
    admit: () => Promise<MeteredLease | Response>,
  ): Promise<Response> {
    if (this.used) throw new Error("Relay session already started");
    this.used = true;
    this.preconnect();
    try {
      const admission = await admit();
      if (admission instanceof Response) {
        this.terminate(1000, "Admission refused");
        return admission;
      }
      this.lease = admission;
    } catch (error) {
      this.terminate(1000, "Admission failed");
      throw error;
    }
    let upgraded: ReturnType<SessionRuntime["upgrade"]>;
    try {
      upgraded = this.runtime.upgrade(request);
    } catch (error) {
      console.error("Flux client upgrade failed:", error);
      this.terminate(1000, "Upgrade failed");
      await this.finalize();
      return Response.json({ error: "WebSocket upgrade failed" }, {
        status: 400,
      });
    }
    this.client = upgraded.socket;
    // Register retirement before socket promotion can synchronously close either peer.
    const terminal = new Promise<void>((resolve) => {
      this.complete = resolve;
    });
    this.runtime.waitUntil(terminal.then(() => this.retired()));
    this.bindClient();
    this.schedule(() => this.renew(), MAX_SESSION_MS);
    this.schedule(
      () => this.terminate(1000, "Relay lifecycle ended"),
      MAX_SESSION_MS + 5_000,
    );
    this.promoteProvider();
    if (this.client.readyState >= CLOSING) {
      this.terminate(1000, "Client closed");
    }
    return upgraded.response;
  }

  private preconnect(): void {
    try {
      this.upstream = this.runtime.provider.open();
      this.upstream.onmessage = (event) => this.earlyMessages.push(event);
    } catch (error) {
      console.error("Flux provider pre-connect failed:", error);
    }
  }

  private bindClient(): void {
    const client = this.client!;
    client.onopen = () => {
      if (this.closed) return;
      client.send(JSON.stringify({ type: "Connected", source: "relay" }));
      this.replayEarlyMessages();
    };
    let frames = Promise.resolve();
    client.onmessage = (event) => {
      frames = frames.then(() => this.clientFrame(event)).catch((error) => {
        console.error("Flux client frame handling failed:", error);
        this.terminate(1011, "Invalid client frame");
      });
    };
    client.onclose = () => this.terminate(1000, "Client closed");
    client.onerror = () => this.terminate(1011, "Client error");
  }

  private promoteProvider(): void {
    try {
      this.upstream ??= this.runtime.provider.open();
    } catch (error) {
      console.error("Flux provider startup failed:", error);
      this.terminate(1011, "Transcription provider could not be initialized");
      return;
    }
    const upstream = this.upstream;
    this.bindProvider(upstream);
    if (upstream.readyState === OPEN) {
      this.providerCallback(() => this.providerOpened());
    }
    if (this.client?.readyState === OPEN) this.replayEarlyMessages();
    if (upstream.readyState >= CLOSING && !this.closed) {
      this.observe(this.recordFailure("UPSTREAM_CLOSED_BEFORE_READY"));
      this.terminate(1011, "Transcription provider unavailable");
    }
  }

  private bindProvider(upstream: RelaySocket): void {
    upstream.onopen = () => this.providerCallback(() => this.providerOpened());
    upstream.onmessage = (event) =>
      this.providerCallback(() => this.receiveProviderMessage(event));
    upstream.onerror = () => {
      this.observe(this.recordFailure("UPSTREAM_SOCKET_ERROR"));
      this.terminate(1011, "Transcription provider unavailable");
    };
    upstream.onclose = (event) => this.providerClosed(event);
  }

  private receiveProviderMessage(event: MessageEvent): void {
    if (this.closed) return;
    if (this.client?.readyState !== OPEN) {
      this.earlyMessages.push(event);
      return;
    }
    this.providerFrame(event);
  }

  private providerClosed(event: CloseEvent): void {
    if (this.closed) return;
    if (!this.healthy) this.runtime.provider.closedBeforeReady(event.code);
    this.observe(this.recordFailure("UPSTREAM_CLOSED_BEFORE_READY"));
    this.terminate(1012, "Transcription stream ended");
  }

  private providerCallback(action: () => void): void {
    try {
      action();
    } catch (error) {
      console.error("Flux provider frame handling failed:", error);
      this.terminate(1011, "Invalid provider frame");
    }
  }

  private providerOpened(): void {
    if (this.closed) return;
    this.runtime.provider.initialize(this.upstream!);
    this.runtime.mark("upstream_open");
    if (this.runtime.provider.readyOnOpen) {
      this.observe(this.recordHealth("ok"));
    }
    for (const frame of this.pendingAudio.drain()) {
      if (this.closed || this.upstream?.readyState !== OPEN) break;
      this.upstream.send(frame);
      this.budget.forwarded(frame.byteLength);
    }
  }

  private replayEarlyMessages(): void {
    for (const event of this.earlyMessages.splice(0)) {
      if (this.closed) break;
      this.providerCallback(() => this.providerFrame(event));
    }
  }

  private async clientFrame(event: MessageEvent): Promise<void> {
    const frame = await this.readAudio(event.data);
    if (!this.canAcceptAudio()) return;
    const bytes = frame?.byteLength ?? -1;
    if (!this.acceptAudio(frame)) {
      console.warn(
        `REJECTED flux-relay audio lane=${this.options.lane} engine=${this.options.engine} bytes=${bytes}`,
      );
      this.terminate(1008, "Invalid or excessive audio frame");
      return;
    }
    this.measureSpeech(frame);
    this.forwardAudio(frame);
  }

  private async readAudio(data: unknown): Promise<ArrayBuffer | null> {
    if (data instanceof ArrayBuffer) return data;
    return data instanceof Blob ? await data.arrayBuffer() : null;
  }

  private canAcceptAudio(): boolean {
    if (this.closed) return false;
    if (this.ending) return false;
    return this.client?.readyState === OPEN;
  }

  private acceptAudio(frame: ArrayBuffer | null): frame is ArrayBuffer {
    if (!frame) return false;
    if (frame.byteLength > MAX_AUDIO_FRAME_BYTES) return false;
    return this.budget.accept(frame.byteLength, this.clock.now());
  }

  private forwardAudio(frame: ArrayBuffer): void {
    if (!this.upstream || this.upstream.readyState === 0) {
      if (!this.pendingAudio.enqueue(frame)) {
        this.terminate(1009, "Provider startup buffer exceeded");
      }
      return;
    }
    if (
      this.upstream.readyState !== OPEN ||
      this.upstream.bufferedAmount > MAX_BUFFERED_BYTES
    ) {
      this.terminate(1011, "Transcription provider unavailable");
      return;
    }
    this.upstream.send(frame);
    this.budget.forwarded(frame.byteLength);
  }

  private measureSpeech(frame: ArrayBuffer): void {
    if (this.firstLoudAt !== null) return;
    const pcm = new Int16Array(frame);
    for (let i = 0; i < pcm.length; i += 8) {
      if (Math.abs(pcm[i]) > 1500) {
        this.firstLoudAt = this.clock.monotonic();
        return;
      }
    }
  }

  private providerFrame(event: MessageEvent): void {
    if (this.closed || this.client?.readyState !== OPEN) return;
    if (!this.validProviderFrame(event.data)) {
      this.terminate(1011, "Invalid provider frame");
      return;
    }
    this.applyProviderUpdate(this.runtime.provider.receive(event.data));
  }

  private validProviderFrame(data: unknown): data is string {
    if (typeof data !== "string") return false;
    if (data.length > 1_000_000) return false;
    return this.client!.bufferedAmount <= MAX_BUFFERED_BYTES;
  }

  private applyProviderUpdate(update: RelayUpdate): void {
    if ("error" in update) {
      console.error(
        `PROVIDER INCIDENT ${update.error.code} — ${this.runtime.provider.name} / ${this.options.model}: ${update.error.message}`,
      );
      this.observe(this.recordFailure(update.error.code));
      this.terminate(1011, "Transcription provider unavailable");
      return;
    }
    this.noteReadiness(update.ready);
    for (const frame of update.frames) this.forwardTranscript(frame);
    if (update.finished) this.terminate(1000, "Session renewal required");
  }

  private noteReadiness(ready: boolean): void {
    if (!ready || this.healthy) return;
    this.observe(this.recordHealth("ok"));
    const frame = this.runtime.provider.connectedFrame;
    if (frame !== undefined) this.client!.send(frame);
  }

  private forwardTranscript(frame: string): void {
    const latency = this.firstTranscriptLatency(frame);
    if (latency !== null) {
      this.transcriptLogged = true;
      console.log(
        `timing flux-relay ${this.options.engine} ${this.options.lane} first_transcript;dur=${latency} since first speech frame`,
      );
    }
    this.client!.send(frame);
  }

  private firstTranscriptLatency(frame: string): number | null {
    if (this.transcriptLogged) return null;
    if (this.firstLoudAt === null) return null;
    return /"transcript":"[^\"]/.test(frame)
      ? Math.round(this.clock.monotonic() - this.firstLoudAt)
      : null;
  }

  private renew(): void {
    if (
      this.runtime.provider.drainFrame !== undefined &&
      this.upstream?.readyState === OPEN
    ) {
      this.ending = true;
      try {
        this.upstream.send(this.runtime.provider.drainFrame);
        this.schedule(
          () => this.terminate(1000, "Session renewal required"),
          SONIOX_DRAIN_MS,
        );
        return;
      } catch { /* Fall through to retirement. */ }
    }
    this.terminate(1000, "Session renewal required");
  }

  private schedule(action: () => void, ms: number): void {
    const id = this.clock.setTimeout(() => {
      this.timers.delete(id);
      if (!this.closed) action();
    }, ms);
    this.timers.add(id);
  }

  private terminate(code: number, reason: string): void {
    if (this.closed) return;
    this.closed = true;
    for (const id of this.timers) this.clock.clearTimeout(id);
    this.timers.clear();
    this.earlyMessages.length = 0;
    this.pendingAudio.drain();
    closeQuietly(this.client, code, reason);
    closeQuietly(this.upstream, code, reason);
    this.complete?.();
  }

  private async retired(): Promise<void> {
    // Accounting remains awaited. Diagnostic I/O must not keep a retired socket alive.
    let timer: RelayTimer | undefined;
    const deadline = new Promise<void>((resolve) => {
      timer = this.clock.setTimeout(resolve, 5000);
    });
    try {
      await Promise.all([
        Promise.race([Promise.all(this.observations), deadline]),
        this.finalize(),
      ]);
    } finally {
      if (timer !== undefined) this.clock.clearTimeout(timer);
    }
  }

  private finalize(): Promise<void> {
    return this.lease?.finalize(() => this.budget.audioSeconds) ??
      Promise.resolve();
  }
  private observe(work: Promise<void>): void {
    this.observations.push(work);
  }

  private async recordHealth(
    status: "ok" | "error",
    code?: string,
  ): Promise<void> {
    if (this.healthy && status === "ok") return;
    if (status === "ok") this.healthy = true;
    try {
      await this.runtime.recordHealth(status, code);
    } catch (error) {
      console.error("Flux health telemetry failed:", error);
    }
  }

  private async recordFailure(fallback: string): Promise<void> {
    if (this.failureRecorded) return;
    if (this.healthy) return;
    if (this.closed) return;
    this.failureRecorded = true;
    const code = await this.runtime.provider.classifyFailure(fallback).catch(
      () => fallback,
    );
    await this.recordHealth("error", code);
  }
}
