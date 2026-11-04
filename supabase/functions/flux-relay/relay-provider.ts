import { type Engine, isAssemblyAI } from "./flux-language.ts";
import {
  type AssemblyAITranslation,
  AssemblyAITurnTranslator,
  assemblyAIURL,
} from "./assemblyai.ts";
import {
  SONIOX_URL,
  sonioxConfig,
  sonioxProtocols,
  type SonioxTranslation,
  SonioxTurnTranslator,
} from "./soniox.ts";
import { classifyDeepgramOutage } from "./provider-status.ts";

/** Native WebSocket and the deterministic socket adapter used by session tests. */
export interface RelaySocket extends EventTarget {
  readonly readyState: number;
  readonly bufferedAmount: number;
  onopen: ((event: Event) => void) | null;
  onmessage: ((event: MessageEvent) => void) | null;
  onclose: ((event: CloseEvent) => void) | null;
  onerror: ((event: Event) => void) | null;
  send(data: string | ArrayBuffer): void;
  close(code?: number, reason?: string): void;
}

export type RelayUpdate =
  | { frames: string[]; ready: boolean; finished?: boolean }
  | { error: { code: string; providerCode: string; message: string } };

export interface RelayProvider {
  readonly name: string;
  readonly readyOnOpen: boolean;
  readonly drainFrame?: string;
  readonly connectedFrame?: string;
  open(): RelaySocket;
  initialize(socket: RelaySocket): void;
  receive(data: string): RelayUpdate;
  classifyFailure(fallback: string): Promise<string>;
  closedBeforeReady(code: number): void;
}

interface ProviderOptions {
  engine: Engine;
  model: string;
  language: string;
  lane: string;
  diarization: boolean;
  keyterms: readonly string[];
  assemblyAIToken: string;
  keys: { deepgram: string; soniox: string };
}

interface ProviderRuntime {
  open?: (url: string, protocols?: string[]) => RelaySocket;
  classifyOutage?: () => Promise<string>;
  blockAssemblyAI: () => void;
}

function deepgramParameters(options: ProviderOptions): Record<string, string> {
  if (options.engine === "nova3") {
    return {
      language: options.language,
      interim_results: "true",
      endpointing: "500",
      utterance_end_ms: "1000",
      punctuate: "true",
      smart_format: "true",
      vad_events: "true",
    };
  }
  const params: Record<string, string> = {
    eot_threshold: "0.7",
    eager_eot_threshold: "0.5",
    eot_timeout_ms: "1800",
  };
  if (options.model === "flux-general-multi" && options.language !== "auto") {
    params.language_hint = options.language;
  }
  return params;
}

function deepgramURL(options: ProviderOptions): string {
  const url = new URL(
    options.engine === "nova3"
      ? "wss://api.deepgram.com/v1/listen"
      : "wss://api.deepgram.com/v2/listen",
  );
  const params = {
    model: options.model,
    encoding: "linear16",
    sample_rate: "16000",
    ...deepgramParameters(options),
  };
  for (const [key, value] of Object.entries(params)) {
    url.searchParams.set(key, value);
  }
  return url.toString();
}

function openProvider(
  options: ProviderOptions,
  open: NonNullable<ProviderRuntime["open"]>,
  initialize: (socket: RelaySocket) => void,
): RelaySocket {
  const {
    engine,
    model,
    language,
    diarization,
    keyterms,
    assemblyAIToken,
    keys,
  } = options;
  if (isAssemblyAI(engine)) {
    return open(
      assemblyAIURL(model, language, diarization, keyterms, assemblyAIToken),
    );
  }
  if (engine !== "soniox") {
    return open(deepgramURL(options), ["token", keys.deepgram]);
  }
  const socket = open(SONIOX_URL, sonioxProtocols(keys.soniox));
  socket.addEventListener(
    "open",
    () => initialize(socket),
    { once: true },
  );
  return socket;
}

function logSonioxTurn(lane: string, frame: string): void {
  if (!/"event":"(?:EagerEndOfTurn|TurnResumed|EndOfTurn)"/.test(frame)) return;
  const { event, transcript } = JSON.parse(frame);
  const last = typeof transcript === "string"
    ? transcript.trim().slice(-1)
    : "";
  const ending = /[\p{L}\p{N}]/u.test(last) ? "word" : last || "none";
  console.log(`soniox ${lane} ${event} ending=${ending}`);
}

function deepgramUpdate(engine: Engine, data: string): RelayUpdate {
  try {
    const frame = JSON.parse(data);
    return {
      frames: [data],
      ready: frame?.type === "Connected" ||
        (engine === "nova3" &&
          ["Results", "SpeechStarted", "UtteranceEnd"].includes(frame?.type)),
    };
  } catch {
    // As before, desktop parsing owns malformed Deepgram transcript frames.
    return { frames: [data], ready: false };
  }
}

function sonioxUpdate(update: SonioxTranslation, lane: string): RelayUpdate {
  if (update.kind === "error") return { error: update };
  for (const frame of update.frames) logSonioxTurn(lane, frame);
  return { frames: update.frames, ready: true, finished: update.finished };
}

function assemblyUpdate(
  update: AssemblyAITranslation,
  block: () => void,
): RelayUpdate {
  if (update.kind !== "error") {
    return { frames: update.frames, ready: update.ready === true };
  }
  if (update.code === "PROVIDER_RATE_LIMITED") block();
  return { error: update };
}

export function createRelayProvider(
  options: ProviderOptions,
  runtime: ProviderRuntime,
): RelayProvider {
  const { engine } = options;
  const soniox = engine === "soniox" ? new SonioxTurnTranslator() : null;
  const assembly = isAssemblyAI(engine) ? new AssemblyAITurnTranslator() : null;
  const initialized = new WeakSet<RelaySocket>();
  const initialize = (socket: RelaySocket) => {
    if (!soniox || initialized.has(socket)) return;
    socket.send(
      sonioxConfig(options.language, options.diarization, options.keyterms),
    );
    initialized.add(socket);
  };
  return {
    name: soniox ? "Soniox" : assembly ? "AssemblyAI" : "Deepgram",
    readyOnOpen: engine === "nova3",
    drainFrame: soniox ? "" : undefined,
    connectedFrame: soniox || assembly
      ? JSON.stringify({ type: "Connected", source: "provider" })
      : undefined,
    open: () =>
      openProvider(
        options,
        runtime.open ?? ((url, protocols) => new WebSocket(url, protocols)),
        initialize,
      ),
    initialize,
    receive(data) {
      if (soniox) return sonioxUpdate(soniox.translate(data), options.lane);
      if (assembly) {
        return assemblyUpdate(
          assembly.translate(data),
          runtime.blockAssemblyAI,
        );
      }
      return deepgramUpdate(engine, data);
    },
    async classifyFailure(fallback) {
      if (soniox || assembly) return fallback;
      const code = await (runtime.classifyOutage?.() ??
        classifyDeepgramOutage(options.keys.deepgram)).catch(() => fallback);
      if (
        code === "PROVIDER_OUT_OF_CREDIT" || code === "PROVIDER_AUTH_FAILED"
      ) {
        console.error(
          `PROVIDER INCIDENT ${code} — Deepgram / ${options.model}`,
        );
      }
      return code;
    },
    closedBeforeReady(code) {
      if (assembly && code === 1008) runtime.blockAssemblyAI();
    },
  };
}
