import { MeteredLease } from "../_shared/metered-call.ts";
import { createRelayProvider } from "./relay-provider.ts";
import {
  type RelayClock,
  RelaySession,
  type RelayTimer,
} from "./relay-session.ts";
import type { Engine } from "./flux-language.ts";

export class Socket extends EventTarget {
  static OPEN = 1;
  static CLOSED = 3;
  readyState = 0;
  bufferedAmount = 0;
  onopen: ((event: Event) => void) | null = null;
  onmessage: ((event: MessageEvent) => void) | null = null;
  onclose: ((event: CloseEvent) => void) | null = null;
  onerror: ((event: Event) => void) | null = null;
  sent: unknown[] = [];
  args: unknown[] = [];
  closeCode?: number;
  closeEvent = true;
  send(data: unknown) {
    this.sent.push(data);
  }
  open() {
    this.readyState = 1;
    this.onopen?.(new Event("open"));
    this.dispatchEvent(new Event("open"));
  }
  message(data: unknown) {
    this.onmessage?.(new MessageEvent("message", { data }));
  }
  error() {
    this.onerror?.(new Event("error"));
  }
  remoteClose(code: number) {
    this.readyState = 3;
    const event = new CloseEvent("close", { code });
    this.onclose?.(event);
    this.dispatchEvent(event);
  }
  close(code = 1000) {
    if (this.readyState >= 2) return;
    const applicationCode = code >= 3000 && code <= 4999;
    if (code !== 1000 && !applicationCode) {
      throw new Error("Deno rejects this close code");
    }
    this.readyState = 3;
    this.closeCode = code;
    if (!this.closeEvent) return;
    const event = new CloseEvent("close", { code });
    this.onclose?.(event);
    this.dispatchEvent(event);
  }
}

export class Clock implements RelayClock {
  private at = 0;
  private next = 0;
  private timers = new Map<number, { at: number; action: () => void }>();
  now = () => this.at;
  monotonic = () => this.at;
  setTimeout = (action: () => void, ms: number) => {
    const id = ++this.next;
    this.timers.set(id, { at: this.at + ms, action });
    return id;
  };
  clearTimeout = (id: RelayTimer) => {
    if (typeof id === "number") this.timers.delete(id);
  };
  get pending() {
    return this.timers.size;
  }
  advance(ms: number) {
    const end = this.at + ms;
    while (true) {
      const next = [...this.timers].filter(([, timer]) =>
        timer.at <= end
      ).sort((a, b) => a[1].at - b[1].at)[0];
      if (!next) {
        break;
      }
      this.at = next[1].at;
      this.timers.delete(next[0]);
      next[1].action();
    }
    this.at = end;
  }
}

interface Options {
  refused?: boolean;
  preopened?: boolean;
  slowAuth?: boolean;
  earlyFrames?: string[];
  clientCloseEvent?: boolean;
  upgradeFails?: boolean;
  earlyClose?: boolean;
  healthPending?: boolean;
}

export async function fixture(engine: Engine = "nova3", options: Options = {}) {
  const clock = new Clock();
  const client = new Socket();
  client.closeEvent = options.clientCloseEvent ?? true;
  let provider!: Socket;
  let lifecycle: Promise<void> | undefined;
  const events: { status: string; error_code: string | null }[] = [];
  const finalizations: number[] = [];
  const blocked: number[] = [];
  const model = engine === "soniox"
    ? "soniox/stt-rt-v5"
    : engine.startsWith("assemblyai")
    ? "assemblyai/universal-3-6-pro"
    : engine === "flux"
    ? "flux-general-en"
    : "nova-3";
  const protocol = createRelayProvider({
    engine,
    model,
    language: "en",
    lane: "microphone",
    diarization: false,
    keyterms: [],
    assemblyAIToken: "temp",
    keys: { deepgram: "test", soniox: "test" },
  }, {
    open: (...args) => {
      provider = new Socket();
      provider.args = args;
      if (options.preopened) {
        queueMicrotask(() => {
          provider.open();
          for (const frame of options.earlyFrames ?? []) {
            provider.message(frame);
          }
          if (options.earlyClose) provider.remoteClose(1008);
        });
      }
      return provider;
    },
    classifyOutage: () => Promise.resolve("PROVIDER_AUTH_FAILED"),
    blockAssemblyAI: () => {
      blocked.push(clock.now());
    },
  });
  const db = {
    rpc: (name: string, args: Record<string, unknown>) => {
      if (name === "finalize_deepgram_stream_usage_lease") {
        finalizations.push(
          args.p_audio_seconds as number,
        );
      }
      if (
        options.slowAuth && name === "start_admitted_stream_usage_lease"
      ) clock.advance(3500);
      return Promise.resolve({
        data: name === "start_admitted_stream_usage_lease"
          ? [{ allowed: !options.refused, lease_id: "lease" }]
          : null,
        error: null,
      });
    },
  };
  const session = new RelaySession({
    engine,
    model,
    lane: "microphone",
    startedAt: clock.now(),
  }, {
    provider: protocol,
    clock,
    upgrade: () => {
      if (options.upgradeFails) throw new Error("Upgrade refused");
      return { socket: client, response: new Response() };
    },
    recordHealth: (status, code) => {
      events.push({ status, error_code: code ?? null });
      if (options.healthPending) return new Promise<void>(() => {});
      return Promise.resolve();
    },
    mark: () => {},
    waitUntil: (work) => {
      lifecycle = work;
    },
  });
  if (options.slowAuth) clock.advance(8300);
  const response = await session.run(
    new Request("https://relay.test"),
    async () => {
      const result = await MeteredLease.start(db, {
        userId: "user",
        model,
        lane: "microphone",
        deviceId: "device",
      }, engine);
      if (result.kind !== "granted") {
        return new Response("refused", {
          status: 429,
        });
      }
      return result.lease;
    },
  );
  if (response.ok && client.readyState < 2) client.open();
  return {
    client,
    response,
    provider,
    events,
    finalizations,
    clock,
    blocked,
    async flush() {
      await new Promise((resolve) => setTimeout(resolve, 0));
    },
    async cleanup() {
      client.close();
      await lifecycle;
    },
  };
}
