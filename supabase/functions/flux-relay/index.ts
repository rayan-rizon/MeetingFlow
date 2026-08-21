import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

// Authenticated, metered WebSocket relay for Deepgram Flux. The permanent
// provider key stays inside this function; clients can neither extract it nor
// use it to open unmetered sockets outside the app.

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

function deepgramURL(model: string, language: string): string {
  const url = new URL("wss://api.deepgram.com/v2/listen");
  url.searchParams.set("model", model);
  url.searchParams.set("encoding", "linear16");
  url.searchParams.set("sample_rate", "16000");
  url.searchParams.set("eot_threshold", "0.7");
  url.searchParams.set("eager_eot_threshold", "0.5");
  url.searchParams.set("eot_timeout_ms", "1800");
  if (model === "flux-general-multi") url.searchParams.set("language_hint", language);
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
  const lane = input.searchParams.get("lane") === "system-audio" ? "system-audio" : "microphone";
  const language = (input.searchParams.get("language") || "en").toLowerCase().slice(0, 8);
  const model = language === "en" || language.startsWith("en-")
    ? "flux-general-en"
    : "flux-general-multi";

  const { data: leaseRows, error: leaseError } = await supabase.rpc("start_flux_usage_lease", {
    p_user_id: userData.user.id,
    p_model: model,
    p_lane_count: 1,
    p_lane: lane,
  });
  const lease = leaseRows?.[0];
  if (leaseError) {
    // Verification is enforced inside the reservation the lease takes out, so
    // it surfaces here as well as on the AI proxy. Keep it distinguishable —
    // "confirm your email" and "you're out of credits" need different UI.
    if (leaseError.code === "P0002" || /not verified/i.test(leaseError.message ?? "")) {
      return json({
        error: "Confirm your email address to start live transcription.",
        verification_required: true,
      }, 403);
    }
    const conflict = leaseError.message?.includes("already active");
    return json({
      error: conflict ? "This audio lane is already active" : "Usage reservation failed",
      // A lane resuming from idle suspension can briefly race its own
      // finalization. Tell the client this is worth retrying rather than a
      // reason to fall back to the batch engine.
      retryable: conflict,
    }, conflict ? 409 : 503);
  }
  if (!lease?.allowed || !lease?.lease_id) {
    return json({
      error: "Usage limit exceeded",
      upgrade_required: true,
      credits_used: lease?.credits_used ?? 0,
      credits_limit: lease?.credit_limit ?? 0,
    }, 429);
  }

  const startedAt = Date.now();
  let finalizationPromise: Promise<void> | null = null;
  let healthRecorded = false;

  const finalize = (): Promise<void> => {
    if (finalizationPromise) return finalizationPromise;
    finalizationPromise = (async () => {
      const { error } = await supabase.rpc("finalize_flux_usage_lease", {
        p_user_id: userData.user.id,
        p_lease_id: lease.lease_id,
      });
      if (error) console.error("Flux lease finalization failed:", error.message);
    })();
    return finalizationPromise;
  };

  // Construct the provider socket before accepting the client upgrade. If the
  // runtime rejects a provider URL/protocol, return a normal debuggable HTTP
  // response instead of turning an already-created 101 response into an opaque
  // gateway 502.
  let upstream: WebSocket;
  try {
    upstream = new WebSocket(deepgramURL(model, language), ["token", deepgramApiKey]);
  } catch (error) {
    console.error("Flux upstream initialization failed:", error);
    await finalize();
    return json({ error: "Transcription provider could not be initialized" }, 502);
  }

  let client: WebSocket;
  let response: Response;
  try {
    const upgraded = Deno.upgradeWebSocket(request, { idleTimeout: 0 });
    client = upgraded.socket;
    response = upgraded.response;
  } catch (error) {
    console.error("Flux client upgrade failed:", error);
    upstream.close(1011, "Client upgrade failed");
    await finalize();
    return json({ error: "WebSocket upgrade failed" }, 400);
  }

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
    client.close(1000, "Session renewal required");
    upstream.close(1000, "Session renewal required");
  }, MAX_SESSION_MS);

  client.onmessage = async (event) => {
    if (upstream.readyState !== WebSocket.OPEN) return;
    const bytes = event.data instanceof ArrayBuffer
      ? event.data.byteLength
      : event.data instanceof Blob
        ? event.data.size
        : -1;
    if (bytes < 1 || bytes > MAX_AUDIO_FRAME_BYTES || upstream.bufferedAmount > MAX_BUFFERED_BYTES) {
      client.close(1008, "Invalid or excessive audio frame");
      upstream.close(1008, "Invalid or excessive audio frame");
      return;
    }
    upstream.send(event.data instanceof Blob ? await event.data.arrayBuffer() : event.data);
  };
  client.onclose = () => {
    clearTimeout(lifetime);
    if (upstream.readyState < WebSocket.CLOSING) upstream.close(1000, "Client closed");
    void finalize();
  };
  client.onerror = () => {
    if (upstream.readyState < WebSocket.CLOSING) upstream.close(1011, "Client error");
  };

  upstream.onmessage = (event) => {
    if (client.readyState !== WebSocket.OPEN) return;
    if (typeof event.data !== "string" || event.data.length > 1_000_000 || client.bufferedAmount > MAX_BUFFERED_BYTES) {
      client.close(1011, "Invalid provider frame");
      upstream.close(1011, "Invalid provider frame");
      return;
    }
    try {
      const frame = JSON.parse(event.data);
      if (frame?.type === "Connected") void recordHealth("ok");
    } catch {
      // Frame validity is enforced by the desktop parser; telemetry only needs
      // the provider's explicit Connected event.
    }
    client.send(event.data);
  };
  upstream.onerror = () => {
    void recordHealth("error", "UPSTREAM_SOCKET_ERROR");
    if (client.readyState === WebSocket.OPEN) client.close(1011, "Transcription provider unavailable");
  };
  upstream.onclose = () => {
    if (!healthRecorded) void recordHealth("error", "UPSTREAM_CLOSED_BEFORE_READY");
    clearTimeout(lifetime);
    if (client.readyState === WebSocket.OPEN) client.close(1012, "Transcription stream ended");
    void finalize();
  };

  const closed = new Promise<void>((resolve) => {
    const complete = () => resolve();
    client.addEventListener("close", complete, { once: true });
    upstream.addEventListener("close", complete, { once: true });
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
    if (upstream.readyState < WebSocket.CLOSING) upstream.close(1000, "Relay lifecycle ended");
    await finalize();
  });
  (globalThis as any).EdgeRuntime?.waitUntil?.(lifecycle);
  return response;
});
