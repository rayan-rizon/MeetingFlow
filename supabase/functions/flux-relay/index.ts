import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { AudioBudget } from "./audio-budget.ts";
import { closeQuietly } from "./ws-close.ts";
import { novaLeaseModel, novaStreamingLanguage } from "./nova-language.ts";
import { BoundedAudioFrameBuffer } from "./frame-buffer.ts";
import { keytermsFromQuery } from "./keyterms.ts";
import { classifyLeaseAdmissionFailure } from "./lease-admission.ts";
import { classifyDeepgramOutage } from "./provider-status.ts";
import { verifiedSessionUserId } from "./session-auth.ts";
import { DEVICE_ID_HEADER, freeTierRefusal } from "../_shared/free-tier.ts";
import {
  SONIOX_LEASE_MODEL,
  SONIOX_URL,
  sonioxConfig,
  SonioxTurnTranslator,
} from "./soniox.ts";

// Authenticated, metered WebSocket relay for streaming STT: Deepgram Flux,
// Deepgram Nova-3, and Soniox. All stay behind this relay so the permanent
// provider key and usage lease never reach the desktop client. Soniox frames
// are translated into Flux `TurnInfo` frames (see soniox.ts), so clients
// handle a Soniox lane with their Flux parser.

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const deepgramApiKey = Deno.env.get("DEEPGRAM_API_KEY") || "";
const sonioxApiKey = Deno.env.get("SONIOX_API_KEY") || "";

type Engine = "flux" | "nova3" | "soniox";

function parseEngine(value: string | null): Engine {
  return value === "nova3" || value === "soniox" ? value : "flux";
}
// This project is currently on Supabase Free (150s worker wall-clock limit).
// End the socket well before that ceiling so lease finalization can run.
const MAX_SESSION_MS = 110 * 1000;
const MAX_AUDIO_FRAME_BYTES = 16_384;
const MAX_BUFFERED_BYTES = 512 * 1024;
const FINALIZE_RETRY_DELAYS_MS = [0, 1_000, 3_000];

function json(body: unknown, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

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
    // `multi` (code-switching) where it covers the meeting language, else the
    // language itself — see nova-language.ts.
    url.searchParams.set("language", novaStreamingLanguage(language));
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
): WebSocket {
  if (engine === "soniox") {
    // Soniox authenticates in the first message, sent on open.
    const socket = new WebSocket(SONIOX_URL);
    socket.addEventListener("open", () => {
      socket.send(sonioxConfig(sonioxApiKey, language, diarization, keyterms));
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
  const engine = parseEngine(input.searchParams.get("engine"));
  if (engine === "soniox" ? !sonioxApiKey : !deepgramApiKey) {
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
  const language = (input.searchParams.get("language") || "en").toLowerCase()
    .slice(0, 8);
  const model = engine === "soniox"
    ? SONIOX_LEASE_MODEL
    : engine === "nova3"
    ? "nova-3"
    : language === "en" || language.startsWith("en-")
    ? "flux-general-en"
    : "flux-general-multi";
  // Same as `model` except Nova-3, whose price depends on the language mode.
  const leaseModel = engine === "nova3" ? novaLeaseModel(language) : model;

  // Vocabulary hints go to Soniox only. Deepgram bills Keyterm Prompting as a
  // separate add-on ($0.0013/min, ~20% on Flux), so Deepgram lanes rely on the
  // clients' free on-device correction instead (stt_vocabulary.rs). Soniox's
  // context costs about $0.0001 per stream for ten terms, inside the lease's
  // 1.20 cost buffer, so it is not charged to the user.
  const keyterms = engine === "soniox" ? keytermsFromQuery(input.searchParams) : [];
  const diarization = input.searchParams.get("diarization") === "1";

  let finalizationPromise: Promise<void> | null = null;
  let healthRecorded = false;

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
    earlySocket = openProviderSocket(engine, model, language, diarization, keyterms);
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

  // Before the lease: refusing after it would bill the lease's minimum.
  const freeRefusal = await freeTierRefusal(
    supabase,
    userId,
    request.headers.get(DEVICE_ID_HEADER),
  );
  mark("free-tier");
  if (freeRefusal) {
    discardEarlySocket();
    return json(freeRefusal.body, freeRefusal.status);
  }

  const { data: leaseRows, error: leaseError } = await supabase.rpc(
    "start_deepgram_stream_usage_lease",
    {
      p_user_id: userId,
      p_model: leaseModel,
      p_lane_count: 1,
      p_lane: lane,
    },
  );
  mark("lease");
  if (leaseError) {
    discardEarlySocket();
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
  const lease = leaseRows?.[0];
  if (!lease?.allowed || !lease?.lease_id) {
    console.warn(
      `REFUSED flux-relay credits user=${userId} lane=${lane} ` +
        `used=${lease?.credits_used} limit=${lease?.credit_limit} reserve=${lease?.reserved_credits}`,
    );
    discardEarlySocket();
    return json({
      error: "Usage limit exceeded",
      code: "credits_exhausted",
      upgrade_required: true,
    }, 429);
  }

  const leaseId: string = lease.lease_id;
  let upstream: WebSocket | null = null;
  // Count pre-roll from request arrival: the client keeps capturing while auth,
  // admission and the lease are set up (seen taking 4s), then flushes it at once.
  const audioBudget = new AudioBudget(startedAt);
  let relayClosed = false;

  const finalize = (): Promise<void> => {
    if (finalizationPromise) return finalizationPromise;
    finalizationPromise = (async () => {
      // A single failed finalize (a statement timeout while the database was
      // slow, seen 2026-09-27) left the lease active until it expired; the next
      // connection then billed the whole 120s reservation instead of the
      // seconds actually streamed. Finalize is idempotent — it returns early
      // once the lease is no longer active — so retrying is safe.
      for (const delayMs of FINALIZE_RETRY_DELAYS_MS) {
        if (delayMs > 0) await new Promise((r) => setTimeout(r, delayMs));
        const { error } = await supabase.rpc(
          "finalize_deepgram_stream_usage_lease",
          {
            p_user_id: userId,
            p_lease_id: leaseId,
            p_audio_seconds: audioBudget.audioSeconds,
          },
        );
        if (!error) return;
        console.error(
          `Stream lease finalization failed (${engine}, attempt after ${delayMs}ms):`,
          error.message,
        );
      }
    })();
    return finalizationPromise;
  };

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
      provider: engine === "soniox" ? "Soniox" : "Deepgram",
      model,
      status,
      latency_ms: Date.now() - startedAt,
      error_code: errorCode || null,
    });
    if (error) console.error("Flux health telemetry failed:", error.message);
  };

  const lifetime = setTimeout(() => {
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
    if (relayClosed || client.readyState !== WebSocket.OPEN) return;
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
      upstream = earlySocket ?? openProviderSocket(engine, model, language, diarization, keyterms);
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
      if (engine === "soniox") {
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
    upstream.onclose = () => {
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
