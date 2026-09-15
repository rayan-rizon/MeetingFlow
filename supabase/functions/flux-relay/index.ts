import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { BoundedAudioFrameBuffer } from "./frame-buffer.ts";
import { classifyDeepgramOutage } from "./provider-status.ts";

// Authenticated, metered WebSocket relay for Deepgram streaming STT. Flux and
// Nova-3 use different provider protocols, but both stay behind this relay so
// the permanent provider key and usage lease never reach the desktop client.

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const deepgramApiKey = Deno.env.get("DEEPGRAM_API_KEY") || "";
// This project is currently on Supabase Free (150s worker wall-clock limit).
// End the socket well before that ceiling so lease finalization can run.
const MAX_SESSION_MS = 110 * 1000;
const MAX_AUDIO_FRAME_BYTES = 16_384;
const MAX_BUFFERED_BYTES = 512 * 1024;

function json(body: unknown, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function deepgramURL(engine: "flux" | "nova3", model: string, language: string): string {
  const url = new URL(engine === "nova3"
    ? "wss://api.deepgram.com/v1/listen"
    : "wss://api.deepgram.com/v2/listen");
  url.searchParams.set("model", model);
  url.searchParams.set("encoding", "linear16");
  url.searchParams.set("sample_rate", "16000");
  if (engine === "nova3") {
    // `multi` is Nova's streaming code-switching mode. Do not force foreign
    // speech through an English decoder: that produces convincing but wrong
    // interim captions before a final transcript can correct them.
    url.searchParams.set("language", "multi");
    url.searchParams.set("interim_results", "true");
    url.searchParams.set("endpointing", "300");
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

Deno.serve(async (request) => {
  if (request.headers.get("upgrade")?.toLowerCase() !== "websocket") {
    return json({ error: "WebSocket upgrade required" }, 426);
  }
  if (!deepgramApiKey) return json({ error: "Flux is not configured" }, 503);

  const token = (request.headers.get("authorization") || "")
    .replace(/^Bearer\s+/i, "")
    .trim();
  if (!token) return json({ error: "Missing bearer token" }, 401);

  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: userData, error: userError } = await supabase.auth.getUser(token);
  if (userError || !userData.user) return json({ error: "Invalid session" }, 401);

  const input = new URL(request.url);
  const engine = input.searchParams.get("engine") === "nova3" ? "nova3" : "flux";
  const lane = input.searchParams.get("lane") === "system-audio" ? "system-audio" : "microphone";
  const language = (input.searchParams.get("language") || "en").toLowerCase().slice(0, 8);
  const model = engine === "nova3"
    ? "nova-3"
    : language === "en" || language.startsWith("en-")
      ? "flux-general-en"
      : "flux-general-multi";

  const startedAt = Date.now();
  let finalizationPromise: Promise<void> | null = null;
  let healthRecorded = false;
  let leaseId: string | null = null;
  let upstream: WebSocket | null = null;

  let client: WebSocket;
  let response: Response;
  try {
    const upgraded = Deno.upgradeWebSocket(request, { idleTimeout: 0 });
    client = upgraded.socket;
    response = upgraded.response;
  } catch (error) {
    console.error("Flux client upgrade failed:", error);
    return json({ error: "WebSocket upgrade failed" }, 400);
  }

  const finalize = (): Promise<void> => {
    if (finalizationPromise || !leaseId) return finalizationPromise ?? Promise.resolve();
    finalizationPromise = (async () => {
      const { error } = await supabase.rpc("finalize_deepgram_stream_usage_lease", {
        p_user_id: userData.user.id,
        p_lease_id: leaseId,
      });
      if (error) console.error("Flux lease finalization failed:", error.message);
    })();
    return finalizationPromise;
  };

  const pendingAudio = new BoundedAudioFrameBuffer(MAX_BUFFERED_BYTES);
  const closeRelay = (code: number, reason: string) => {
    if (client.readyState < WebSocket.CLOSING) client.close(code, reason);
    if (upstream && upstream.readyState < WebSocket.CLOSING) upstream.close(code, reason);
  };

  const recordHealth = async (status: "ok" | "error", errorCode?: string) => {
    if (healthRecorded && status === "ok") return;
    if (status === "ok") healthRecorded = true;
    const { error } = await supabase.from("provider_health_events").insert({
      component: "flux-relay",
      provider: "Deepgram",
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

  // The relay is ready to receive audio as soon as the authenticated client
  // upgrade completes. Provider admission and the metered lease continue in
  // the background, while `pendingAudio` preserves the first words instead of
  // silently dropping them during the provider handshake.
  client.onopen = () => {
    client.send(JSON.stringify({ type: "Connected", source: "relay" }));
  };

  const handleClientFrame = async (event: MessageEvent) => {
    const frame = event.data instanceof ArrayBuffer
      ? event.data
      : event.data instanceof Blob
        ? await event.data.arrayBuffer()
        : null;
    const bytes = frame?.byteLength ?? -1;
    if (!frame || bytes < 1 || bytes > MAX_AUDIO_FRAME_BYTES) {
      closeRelay(1008, "Invalid or excessive audio frame");
      return;
    }

    if (!upstream || upstream.readyState === WebSocket.CONNECTING) {
      if (!pendingAudio.enqueue(frame)) closeRelay(1009, "Provider startup buffer exceeded");
      return;
    }
    if (upstream.readyState !== WebSocket.OPEN || upstream.bufferedAmount > MAX_BUFFERED_BYTES) {
      closeRelay(1011, "Transcription provider unavailable");
      return;
    }
    upstream.send(frame);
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
    clearTimeout(lifetime);
    if (upstream && upstream.readyState < WebSocket.CLOSING) upstream.close(1000, "Client closed");
    void finalize();
  };
  client.onerror = () => {
    // A client error is terminal. Closing both sockets lets `onclose` clear the
    // lifetime timer and finalize the metered lease immediately.
    closeRelay(1011, "Client error");
  };

  const startProvider = async () => {
    try {
      const { data: leaseRows, error: leaseError } = await supabase.rpc("start_deepgram_stream_usage_lease", {
        p_user_id: userData.user.id,
        p_model: model,
        p_lane_count: 1,
        p_lane: lane,
      });
      const lease = leaseRows?.[0];
      if (leaseError) {
        // Verification is enforced inside the reservation the lease takes out,
        // so an already-upgraded client receives a clean close rather than a
        // delayed HTTP response that makes the first connection look hung.
        const reason = leaseError.code === "P0002" || /not verified/i.test(leaseError.message ?? "")
          ? "Confirm your email address to start live transcription."
          : leaseError.message?.includes("already active")
            ? `This ${engine === "nova3" ? "Nova-3" : "Flux"} lane is already active`
            : "Usage reservation failed";
        closeRelay(1013, reason);
        return;
      }
      if (!lease?.allowed || !lease?.lease_id) {
        closeRelay(1013, "Usage limit exceeded");
        return;
      }
      leaseId = lease.lease_id;
      if (client.readyState >= WebSocket.CLOSING) {
        await finalize();
        return;
      }

      upstream = new WebSocket(deepgramURL(engine, model, language), ["token", deepgramApiKey]);
    } catch (error) {
      console.error("Flux provider startup failed:", error);
      closeRelay(1011, "Transcription provider could not be initialized");
      await finalize();
      return;
    }

    upstream.onopen = () => {
      for (const frame of pendingAudio.drain()) {
        if (upstream?.readyState !== WebSocket.OPEN) break;
        upstream.send(frame);
      }
    };
    upstream.onmessage = (event) => {
      if (client.readyState !== WebSocket.OPEN) return;
      if (typeof event.data !== "string" || event.data.length > 1_000_000 || client.bufferedAmount > MAX_BUFFERED_BYTES) {
        closeRelay(1011, "Invalid provider frame");
        return;
      }
      try {
        const frame = JSON.parse(event.data);
      if (frame?.type === "Connected" || frame?.type === "Metadata") void recordHealth("ok");
      } catch {
        // Frame validity is enforced by the desktop parser; telemetry only needs
        // the provider's explicit Connected event.
      }
      client.send(event.data);
    };
    // A socket that never reached `Connected` tells us nothing about WHY. Ask
    // Deepgram's management API, so an exhausted balance or a dead key is
    // recorded as the incident it is instead of a generic dropped connection.
    // The probe is cached and runs only after the socket has already failed, so
    // it cannot slow down a working session.
    // `onerror` is normally followed by `onclose`; record the failure once so
    // one dead socket counts as one incident rather than two.
    let failureRecorded = false;
    const recordUpstreamFailure = async (fallback: string) => {
      if (failureRecorded || healthRecorded) return;
      failureRecorded = true;
      const code = await classifyDeepgramOutage(deepgramApiKey).catch(() => null);
      if (code === "PROVIDER_OUT_OF_CREDIT" || code === "PROVIDER_AUTH_FAILED") {
        // Loud, because this one does not resolve on its own.
        console.error(`PROVIDER INCIDENT ${code} — Deepgram / ${model}`);
      }
      await recordHealth("error", code ?? fallback);
    };

    upstream.onerror = () => {
      void recordUpstreamFailure("UPSTREAM_SOCKET_ERROR");
      closeRelay(1011, "Transcription provider unavailable");
    };
    upstream.onclose = () => {
      if (!healthRecorded) void recordUpstreamFailure("UPSTREAM_CLOSED_BEFORE_READY");
      clearTimeout(lifetime);
      if (client.readyState === WebSocket.OPEN) client.close(1012, "Transcription stream ended");
      void finalize();
    };
  };
  void startProvider();

  const closed = new Promise<void>((resolve) => {
    const complete = () => resolve();
    client.addEventListener("close", complete, { once: true });
  });
  // A close event is not guaranteed when an intermediary disappears. Always
  // settle the waitUntil task shortly after the enforced socket lifetime so a
  // dead connection cannot pin worker capacity indefinitely.
  let hardStop: number | undefined;
  const lifecycleDeadline = new Promise<void>((resolve) => {
    hardStop = setTimeout(resolve, MAX_SESSION_MS + 5_000);
  });
  const lifecycle = Promise.race([closed, lifecycleDeadline]).finally(async () => {
    clearTimeout(lifetime);
    if (hardStop !== undefined) clearTimeout(hardStop);
    if (client.readyState < WebSocket.CLOSING) client.close(1000, "Relay lifecycle ended");
    if (upstream && upstream.readyState < WebSocket.CLOSING) upstream.close(1000, "Relay lifecycle ended");
    await finalize();
  });
  (globalThis as any).EdgeRuntime?.waitUntil?.(lifecycle);
  return response;
});
