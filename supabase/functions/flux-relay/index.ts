import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  type Engine,
  engineForLanguage,
  isAssemblyAI,
} from "./flux-language.ts";
import {
  ASSEMBLYAI_ENGLISH_LEASE_MODEL,
  ASSEMBLYAI_PRO_LEASE_MODEL,
  fetchAssemblyAIToken,
} from "./assemblyai.ts";
import { novaLeaseModel, novaStreamingLanguage } from "./nova-language.ts";
import { keytermsFromQuery } from "./keyterms.ts";
import { classifyLeaseAdmissionFailure } from "./lease-admission.ts";
import { verifiedSessionUserId } from "./session-auth.ts";
import {
  DEVICE_ID_HEADER,
  freeTierRefusalForReason,
} from "../_shared/free-tier.ts";
import { SONIOX_LEASE_MODEL } from "./soniox.ts";
import { createRelayProvider } from "./relay-provider.ts";
import { RelaySession } from "./relay-session.ts";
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
const assemblyAIAvailable = () =>
  assemblyAIApiKey !== "" && Date.now() >= assemblyAIBlockedUntil;
const json = jsonResponder({ "Content-Type": "application/json" });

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
  const engine = engineForLanguage(
    parseEngine(input.searchParams.get("engine")),
    language,
    assemblyAIAvailable(),
  );
  if (
    engine === "soniox"
      ? !sonioxApiKey
      : isAssemblyAI(engine)
      ? !assemblyAIApiKey
      : !deepgramApiKey
  ) {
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
    timingMarks.push(
      `${stage};dur=${Math.round(performance.now() - timingStart)}`,
    );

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
  const leaseModel = engine === "nova3"
    ? novaLeaseModel(language, lane)
    : model;
  // What the provider is asked to transcribe. Only Nova-3 has a choice to make.
  const providerLanguage = engine === "nova3"
    ? novaStreamingLanguage(language, lane)
    : language;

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

  // AssemblyAI is reached with a short-lived token, minted here once the caller
  // is authenticated. If it cannot be minted the lane is refused before any
  // lease exists and the next attempt, with the provider backed off, rides on
  // Soniox.
  let assemblyAIToken = "";
  if (isAssemblyAI(engine)) {
    try {
      assemblyAIToken = await fetchAssemblyAIToken(assemblyAIApiKey, fetch);
    } catch (error) {
      console.error(
        "PROVIDER INCIDENT PROVIDER_UNAVAILABLE — AssemblyAI token:",
        error,
      );
      assemblyAIBlockedUntil = Date.now() + ASSEMBLYAI_BACKOFF_MS;
      return json({ error: "AssemblyAI is unavailable" }, 503);
    }
    mark("aai_token");
  }
  const provider = createRelayProvider({
    engine,
    model,
    language: providerLanguage,
    lane,
    diarization,
    keyterms,
    assemblyAIToken,
    keys: { deepgram: deepgramApiKey, soniox: sonioxApiKey },
  }, {
    blockAssemblyAI: () => {
      assemblyAIBlockedUntil = Date.now() + ASSEMBLYAI_BACKOFF_MS;
    },
  });
  const relay = new RelaySession({ engine, model, lane, startedAt }, {
    provider,
    upgrade: (req) => Deno.upgradeWebSocket(req, { idleTimeout: 0 }),
    waitUntil: (work) => {
      (globalThis as { EdgeRuntime?: { waitUntil(work: Promise<void>): void } })
        .EdgeRuntime?.waitUntil(work);
    },
    mark: (stage) => {
      mark(stage);
      console.log(
        `timing flux-relay ${engine} ${lane} ${
          timingMarks.join(",")
        } keyterms=${keyterms.length}`,
      );
    },
    recordHealth: async (status, errorCode) => {
      const { error } = await supabase.from("provider_health_events").insert({
        component: "flux-relay",
        provider: provider.name,
        model,
        status,
        latency_ms: Date.now() - startedAt,
        error_code: errorCode || null,
      });
      if (error) console.error("Flux health telemetry failed:", error.message);
    },
  });
  return relay.run(request, async () => {
    // One database call checks Free-tier eligibility and starts the lease, in
    // that order and in one transaction: refusing after the lease would bill its
    // minimum. They were two calls in a row, and a stalled database host made
    // each one wait seconds.
    const started = await MeteredLease.start(
      supabase,
      {
        userId,
        model: leaseModel,
        lane,
        deviceId: request.headers.get(DEVICE_ID_HEADER) ?? "",
      },
      engine,
    );
    mark("lease");
    if (started.kind === "free_refused") {
      console.warn(`REFUSED free tier user=${userId} reason=${started.reason}`);
      const refusal = freeTierRefusalForReason(started.reason);
      return json(refusal.body, refusal.status);
    }
    if (started.kind === "error") {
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
      return json({
        error: "Usage limit exceeded",
        code: CREDITS_EXHAUSTED,
        upgrade_required: true,
      }, 429);
    }

    return started.lease;
  });
});
