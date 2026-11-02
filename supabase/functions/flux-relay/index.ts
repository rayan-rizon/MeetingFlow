import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { AudioBudget } from "./audio-budget.ts";
import { closeQuietly } from "./ws-close.ts";
import { type Engine, engineForLanguage, isAssemblyAI } from "./flux-language.ts";
import {
  ASSEMBLYAI_ENGLISH_LEASE_MODEL,
  ASSEMBLYAI_PRO_LEASE_MODEL,
  AssemblyAITurnTranslator,
  assemblyAIURL,
  fetchAssemblyAIToken,
} from "./assemblyai.ts";
import { novaLeaseModel, novaStreamingLanguage } from "./nova-language.ts";
import { BoundedAudioFrameBuffer } from "./frame-buffer.ts";
import { keytermsFromQuery } from "./keyterms.ts";
import { classifyLeaseAdmissionFailure } from "./lease-admission.ts";
import { classifyDeepgramOutage } from "./provider-status.ts";
import { verifiedSessionUserId } from "./session-auth.ts";
import { DEVICE_ID_HEADER, freeTierRefusalForReason } from "../_shared/free-tier.ts";
import {
  SONIOX_LEASE_MODEL,
  SONIOX_URL,
  sonioxConfig,
  sonioxProtocols,
  SonioxTurnTranslator,
} from "./soniox.ts";
import { jsonResponder } from "../_shared/http.ts";
import { CREDITS_EXHAUSTED, MeteredLease } from "../_shared/metered-call.ts";

// Authenticated, metered WebSocket relay for streaming STT: Deepgram Flux,
// Deepgram Nova-3, Soniox and AssemblyAI. All stay behind this relay so the
// permanent provider key and usage lease never reach the desktop client.
// Soniox and AssemblyAI frames are translated into Flux `TurnInfo` frames (see
// soniox.ts, assemblyai.ts), so clients handle those lanes with their Flux
// parser.

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const deepgramApiKey = Deno.env.get("DEEPGRAM_API_KEY") || "";
const sonioxApiKey = Deno.env.get("SONIOX_API_KEY") || "";
const assemblyAIApiKey = Deno.env.get("ASSEMBLYAI_API_KEY") || "";

function parseEngine(value: string | null): Engine {
  return value === "nova3" || value === "soniox" || value === "assemblyai" ||
      value === "assemblyai-english"
    ? value
    : "flux";
}

// AssemblyAI limits NEW sessions per minute for the whole account (5 on the
// free tier, 100+ on paid), and a refused lane only learns that after it has
// asked. Once one is refused, this worker sends AssemblyAI lanes to Soniox for
// a minute, decided before the lease so the user is billed for the engine that
// really ran. Per worker, so another worker may still try and be refused once.
const ASSEMBLYAI_BACKOFF_MS = 60_000;
let assemblyAIBlockedUntil = 0;
const assemblyAIAvailable = () => assemblyAIApiKey !== "" && Date.now() >= assemblyAIBlockedUntil;
// This project is currently on Supabase Free (150s worker wall-clock limit).
// End the socket well before that ceiling so lease finalization can run.
const MAX_SESSION_MS = 110 * 1000;
const MAX_AUDIO_FRAME_BYTES = 16_384;
const MAX_BUFFERED_BYTES = 512 * 1024;

const json = jsonResponder({ "Content-Type": "application/json" });

function deepgramURL(
  engine: "flux" | "nova3",
  model: string,
  language: string,
): string {
  const url = new URL(
    engine === "nova3"
      ? "wss://api.deepgram.com/v1/listen"
      : "wss://api.deepgram.com/v2/listen",
  );
  url.searchParams.set("model", model);
  url.searchParams.set("encoding", "linear16");
  url.searchParams.set("sample_rate", "16000");
  if (engine === "nova3") {
    // Already resolved by the caller (`multi` or the language itself): see
    // nova-language.ts.
    url.searchParams.set("language", language);
    url.searchParams.set("interim_results", "true");
    url.searchParams.set("endpointing", "500");
    url.searchParams.set("utterance_end_ms", "1000");
    url.searchParams.set("punctuate", "true");
    url.searchParams.set("smart_format", "true");
    url.searchParams.set("vad_events", "true");
  } else {
    url.searchParams.set("eot_threshold", "0.7");
    url.searchParams.set("eager_eot_threshold", "0.5");
    url.searchParams.set("eot_timeout_ms", "1800");
    if (model === "flux-general-multi" && language !== "auto") {
      url.searchParams.set("language_hint", language);
    }
  }
  return url.toString();
}

function openProviderSocket(
  engine: Engine,
  model: string,
  language: string,
  diarization = false,
  keyterms: readonly string[] = [],
  assemblyAIToken = "",
): WebSocket {
  if (isAssemblyAI(engine)) {
    return new WebSocket(assemblyAIURL(model, language, diarization, keyterms, assemblyAIToken));
  }
  if (engine === "soniox") {
    // Soniox authenticates the connection itself (protocols list); the first
    // message is only the stream config.
    const socket = new WebSocket(SONIOX_URL, sonioxProtocols(sonioxApiKey));
    socket.addEventListener("open", () => {
      socket.send(sonioxConfig(language, diarization, keyterms));
    }, { once: true });
    return socket;
  }
  return new WebSocket(deepgramURL(engine, model, language), [
    "token",
    deepgramApiKey,
  ]);
}

Deno.serve(async (request) => {
  // The client captures throughout authentication as well as lease admission.
  // Include both in the audio budget when its buffered frames arrive at once.
  const startedAt = Date.now();
  if (request.headers.get("upgrade")?.toLowerCase() !== "websocket") {
    return json({ error: "WebSocket upgrade required" }, 426);
  }
  const input = new URL(request.url);
  const language = (input.searchParams.get("language") || "en").toLowerCase()
    .slice(0, 8);
  // A Flux lane asked for a language Flux rejects (HTTP 400) rides on Soniox.
  const engine = engineForLanguage(parseEngine(input.searchParams.get("engine")), language, assemblyAIAvailable());
  if (engine === "soniox" ? !sonioxApiKey : isAssemblyAI(engine) ? !assemblyAIApiKey : !deepgramApiKey) {
    return json({ error: `${engine} is not configured` }, 503);
  }

  const token = (request.headers.get("authorization") || "")
    .replace(/^Bearer\s+/i, "")
    .trim();
  if (!token) return json({ error: "Missing bearer token" }, 401);

  // Stage timings: a slow first connect delays the whole live transcript,
  // so each stage is logged to attribute it.
  const timingStart = performance.now();
  const timingMarks: string[] = [];
  const mark = (stage: string) =>
    timingMarks.push(`${stage};dur=${Math.round(performance.now() - timingStart)}`);

  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  // Verified locally against the cached JWKS, not the Auth server: see
  // session-auth.ts for why, and for the revocation tradeoff.
  const session = await verifiedSessionUserId(supabase.auth, token);
  mark("auth");
  if ("refusal" in session) {
    console.warn(`REFUSED flux-relay auth ${session.refusal}`);
    return json({ error: "Invalid session" }, 401);
  }
  const userId = session.userId;

  const lane = input.searchParams.get("lane") === "system-audio"
    ? "system-audio"
    : "microphone";
  const model = engine === "assemblyai"
    ? ASSEMBLYAI_PRO_LEASE_MODEL
    : engine === "assemblyai-english"
    ? ASSEMBLYAI_ENGLISH_LEASE_MODEL
    : engine === "soniox"
    ? SONIOX_LEASE_MODEL
    : engine === "nova3"
    ? "nova-3"
    : language === "en" || language.startsWith("en-")
    ? "flux-general-en"
    : "flux-general-multi";
  // Same as `model` except Nova-3, whose price depends on the language mode.
  const leaseModel = engine === "nova3" ? novaLeaseModel(language, lane) : model;
  // What the provider is asked to transcribe. Only Nova-3 has a choice to make.
  const providerLanguage = engine === "nova3" ? novaStreamingLanguage(language, lane) : language;

  // Vocabulary hints go to Soniox only. Deepgram bills Keyterm Prompting as a
  // separate add-on ($0.0013/min, ~20% on Flux), so Deepgram lanes rely on the
  // clients' free on-device correction instead (stt_vocabulary.rs). Soniox's
  // context costs about $0.0001 per stream for ten terms, inside the lease's
  // 1.20 cost buffer, so it is not charged to the user.
  // AssemblyAI's Pro model takes them free; its English model charges an
  // add-on, so only Pro gets them.
  const keyterms = engine === "soniox" || engine === "assemblyai"
    ? keytermsFromQuery(input.searchParams)
    : [];
  const diarization = input.searchParams.get("diarization") === "1";

  let healthRecorded = false;

  // AssemblyAI is reached with a short-lived token, minted here once the caller
  // is authenticated. If it cannot be minted the lane is refused before any
  // lease exists and the next attempt, with the provider backed off, rides on
  // Soniox.
  let assemblyAIToken = "";
  if (isAssemblyAI(engine)) {
    try {
      assemblyAIToken = await fetchAssemblyAIToken(assemblyAIApiKey, fetch);
    } catch (error) {
      console.error("PROVIDER INCIDENT PROVIDER_UNAVAILABLE — AssemblyAI token:", error);
      assemblyAIBlockedUntil = Date.now() + ASSEMBLYAI_BACKOFF_MS;
      return json({ error: "AssemblyAI is unavailable" }, 503);
    }
    mark("aai_token");
  }
  // Open the provider socket while the lease is admitted. The Deepgram
  // handshake (~0.8-1s) used to start only after auth + lease, on every
  // connect and every idle-lane resume, and the transcript waited for all
  // three in series. No audio is forwarded until the lease is granted; a
  // refused lease closes this socket before any audio is sent, so it is
  // never metered.
  let earlySocket: WebSocket | null = null;
  let earlyOpened = false;
  const earlyMessages: MessageEvent[] = [];
  try {
    earlySocket = openProviderSocket(engine, model, providerLanguage, diarization, keyterms, assemblyAIToken);
    earlySocket.onopen = () => {
      earlyOpened = true;
    };
    earlySocket.onmessage = (event) => {
      earlyMessages.push(event);
    };
  } catch (error) {
    console.error("Flux provider pre-connect failed:", error);
    earlySocket = null;
  }
  const discardEarlySocket = () => {
    if (earlySocket && earlySocket.readyState < WebSocket.CLOSING) {
      earlySocket.close(1000, "Admission refused");
    }
  };

  // One database call checks Free-tier eligibility and starts the lease, in
  // that order and in one transaction: refusing after the lease would bill its
  // minimum. They were two calls in a row, and a stalled database host made
  // each one wait seconds.
  const started = await MeteredLease.start(
    supabase,
    { userId, model: leaseModel, lane, deviceId: request.headers.get(DEVICE_ID_HEADER) ?? "" },
    engine,
  );
  mark("lease");
  if (started.kind === "free_refused") {
    discardEarlySocket();
    console.warn(`REFUSED free tier user=${userId} reason=${started.reason}`);
    const refusal = freeTierRefusalForReason(started.reason);
    return json(refusal.body, refusal.status);
  }
  if (started.kind === "error") {
    discardEarlySocket();
    const leaseError = started.error;
    const failure = classifyLeaseAdmissionFailure(
      leaseError.code,
      leaseError.message,
      engine,
    );
    console.warn(
      `REFUSED flux-relay lease user=${userId} lane=${lane} ` +
        `status=${failure.status} ${leaseError.code}: ${leaseError.message}`,
    );
    return json({ error: failure.error }, failure.status);
  }
  if (started.kind === "refused") {
    const row = started.row;
    console.warn(
      `REFUSED flux-relay credits user=${userId} lane=${lane} ` +
        `used=${row?.credits_used} limit=${row?.credit_limit} reserve=${row?.reserved_credits}`,
    );
    discardEarlySocket();
    return json({
      error: "Usage limit exceeded",
      code: CREDITS_EXHAUSTED,
      upgrade_required: true,
    }, 429);
  }

  let upstream: WebSocket | null = null;
  // Count pre-roll from request arrival: the client keeps capturing while auth,
  // admission and the lease are set up (seen taking 4s), then flushes it at once.
  const audioBudget = new AudioBudget(startedAt);
  let relayClosed = false;

  const finalize = () => started.lease.finalize(() => audioBudget.audioSeconds);

  let client: WebSocket;
  let response: Response;
  try {
    const upgraded = Deno.upgradeWebSocket(request, { idleTimeout: 0 });
    client = upgraded.socket;
    response = upgraded.response;
  } catch (error) {
    console.error("Flux client upgrade failed:", error);
    discardEarlySocket();
    await finalize();
    return json({ error: "WebSocket upgrade failed" }, 400);
  }

  const pendingAudio = new BoundedAudioFrameBuffer(MAX_BUFFERED_BYTES);
  const sonioxTranslator = engine === "soniox"
    ? new SonioxTurnTranslator()
    : null;
  const assemblyAITranslator = isAssemblyAI(engine) ? new AssemblyAITurnTranslator() : null;
  const closeRelay = (code: number, reason: string) => {
    relayClosed = true;
    closeQuietly(client, code, reason);
    closeQuietly(upstream, code, reason);
    // Settle the lease whichever way the close went; finalize is idempotent.
    void finalize();
  };

  const recordHealth = async (status: "ok" | "error", errorCode?: string) => {
    if (healthRecorded && status === "ok") return;
    if (status === "ok") healthRecorded = true;
    const { error } = await supabase.from("provider_health_events").insert({
      component: "flux-relay",
      provider: engine === "soniox" ? "Soniox" : isAssemblyAI(engine) ? "AssemblyAI" : "Deepgram",
      model,
      status,
      latency_ms: Date.now() - startedAt,
      error_code: errorCode || null,
    });
    if (error) console.error("Flux health telemetry failed:", error.message);
  };

  // Soniox ends a stream with an empty text frame, then answers with what it
  // had not finalized and `finished`. Closing the socket instead dropped the
  // last words of every renewed session. Audio stops while it drains.
  let endingStream = false;
  const SONIOX_DRAIN_MS = 1_500;
  const lifetime = setTimeout(() => {
    if (engine === "soniox" && upstream?.readyState === WebSocket.OPEN) {
      endingStream = true;
      try {
        upstream.send("");
        setTimeout(() => closeRelay(1000, "Session renewal required"), SONIOX_DRAIN_MS);
        return;
      } catch {
        // Fall through to the plain close.
      }
    }
    closeRelay(1000, "Session renewal required");
  }, MAX_SESSION_MS);

  // Authentication and metered/concurrency admission complete before the
  // upgrade. `pendingAudio` still preserves the first words while the upstream
  // provider socket is opening.
  client.onopen = () => {
    client.send(JSON.stringify({ type: "Connected", source: "relay" }));
  };

  // Latency trace: speech energy arriving from the client vs. the first
  // transcript words going back, per socket.
  let firstLoudFrameAt: number | null = null;
  let transcriptLogged = false;
  const frameIsLoud = (frame: ArrayBuffer): boolean => {
    const pcm = new Int16Array(frame, 0, Math.floor(frame.byteLength / 2));
    let peak = 0;
    for (let i = 0; i < pcm.length; i += 8) peak = Math.max(peak, Math.abs(pcm[i]));
    return peak > 1_500;
  };

  const handleClientFrame = async (event: MessageEvent) => {
    const frame = event.data instanceof ArrayBuffer
      ? event.data
      : event.data instanceof Blob
      ? await event.data.arrayBuffer()
      : null;
    if (relayClosed || endingStream || client.readyState !== WebSocket.OPEN) return;
    const bytes = frame?.byteLength ?? -1;
    if (!frame || bytes > MAX_AUDIO_FRAME_BYTES || !audioBudget.accept(bytes, Date.now())) {
      // Say why. A socket that dies a second after opening was silent in the
      // logs, which is how this went unexplained for weeks.
      console.warn(
        `REJECTED flux-relay audio lane=${lane} engine=${engine} bytes=${bytes} ` +
          `accepted=${audioBudget.acceptedSeconds.toFixed(2)}s ` +
          `sinceStart=${Date.now() - startedAt}ms`,
      );
      closeRelay(1008, "Invalid or excessive audio frame");
      return;
    }

    if (firstLoudFrameAt === null && frameIsLoud(frame)) {
      firstLoudFrameAt = performance.now();
    }
    if (!upstream || upstream.readyState === WebSocket.CONNECTING) {
      if (!pendingAudio.enqueue(frame)) {
        closeRelay(1009, "Provider startup buffer exceeded");
      }
      return;
    }
    if (
      upstream.readyState !== WebSocket.OPEN ||
      upstream.bufferedAmount > MAX_BUFFERED_BYTES
    ) {
      closeRelay(1011, "Transcription provider unavailable");
      return;
    }
    upstream.send(frame);
    audioBudget.forwarded(frame.byteLength);
  };

  // WebSocket messages can arrive while a Blob is being converted. Serialize
  // the small handler chain so the first frames cannot be reordered.
  let clientFrameChain = Promise.resolve();
  client.onmessage = (event) => {
    clientFrameChain = clientFrameChain
      .then(() => handleClientFrame(event))
      .catch((error) => {
        console.error("Flux client frame handling failed:", error);
        closeRelay(1011, "Invalid client frame");
      });
  };
  client.onclose = () => {
    relayClosed = true;
    clearTimeout(lifetime);
    if (upstream && upstream.readyState < WebSocket.CLOSING) {
      upstream.close(1000, "Client closed");
    }
    void finalize();
  };
  client.onerror = () => {
    // A client error is terminal. Closing both sockets lets `onclose` clear the
    // lifetime timer and finalize the metered lease immediately.
    closeRelay(1011, "Client error");
  };

  const startProvider = async () => {
    try {
      upstream = earlySocket ??
        openProviderSocket(engine, model, providerLanguage, diarization, keyterms, assemblyAIToken);
    } catch (error) {
      console.error("Flux provider startup failed:", error);
      closeRelay(1011, "Transcription provider could not be initialized");
      await finalize();
      return;
    }

    const onUpstreamOpen = () => {
      mark("upstream_open");
      console.log(`timing flux-relay ${engine} ${lane} ${timingMarks.join(",")} keyterms=${keyterms.length}`);
      // Nova authenticates during the HTTP upgrade. Unlike Flux it sends no
      // Connected frame; Metadata is a shutdown summary, not startup readiness.
      // This also covers silent lanes and sockets opened during admission.
      if (engine === "nova3") void recordHealth("ok");
      for (const frame of pendingAudio.drain()) {
        if (relayClosed || upstream?.readyState !== WebSocket.OPEN) break;
        upstream.send(frame);
        audioBudget.forwarded(frame.byteLength);
      }
    };
    upstream.onopen = onUpstreamOpen;
    // Turn-boundary telemetry for Soniox. Only the event and the final
    // character are logged — never transcript text.
    const logSonioxTurnEvent = (frame: string) => {
      if (!frame.includes('"event":"EagerEndOfTurn"') &&
          !frame.includes('"event":"TurnResumed"') &&
          !frame.includes('"event":"EndOfTurn"')) return;
      const { event, transcript } = JSON.parse(frame);
      const last = typeof transcript === "string" ? transcript.trim().slice(-1) : "";
      const ending = /[\p{L}\p{N}]/u.test(last) ? "word" : last || "none";
      console.log(`soniox ${lane} ${event} ending=${ending}`);
    };
    const forward = (data: string) => {
      if (!transcriptLogged && firstLoudFrameAt !== null &&
          /"transcript":"[^"]/.test(data)) {
        transcriptLogged = true;
        console.log(
          `timing flux-relay ${engine} ${lane} first_transcript;dur=${
            Math.round(performance.now() - firstLoudFrameAt)
          } since first speech frame`,
        );
      }
      client.send(data);
    };
    upstream.onmessage = (event) => {
      if (client.readyState !== WebSocket.OPEN) return;
      if (
        typeof event.data !== "string" || event.data.length > 1_000_000 ||
        client.bufferedAmount > MAX_BUFFERED_BYTES
      ) {
        closeRelay(1011, "Invalid provider frame");
        return;
      }
      if (sonioxTranslator) {
        const translated = sonioxTranslator.translate(event.data);
        if (translated.kind === "error") {
          console.error(
            `PROVIDER INCIDENT ${translated.code} — Soniox / ${model} (${translated.providerCode}): ${translated.message}`,
          );
          void recordUpstreamFailure(translated.code);
          closeRelay(1011, "Transcription provider unavailable");
          return;
        }
        if (!healthRecorded) {
          // Soniox has no Connected frame; its first valid response is the
          // proof the key, balance and model were accepted.
          void recordHealth("ok");
          client.send(JSON.stringify({ type: "Connected", source: "provider" }));
        }
        for (const frame of translated.frames) {
          logSonioxTurnEvent(frame);
          forward(frame);
        }
        if (translated.finished) closeRelay(1000, "Session renewal required");
        return;
      }
      if (assemblyAITranslator) {
        const translated = assemblyAITranslator.translate(event.data);
        if (translated.kind === "error") {
          console.error(
            `PROVIDER INCIDENT ${translated.code} — AssemblyAI / ${model} (${translated.providerCode}): ${translated.message}`,
          );
          if (translated.code === "PROVIDER_RATE_LIMITED") {
            assemblyAIBlockedUntil = Date.now() + ASSEMBLYAI_BACKOFF_MS;
          }
          void recordUpstreamFailure(translated.code);
          closeRelay(1011, "Transcription provider unavailable");
          return;
        }
        if (translated.ready && !healthRecorded) {
          // `Begin` is the proof the key, balance and model were accepted.
          void recordHealth("ok");
          client.send(JSON.stringify({ type: "Connected", source: "provider" }));
        }
        for (const frame of translated.frames) forward(frame);
        return;
      }
      try {
        const frame = JSON.parse(event.data);
        if (frame?.type === "Connected" || (engine === "nova3" &&
          ["Results", "SpeechStarted", "UtteranceEnd"].includes(frame?.type))) {
          void recordHealth("ok");
        }
      } catch {
        // Frame validity is enforced by the desktop parser; telemetry only needs
        // the provider's explicit Connected event.
      }
      forward(event.data);
    };
    // A socket that never reached `Connected` tells us nothing about WHY. Ask
    // Deepgram's management API, so an exhausted balance or a dead key is
    // recorded as the incident it is instead of a generic dropped connection.
    // The probe is cached and runs only after the socket has already failed, so
    // it cannot slow down a working session.
    // `onerror` is normally followed by `onclose`; record the failure once so
    // one dead socket counts as one incident rather than two.
    let failureRecorded = false;
    async function recordUpstreamFailure(fallback: string) {
      if (failureRecorded || healthRecorded || relayClosed) return;
      failureRecorded = true;
      if (engine === "soniox" || isAssemblyAI(engine)) {
        await recordHealth("error", fallback);
        return;
      }
      const code = await classifyDeepgramOutage(deepgramApiKey).catch(() =>
        null
      );
      if (
        code === "PROVIDER_OUT_OF_CREDIT" || code === "PROVIDER_AUTH_FAILED"
      ) {
        // Loud, because this one does not resolve on its own.
        console.error(`PROVIDER INCIDENT ${code} — Deepgram / ${model}`);
      }
      await recordHealth("error", code ?? fallback);
    }


    upstream.onerror = () => {
      void recordUpstreamFailure("UPSTREAM_SOCKET_ERROR");
      closeRelay(1011, "Transcription provider unavailable");
    };
    upstream.onclose = (event) => {
      // AssemblyAI closes 1008 when the account is over its new-sessions limit
      // (or the key or balance is refused): stop sending lanes there for now.
      if (isAssemblyAI(engine) && !healthRecorded && event.code === 1008) {
        assemblyAIBlockedUntil = Date.now() + ASSEMBLYAI_BACKOFF_MS;
      }
      if (!healthRecorded && !relayClosed) {
        void recordUpstreamFailure("UPSTREAM_CLOSED_BEFORE_READY");
      }
      clearTimeout(lifetime);
      if (client.readyState === WebSocket.OPEN) {
        closeQuietly(client, 1012, "Transcription stream ended");
      }
      void finalize();
    };

    // The pre-connected socket may already be open, or have delivered its
    // first provider frames, before these handlers were attached.
    if (upstream === earlySocket) {
      if (earlyOpened && upstream.readyState === WebSocket.OPEN) onUpstreamOpen();
      const socket = upstream;
      const replay = () => {
        for (const event of earlyMessages.splice(0)) socket.onmessage?.(event);
      };
      if (client.readyState === WebSocket.OPEN) replay();
      else client.addEventListener("open", replay, { once: true });
      if (upstream.readyState >= WebSocket.CLOSING) {
        void recordUpstreamFailure("UPSTREAM_CLOSED_BEFORE_READY");
        closeRelay(1011, "Transcription provider unavailable");
        return;
      }
    }
  };
  void startProvider();

  const closed = new Promise<void>((resolve) => {
    const complete = () => resolve();
    client.addEventListener("close", complete, { once: true });
  });
  // A close event is not guaranteed when an intermediary disappears. Always
  // settle the waitUntil task shortly after the enforced socket lifetime so a
  // dead connection cannot pin worker capacity indefinitely.
  let hardStop: ReturnType<typeof setTimeout> | undefined;
  const lifecycleDeadline = new Promise<void>((resolve) => {
    hardStop = setTimeout(resolve, MAX_SESSION_MS + 5_000);
  });
  const lifecycle = Promise.race([closed, lifecycleDeadline]).finally(
    async () => {
      clearTimeout(lifetime);
      if (hardStop !== undefined) clearTimeout(hardStop);
      if (client.readyState < WebSocket.CLOSING) {
        client.close(1000, "Relay lifecycle ended");
      }
      if (upstream && upstream.readyState < WebSocket.CLOSING) {
        upstream.close(1000, "Relay lifecycle ended");
      }
      await finalize();
    },
  );
  (globalThis as any).EdgeRuntime?.waitUntil?.(lifecycle);
  return response;
});
