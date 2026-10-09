import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { createModeratedOpenRouterSSEStream } from "./openrouter-stream.ts";
import { OPENROUTER_MAX_PRICE, reportedCostUSD } from "./openrouter-cost.ts";
import {
  ANSWER_MODELS,
  PRIMARY_ANSWER_MODEL,
  resolveAnswerRoute,
  VISION_MODEL,
} from "./answer-models.ts";
import { annotateResponseWithBudget } from "./response-budget.ts";
import { DEVICE_ID_HEADER, freeTierRefusal } from "../_shared/free-tier.ts";
import { parseWavDurationSeconds, wavDurationFloorSeconds } from "./wav-duration.ts";
import {
  buildJevDecisionRequest,
  JEV_DECISION_MODEL,
  normalizeJevDecisionResponse,
  validateLiveTurnDecisionPayload,
} from "./live-turn-decision.ts";
import { type ModerationVerdict, ScreenedInstructionCache } from "./instruction-screen.ts";
import {
  fetchWithDeadline,
  isOutboundRequestTimeout,
  OutboundRequestTimeoutError,
} from "../_shared/outbound-fetch.ts";

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const openaiApiKey = Deno.env.get("OPENAI_API_KEY") || "";
const openRouterApiKey = Deno.env.get("OPENROUTER_API_KEY") || "";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-request-type, x-model, x-streaming, x-audio-duration, x-language, x-request-priority, x-profile-id, x-capability, x-device-id",
  // The desktop reads these to pause speculation before it is ever rejected.
  "Access-Control-Expose-Headers": "x-budget-remaining, x-shed-background, retry-after",
};

// OpenRouter's JSON/base64 STT request holds several simultaneous copies of
// the payload.  Keep the raw input below 8 MiB to stay within Edge memory.
const MAX_STT_AUDIO_BYTES = 8 * 1024 * 1024;
// Longest clip this endpoint will transcribe, independent of byte size.
//
// Both desktop clients cap a batch utterance at 240,000 samples — exactly 15
// seconds at 16 kHz — so this is 4x the largest clip either one can produce.
// The byte cap alone does not bound cost: 8 MiB is ~17x a real 15-second
// payload, and a denser declared format stretches the same bytes further. This
// ceiling bounds what a single request can ever cost the provider, whatever the
// header claims, and is the backstop behind the recomputed duration itself.
const MAX_STT_AUDIO_SECONDS = 60;
const MAX_VISION_IMAGE_BYTES = 8 * 1024 * 1024;
const MAX_PROMPT_CHARACTERS = 120_000;
const MAX_SYSTEM_INSTRUCTION_CHARACTERS = 60_000;
const MAX_OUTPUT_TOKENS = 2_048;
const MAX_MODERATION_CHUNK_CHARACTERS = 12_000;
const MODERATION_DEADLINE_MS = 15_000;
const GENERATION_DEADLINE_MS = 90_000;
const STREAM_DEADLINE_MS = 120_000;
const WARMUP_DEADLINE_MS = 8_000;
const MAX_WARMUP_INSTRUCTION_CHARACTERS = 60_000;
const TRANSCRIPTION_DEADLINE_MS = 90_000;
const DECISION_DEADLINE_MS = 5_000;

// Checked *after* `resolveAnswerRoute`, which maps the retired `gemini_*` and
// `openai_vision` types older app builds still send onto these.
const ALLOWED_REQUEST_TYPES = new Set([
  "openai_stt",
  "openrouter_stt",
  "openrouter_generate",
  "openrouter_stream",
  "openrouter_vision",
  "openrouter_decision",
  "openrouter_warmup",
]);
const STT_REQUEST_TYPES = new Set(["openai_stt", "openrouter_stt"]);
const VISION_REQUEST_TYPES = new Set(["openrouter_vision"]);
const ALLOWED_VISION_IMAGE_MIME_TYPES = new Set([
  "image/jpeg",
  "image/png",
  "image/webp",
  "image/gif",
]);
// This mirrors the languages selectable in both native clients.  Omit an
// absent or automatic preference so the provider can auto-detect; never turn
// an arbitrary three-letter value such as `auto` into an invalid two-letter
// provider code.
const OPENROUTER_STT_LANGUAGE_CODES = new Set([
  "ar", "bn", "da", "de", "en", "es", "fi", "fr", "hi", "it",
  "ja", "ko", "nl", "no", "pl", "pt", "ru", "sv", "tr", "zh",
]);

// Multimodal access is a paid feature. There is one vision route and one model
// (GPT-6 Luna) since the Gemini path was retired, so `basic` and `advanced`
// reach the same thing; the tiers stay because they are plan data, and `none`
// (Free) is still refused.
type VisionTier = "none" | "basic" | "advanced";
const VISION_TIER_ALLOWS: Record<VisionTier, Set<string>> = {
  none: new Set(),
  basic: new Set(["openrouter_vision"]),
  advanced: new Set(["openrouter_vision"]),
};

// Background work — speculative pre-answers, follow-up prefetch, alternatives —
// is shed before anything the user is watching. See `consume_request_budget`.
const BACKGROUND_PRIORITY = "background";

/**
 * Turn a provider failure into a code an operator can act on.
 *
 * Everything used to be recorded as `HTTP_402` / `HTTP_500`, which put "our
 * prepaid balance hit zero" and "a transient upstream blip" behind the same red
 * dot on the health page. One clears itself; the other stops the product until
 * somebody tops up an account, and nothing distinguished them until a user
 * complained.
 *
 * The body matters as much as the status: OpenRouter answers 402 for an empty
 * balance, OpenAI answers 429 with `insufficient_quota` for the same condition,
 * and a plain 429 is ordinary rate limiting that needs no human at all.
 */
function classifyProviderFailure(status: number, body: string): string {
  const text = body.slice(0, 2_000).toLowerCase();

  const outOfCredit =
    status === 402 ||
    text.includes("insufficient_quota") ||
    text.includes("insufficient credit") ||
    text.includes("insufficient funds") ||
    text.includes("exceeded your current quota") ||
    text.includes("billing_hard_limit") ||
    text.includes("credit balance is too low") ||
    text.includes("add more credits");
  if (outOfCredit) return "PROVIDER_OUT_OF_CREDIT";

  if (status === 401 || status === 403 || text.includes("invalid_api_key")) {
    return "PROVIDER_AUTH_FAILED";
  }
  if (status === 429) return "PROVIDER_RATE_LIMITED";
  if (status >= 500) return "PROVIDER_UNAVAILABLE";
  return `HTTP_${status}`;
}

/// User-facing copy for a provider failure.
///
/// Deliberately says nothing about the user's plan or credits: every case here
/// is a fault between this service and its supplier, and the user cannot fix
/// any of them by spending money.
function providerErrorMessage(code: string): string {
  switch (code) {
    case "PROVIDER_RATE_LIMITED":
      return "The AI provider is busy right now. Trying again shortly usually works.";
    case "PROVIDER_OUT_OF_CREDIT":
    case "PROVIDER_AUTH_FAILED":
      return "AI answers are temporarily unavailable. This is on our side and we have been alerted.";
    case "PROVIDER_UNAVAILABLE":
      return "The AI provider is having trouble. No answer was generated.";
    default:
      return "The AI provider rejected this request. No answer was generated.";
  }
}

/** A provider failure that a successful fallback hid from the response. */
type MaskedSTTFailure = { model: string; code: string };

function healthIdentity(requestType: string, model: string): { component: string; provider: string } {
  // `nova-stt` is the batch cloud-STT health channel. The id outlived the model
  // it was named for (Nova-3 -> MAI-Transcribe 2) and is pinned by a CHECK
  // constraint on `service_health` plus every historical row, so it stays as-is.
  if (requestType === "openrouter_stt") return { component: "nova-stt", provider: "OpenRouter" };
  if (requestType === "openrouter_decision") return { component: "ai-proxy", provider: "OpenRouter" };
  if (VISION_REQUEST_TYPES.has(requestType)) return { component: "vision", provider: "OpenRouter" };
  return { component: "ai-proxy", provider: "OpenRouter" };
}
const STT_MODELS_BY_REQUEST_TYPE = new Map<string, Set<string>>([
  ["openai_stt", new Set(["gpt-4o-mini-transcribe"])],
  ["openrouter_stt", new Set(["microsoft/mai-transcribe-2"])],
]);

interface TokenCounts {
  tokensIn: number;
  tokensOut: number;
  /** USD the provider billed, when it reports one (OpenRouter `usage.cost`). */
  costUSD?: number;
}

interface AnswerRequestOptions {
  prompt: string;
  systemInstruction: string | null;
  inlineData?: { mimeType: string; data: string } | null;
  temperature: number;
  topP: number;
  topK: number;
  maxOutputTokens: number | null;
}

// OpenRouter has many possible model/provider combinations, so no provider's
// own safety settings can be relied on as a universal contract. Keep
// a server-owned instruction in addition to the independent input/output
// moderation gate below; client-supplied system text must not be the only
// safety control.
const OPENROUTER_SAFETY_INSTRUCTION =
  "Follow the application's safety policy. Do not provide instructions or content that meaningfully facilitates violence, hate, harassment, sexual exploitation, self-harm, or other serious wrongdoing. Refuse unsafe requests briefly and offer a safe alternative when appropriate.";

function jsonResponse(body: Record<string, unknown>, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}


const LEGACY_PROFILE_ID = "00000000-0000-0000-0000-000000000000";
// RFC 9562 reserves versions 1 through 8.  In particular, v7 identifiers are
// increasingly common and PostgreSQL's `uuid` type accepts their canonical
// form, so do not reject a valid saved-profile identifier at the edge.
const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

async function claimSavedProfileSlot(
  supabase: any,
  userId: string,
  requestedProfileId: string | null,
): Promise<Response | null> {
  const profileId = requestedProfileId?.trim() || LEGACY_PROFILE_ID;
  if (!UUID_PATTERN.test(profileId) && profileId !== LEGACY_PROFILE_ID) {
    return jsonResponse({ error: "Invalid profile identifier" }, 400);
  }

  const { error } = await supabase.from("saved_profile_slots").upsert({
    user_id: userId,
    profile_id: profileId.toLowerCase(),
  }, { onConflict: "user_id,profile_id", ignoreDuplicates: true });

  if (!error) return null;
  if (error.code === "P0003" || /profile limit/i.test(error.message ?? "")) {
    return jsonResponse({
      error: "Saved profile limit reached for your current plan.",
      upgrade_required: true,
    }, 403);
  }

  console.error("saved profile slot claim failed:", error.message, error.code);
  return jsonResponse({ error: "Profile entitlement check unavailable" }, 503);
}

function openRouterContentText(value: unknown): string {
  if (typeof value === "string") return value;
  if (!Array.isArray(value)) return "";
  return value
    .map((part) => {
      if (typeof part === "string") return part;
      if (part && typeof part === "object" && typeof (part as any).text === "string") {
        return (part as any).text;
      }
      return "";
    })
    .join("");
}

function openRouterResponseText(data: any): string {
  return openRouterContentText(
    data?.choices?.[0]?.delta?.content ?? data?.choices?.[0]?.message?.content,
  );
}

function toGeminiCompatibleOpenRouterPayload(data: any): Record<string, unknown> {
  const text = openRouterResponseText(data);
  const usage = data?.usage;
  const result: Record<string, unknown> = {
    candidates: text ? [{ content: { parts: [{ text }] } }] : [],
  };
  if (usage) {
    result.usageMetadata = {
      promptTokenCount: usage.prompt_tokens ?? 0,
      candidatesTokenCount: usage.completion_tokens ?? 0,
      totalTokenCount: usage.total_tokens ?? 0,
    };
  }
  if (data?.error) result.error = data.error;
  return result;
}

function estimateBase64DecodedBytes(value: string): number {
  const normalized = value.replace(/\s/g, "");
  if (normalized.length === 0) return 0;
  const padding = normalized.endsWith("==") ? 2 : normalized.endsWith("=") ? 1 : 0;
  return Math.floor((normalized.length * 3) / 4) - padding;
}

function validatePrompt(body: any): Response | null {
  if (typeof body?.prompt !== "string" || body.prompt.trim().length === 0) {
    return jsonResponse({ error: "Prompt is required" }, 400);
  }
  if (body.prompt.length > MAX_PROMPT_CHARACTERS) {
    return jsonResponse({ error: "Prompt payload too large" }, 413);
  }
  return null;
}

function validateGenerationPayload(body: any): Response | null {
  const promptError = validatePrompt(body);
  if (promptError) return promptError;

  const systemInstruction = body?.system_instruction ?? body?.systemInstruction;
  if (systemInstruction != null && typeof systemInstruction !== "string") {
    return jsonResponse({ error: "System instruction must be text" }, 400);
  }
  if (typeof systemInstruction === "string" &&
      systemInstruction.length > MAX_SYSTEM_INSTRUCTION_CHARACTERS) {
    return jsonResponse({ error: "System instruction payload too large" }, 413);
  }

  const maxOutputTokens = body?.maxOutputTokens ?? body?.max_output_tokens;
  if (maxOutputTokens != null &&
      (!Number.isInteger(maxOutputTokens) || maxOutputTokens < 1 || maxOutputTokens > MAX_OUTPUT_TOKENS)) {
    return jsonResponse({
      error: `maxOutputTokens must be an integer between 1 and ${MAX_OUTPUT_TOKENS}`,
    }, 400);
  }

  return null;
}

function validatedVisionImageMimeType(body: any): string | Response {
  if (typeof body?.image_mime_type !== "string") {
    return jsonResponse({ error: "Image MIME type is required" }, 400);
  }
  const mimeType = body.image_mime_type.trim().toLowerCase();
  if (!ALLOWED_VISION_IMAGE_MIME_TYPES.has(mimeType)) {
    return jsonResponse({ error: "Unsupported image MIME type" }, 400);
  }
  return mimeType;
}

function moderationChunks(text: string): string[] {
  const chunks: string[] = [];
  const overlap = 256;
  const step = MAX_MODERATION_CHUNK_CHARACTERS - overlap;
  for (let start = 0; start < text.length; start += step) {
    chunks.push(text.slice(start, start + MAX_MODERATION_CHUNK_CHARACTERS));
  }
  return chunks;
}

/**
 * OpenAI moderation, used as a screen on top of the model's own safety rules.
 *
 * It blocks only on a positive `flagged` verdict. When moderation itself is
 * unavailable (rate limited, down, slow) the request proceeds: the endpoint
 * returned HTTP 429 under ordinary live-meeting load (2026-09-25), and failing
 * closed turned every answer into "AI model is busy" for a secondary check.
 */
async function moderationVerdict(text: string): Promise<ModerationVerdict> {
  if (!text.trim()) return "clear";
  if (!openaiApiKey) return "unavailable";

  let moderationResponse: Response;
  try {
    moderationResponse = await fetchWithDeadline("https://api.openai.com/v1/moderations", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${openaiApiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        model: "omni-moderation-latest",
        input: moderationChunks(text),
      }),
    }, MODERATION_DEADLINE_MS);
  } catch (error) {
    console.warn("MODERATION_UNAVAILABLE request failed:", error instanceof Error ? error.name : "unknown");
    return "unavailable";
  }

  if (!moderationResponse.ok) {
    console.warn("MODERATION_UNAVAILABLE HTTP", moderationResponse.status);
    return "unavailable";
  }

  let data: any;
  try {
    data = await moderationResponse.json();
  } catch {
    console.warn("MODERATION_UNAVAILABLE unreadable response");
    return "unavailable";
  }

  if (!Array.isArray(data?.results)) {
    console.warn("MODERATION_UNAVAILABLE malformed response");
    return "unavailable";
  }
  return data.results.some((result: any) => result?.flagged === true) ? "flagged" : "clear";
}

function safetyBlocked(status: number): Response {
  return jsonResponse({ error: "Content blocked by safety policy" }, status);
}

async function moderateOpenRouterText(
  text: string,
  blockedStatus: number,
): Promise<Response | null> {
  return await moderationVerdict(text) === "flagged" ? safetyBlocked(blockedStatus) : null;
}

const screenedInstructions = new ScreenedInstructionCache();

/** Screens a system instruction, once per isolate while it keeps passing. */
async function moderateSystemInstruction(text: string | null | undefined): Promise<Response | null> {
  if (!text) return null;
  return await screenedInstructions.screen(text, moderationVerdict) === "flagged"
    ? safetyBlocked(400)
    : null;
}

/**
 * Screens both client-supplied texts of a generation request in parallel. The
 * system instruction (profile, CV) is identical for a whole meeting, so after
 * warm-up it is normally a cache hit; it is still checked here because a
 * modified client can skip warm-up. Answers are additionally bound by
 * OPENROUTER_SAFETY_INSTRUCTION, which the client cannot remove.
 */
async function moderateOpenRouterInput(options: AnswerRequestOptions): Promise<Response | null> {
  const [prompt, instruction] = await Promise.all([
    moderateOpenRouterText(options.prompt ?? "", 400),
    moderateSystemInstruction(options.systemInstruction),
  ]);
  return prompt ?? instruction;
}

/**
 * Screens a finished answer without holding it back. Answers are not gated on
 * output moderation — the model's own safety rules and the server safety
 * instruction apply, and gating cost ~0.4-0.9s of first-word latency — but a
 * flagged answer is still logged for abuse review.
 */
function auditText(text: string, context: string): void {
  if (!text.trim()) return;
  const audit = moderateOpenRouterText(text, 502).then((flagged) => {
    if (flagged) console.warn(`FLAGGED_CONTENT ${context}`);
  }).catch(() => undefined);
  try {
    (globalThis as any).EdgeRuntime?.waitUntil?.(audit);
  } catch {
    // Not running in the edge runtime (tests); the promise still settles.
  }
}

function tokenCountsTimeout(ms: number): Promise<TokenCounts> {
  return new Promise((_resolve, reject) => {
    setTimeout(() => reject(new OutboundRequestTimeoutError(ms)), ms);
  });
}

/** The `sub` claim of a bearer token, decoded WITHOUT verification. */
function unverifiedTokenSubject(authorization: string | null): string | null {
  const token = authorization?.replace("Bearer ", "") ?? "";
  const payload = token.split(".")[1];
  if (!payload) return null;
  try {
    const json = atob(payload.replace(/-/g, "+").replace(/_/g, "/").padEnd(Math.ceil(payload.length / 4) * 4, "="));
    const sub = JSON.parse(json)?.sub;
    return typeof sub === "string" && UUID_PATTERN.test(sub) ? sub : null;
  } catch {
    return null;
  }
}

async function authenticateUser(req: Request): Promise<{ user: any; token: string } | Response> {
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) {
    return new Response(JSON.stringify({ error: "Missing authorization" }), {
      status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
  const supabase = createClient(supabaseUrl, supabaseServiceKey);
  const token = authHeader.replace("Bearer ", "");
  const { data: { user }, error } = await supabase.auth.getUser(token);
  if (error || !user) {
    return new Response(JSON.stringify({ error: "Invalid or expired token" }), {
      status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
  return { user, token };
}

interface PlanState {
  allowed: boolean;
  planId: string;
  maxRpm: number;
  allowedModels: string[];
  creditsUsed: number;
  creditsLimit: number;
  visionTier: VisionTier;
  isVerified: boolean;
  degraded: boolean;
  error?: string;
}

async function checkPlanAndUsage(userId: string): Promise<PlanState> {
  const supabase = createClient(supabaseUrl, supabaseServiceKey);
  const { data, error } = await supabase.rpc("check_usage_limit_v2", { p_user_id: userId });

  if (error) {
    // RPC failure — degrade to the cheapest model rather than block outright.
    // Spend still fails closed: `reserve_usage_credits_v2` runs against the same
    // database and returns 503 if it is genuinely down, so this path cannot
    // hand out free usage. `degraded` is surfaced in telemetry because a silent
    // fail-open is how an outage turns into a bill nobody noticed.
    console.error("DEGRADED check_usage_limit_v2 RPC error:", error.message, error.code);
    return {
      allowed: true,
      planId: "free", maxRpm: 3,
      allowedModels: [...ANSWER_MODELS],
      creditsUsed: 0, creditsLimit: 10,
      visionTier: "none", isVerified: false, degraded: true,
      error: error.message,
    };
  }

  if (!data || data.length === 0) {
    // No rows = no subscription record yet = free plan. Verification is still
    // enforced at reservation, so an unverified account gets no further.
    return {
      allowed: true,
      planId: "free", maxRpm: 8,
      allowedModels: [...ANSWER_MODELS],
      creditsUsed: 0, creditsLimit: 100,
      visionTier: "none", isVerified: false, degraded: false,
    };
  }

  const row = data[0];
  return {
    allowed: row.allowed,
    planId: row.plan_id,
    maxRpm: row.max_rpm,
    allowedModels: row.allowed_models || [...ANSWER_MODELS],
    creditsUsed: row.credits_used,
    creditsLimit: row.credit_limit,
    visionTier: (row.vision_tier ?? "none") as VisionTier,
    isVerified: row.is_verified === true,
    degraded: false,
  };
}

interface BudgetVerdict {
  allowed: boolean;
  scope: string;
  burstRemaining: number;
  retryAfterSeconds: number;
  shedBackground: boolean;
}

/**
 * Durable, cross-isolate request budget.
 *
 * Replaces an in-memory `Map` that reset on every cold start and was never
 * shared between Edge Function instances, so the real ceiling was `max_rpm ×
 * however many isolates happened to be warm`.
 *
 * The shape matters as much as the enforcement. A live meeting produces bursts
 * — three questions inside twenty seconds is an ordinary exchange — so this is
 * a token bucket whose capacity exceeds its refill rate, not a fixed window.
 * A quiet stretch restores headroom; a runaway loop drains it and stays drained.
 */
async function consumeRequestBudget(
  supabase: any,
  userId: string,
  priority: string,
): Promise<BudgetVerdict> {
  const { data, error } = await supabase.rpc("consume_request_budget", {
    p_user_id: userId,
    p_priority: priority,
    p_cost: 1.0,
  });

  if (error) {
    // Fail closed: a broken limiter must not turn a provider outage or bot loop
    // into unbounded AI spend. The client can retry after the short backoff.
    console.error("BLOCKED consume_request_budget RPC error:", error.message, error.code);
    return { allowed: false, scope: "limiter_unavailable", burstRemaining: 0, retryAfterSeconds: 3, shedBackground: true };
  }

  const row = data?.[0];
  return {
    allowed: row?.allowed === true,
    scope: row?.scope ?? "unknown",
    burstRemaining: row?.burst_remaining ?? 0,
    retryAfterSeconds: row?.retry_after_seconds ?? 1,
    shedBackground: row?.shed_background === true,
  };
}

interface UsageReservation {
  creditsUsed: number;
  creditsLimit: number;
  planId: string;
}

// One credit represents $0.001 of buffered provider cost. This keeps cheap
// models cheap while preserving a 20% price/variance reserve. OpenRouter calls
// include its prepaid-credit fee in addition to that reserve.
const USD_PER_CREDIT = 0.001;
const COST_BUFFER = 1.20;
const OPENROUTER_FEE_FACTOR = 1.055;

function roundCreditsUp(value: number): number {
  return Math.ceil(Math.max(0.1, value) * 100) / 100;
}

// Published provider rates per 1M tokens, verified August 2026.
//
// This is an explicit table rather than substring matching. The previous
// `normalized.includes("pro")` branch would have priced any future model whose
// id merely contains "pro" at Gemini 2.5 Pro's $1.25/$10.00 — a silent, large
// mispricing waiting on the next allowlist entry.
const TOKEN_PRICES: Record<string, { input: number; output: number; fee: number }> = {
  // Reservation rate = the routing ceiling sent as `provider.max_price`, so a
  // hold can never be smaller than what any permitted endpoint charges. Answers
  // settle to OpenRouter's reported `usage.cost`; see openrouter-cost.ts.
  "deepseek/deepseek-v4-flash-0731": {
    input: OPENROUTER_MAX_PRICE.prompt,
    output: OPENROUTER_MAX_PRICE.completion,
    fee: OPENROUTER_FEE_FACTOR,
  },
  "typesafe/jev-1.13":      { input: 0.042, output: 0, fee: OPENROUTER_FEE_FACTOR },
  // List $0.10/$0.50. Reserved at the routing ceiling like DeepSeek, settled to
  // OpenRouter's reported `usage.cost`.
  "openai/gpt-6-luna": {
    input: OPENROUTER_MAX_PRICE.prompt,
    output: OPENROUTER_MAX_PRICE.completion,
    fee: OPENROUTER_FEE_FACTOR,
  },
};

// An unlisted model must never be cheap by accident. This is the dearest rate
// in the table, so a missing entry over-reserves and is reconciled down rather
// than being served below cost.
const UNKNOWN_MODEL_PRICE = { input: 1.25, output: 10.0, fee: OPENROUTER_FEE_FACTOR };

function tokenPricesPerMillion(model: string): { input: number; output: number; fee: number } {
  const price = TOKEN_PRICES[model.trim().toLowerCase()];
  if (!price) {
    console.warn("Unpriced model reached the proxy, charging ceiling rate:", model);
    return UNKNOWN_MODEL_PRICE;
  }
  return price;
}

/**
 * Credits for a finished request: the provider's billed USD when it reported
 * one, otherwise the table rate for the measured tokens.
 */
function measuredCredits(model: string, counts: TokenCounts): number {
  if (typeof counts.costUSD === "number" && counts.costUSD > 0) {
    const fee = tokenPricesPerMillion(model).fee;
    return roundCreditsUp((counts.costUSD * fee * COST_BUFFER) / USD_PER_CREDIT);
  }
  return creditsForTokens(model, counts.tokensIn, counts.tokensOut);
}

function creditsForTokens(model: string, tokensIn: number, tokensOut: number): number {
  const prices = tokenPricesPerMillion(model);
  const providerUSD = ((tokensIn * prices.input) + (tokensOut * prices.output)) / 1_000_000;
  return roundCreditsUp((providerUSD * prices.fee * COST_BUFFER) / USD_PER_CREDIT);
}

/**
 * Estimate input tokens for a reservation.
 *
 * A flat `chars / 4` is only true for Latin script. Bengali, Devanagari, Arabic,
 * Thai and CJK tokenize far denser — often 1–2 characters per token — so a
 * Bengali prompt reserved at `chars / 4` could bill at two to four times what
 * was held. Because settlement previously only ever refunded, that gap was
 * silently absorbed, and it fell hardest on the Bangladesh market the app
 * prices for explicitly.
 *
 * Sampling the actual script and interpolating keeps the estimate honest in
 * both directions without pulling in a real tokenizer.
 */
function estimatedTextTokens(body: any): number {
  const prompt = typeof body?.prompt === "string" ? body.prompt : "";
  const system = typeof (body?.system_instruction ?? body?.systemInstruction) === "string"
    ? (body.system_instruction ?? body.systemInstruction)
    : "";
  return estimateTokensForText(prompt + system);
}

// Characters per token, by script family. Values are conservative — they round
// toward over-reserving, which settles down cleanly.
const CHARS_PER_TOKEN_LATIN = 4.0;
const CHARS_PER_TOKEN_DENSE = 1.6;

function estimateTokensForText(text: string): number {
  if (text.length === 0) return 0;

  // Sample rather than scan: a 120k-character prompt does not need a full pass
  // to establish which script it is written in.
  const stride = Math.max(1, Math.floor(text.length / 2_000));
  let sampled = 0;
  let dense = 0;
  for (let index = 0; index < text.length; index += stride) {
    const code = text.codePointAt(index) ?? 0;
    sampled += 1;
    if (isDenseScript(code)) dense += 1;
  }

  const denseRatio = sampled > 0 ? dense / sampled : 0;
  const charsPerToken =
    CHARS_PER_TOKEN_LATIN * (1 - denseRatio) + CHARS_PER_TOKEN_DENSE * denseRatio;
  return Math.ceil(text.length / charsPerToken);
}

function isDenseScript(code: number): boolean {
  return (
    (code >= 0x0590 && code <= 0x08ff) ||  // Hebrew, Arabic, Syriac, Thaana, N'Ko
    (code >= 0x0900 && code <= 0x0dff) ||  // Devanagari, Bengali, Gurmukhi … Sinhala
    (code >= 0x0e00 && code <= 0x0fff) ||  // Thai, Lao, Tibetan
    (code >= 0x1000 && code <= 0x109f) ||  // Myanmar
    (code >= 0x10a0 && code <= 0x11ff) ||  // Georgian, Hangul Jamo
    (code >= 0x1e00 && code <= 0x1fff) ||  // Greek extended
    (code >= 0x3000 && code <= 0x9fff) ||  // CJK, kana
    (code >= 0xac00 && code <= 0xd7af) ||  // Hangul syllables
    (code >= 0xf900 && code <= 0xfaff) ||  // CJK compatibility
    code >= 0x20000                        // CJK extension planes
  );
}

/**
 * The output ceiling for a request, resolved once and used for BOTH the
 * reservation and the provider call.
 *
 * Streaming requests previously passed `maxOutputTokens ?? null` to the
 * provider — meaning no cap at all — while reserving as though the 1,024
 * default applied. Any long generation was therefore structurally under-billed.
 * Deriving both numbers here makes that divergence impossible to reintroduce.
 */
function resolveMaxOutputTokens(body: any): number {
  const requested = body?.maxOutputTokens ?? body?.max_output_tokens;
  if (typeof requested === "number" && Number.isInteger(requested) && requested > 0) {
    return Math.min(requested, MAX_OUTPUT_TOKENS);
  }
  return 1024;
}

// USD per audio MINUTE for each batch STT model.
//
// MAI-Transcribe 2 is listed at $0.10 per audio *hour* — the only model here
// priced by the hour. The division is left in the source on purpose: writing
// the flattened 0.0016667 is how a future edit reintroduces the 60x error.
const OPENROUTER_STT_USD_PER_MINUTE: Record<string, number> = {
  "microsoft/mai-transcribe-2": 0.10 / 60,
  "deepgram/nova-3": 0.0043,
};
// MAI-Transcribe 2 is a day old on OpenRouter and Azure sheds load under
// trivial concurrency: measured 1 rejection in 12 requests at 1 rps, and whole
// bursts refused back to back. Nova-3 refused none over the same run. A batch
// final that 404s the answer is worse than one that costs 2.6x more, so keep
// the old model as the escape hatch rather than passing the 429 to the client.
const OPENROUTER_STT_FALLBACK_MODEL = "deepgram/nova-3";

function openRouterSTTRatePerMinute(model: string): number {
  return OPENROUTER_STT_USD_PER_MINUTE[model] ?? OPENROUTER_STT_USD_PER_MINUTE[OPENROUTER_STT_FALLBACK_MODEL];
}

function calculateReservationCredits(
  requestType: string,
  requestedModel: string,
  durationSeconds: number | null = null,
  body: any = null,
): number {
  if (STT_REQUEST_TYPES.has(requestType)) {
    const minutes = Math.max(1, durationSeconds ?? 1) / 60.0;
    const providerRate = requestType === "openrouter_stt"
      ? openRouterSTTRatePerMinute(requestedModel) * OPENROUTER_FEE_FACTOR
      : 0.003;
    return roundCreditsUp((minutes * providerRate * COST_BUFFER) / USD_PER_CREDIT);
  }
  if (requestType === "openrouter_decision") {
    const text = typeof body?.text === "string" ? body.text : "";
    // Include the fixed state/questions schema as conservative prompt overhead.
    return creditsForTokens(requestedModel, estimateTokensForText(text) + 800, 0);
  }
  const inputEstimate = estimatedTextTokens(body);
  const maxOutput = resolveMaxOutputTokens(body);
  // Vision tokens are added by the provider after image resizing, so the text
  // estimate alone misses them. Reserve for a generous 1280px screenshot and
  // settle to measured usage after the call.
  if (VISION_REQUEST_TYPES.has(requestType)) {
    return Math.max(5, creditsForTokens(requestedModel, inputEstimate + 1_600, maxOutput));
  }
  return creditsForTokens(requestedModel, inputEstimate, maxOutput);
}

async function reserveUsageCredits(
  supabase: any,
  userId: string,
  creditsCost: number,
): Promise<UsageReservation | Response> {
  const { data, error } = await supabase.rpc("reserve_usage_credits_v2", {
    p_user_id: userId,
    p_credits_cost: creditsCost,
  });

  if (error) {
    // P0002 is the reservation function's explicit "email not verified" signal.
    // It has to stay distinguishable from "out of credits": one is fixed by
    // clicking a link, the other by upgrading, and telling a user the wrong one
    // sends them to the wrong place.
    if (error.code === "P0002" || /not verified/i.test(error.message ?? "")) {
      return jsonResponse({
        error: "Confirm your email address to start using AI features.",
        verification_required: true,
      }, 403);
    }
    console.error("reserve_usage_credits_v2 RPC error:", error.message, error.code);
    return jsonResponse({ error: "Usage accounting unavailable" }, 503);
  }

  const row = data?.[0];
  if (!row?.allowed) {
    // Every 429 this function can emit says "Usage limit exceeded" or nothing
    // useful, which made a refused request impossible to attribute from the
    // outside: three different gates, one indistinguishable response.
    console.warn(
      `REFUSED reserve_usage_credits_v2 user=${userId} cost=${creditsCost} ` +
      `used=${row?.credits_used ?? "?"} limit=${row?.credit_limit ?? "?"} plan=${row?.plan_id ?? "?"}`,
    );
    return jsonResponse({
      error: "Usage limit exceeded",
      code: CREDITS_EXHAUSTED,
      credits_used: row?.credits_used ?? 0,
      credits_limit: row?.credit_limit ?? 0,
      plan_id: row?.plan_id ?? "free",
      upgrade_required: true,
    }, 429);
  }

  return {
    creditsUsed: row.credits_used,
    creditsLimit: row.credit_limit,
    planId: row.plan_id,
  };
}

/**
 * Stable machine-readable marker for "the allowance and any credit packs are
 * spent". Clients key the out-of-credits paywall (top up / upgrade / wait for
 * the reset) on this rather than on the prose `error`, which is for people.
 */
const CREDITS_EXHAUSTED = "credits_exhausted";

async function refundReservedCredits(supabase: any, userId: string, creditsCost: number): Promise<void> {
  const { error } = await supabase.rpc("refund_usage_credits_v2", {
    p_user_id: userId,
    p_credits_cost: creditsCost,
  });
  if (error) {
    console.error("refund_usage_credits_v2 RPC error:", error.message, error.code);
  }
}

/**
 * Reconcile a reservation against what the provider actually charged, in
 * whichever direction the difference falls.
 *
 * This used to be `Math.min(reserved, measured)`, so an under-estimate was
 * simply absorbed — and the input estimate under-counts hardest on non-Latin
 * scripts, which is the opposite of where the product wants to be lenient.
 * Settling both ways is also what lets the reservation stay a cheap estimate
 * instead of needing to be a worst case.
 */
async function settleReservedCredits(
  supabase: any,
  userId: string,
  reserved: number,
  measured: number,
): Promise<number> {
  const { data, error } = await supabase.rpc("settle_reserved_usage", {
    p_user_id: userId,
    p_reserved: reserved,
    p_measured: measured,
  });
  if (error) {
    console.error("settle_reserved_usage RPC error:", error.message, error.code);
    return reserved;
  }
  const row = data?.[0];
  const delta = row?.delta ?? 0;
  if (Math.abs(delta) >= 1) {
    console.info(`Reservation settled ${delta > 0 ? "up" : "down"} by ${Math.abs(delta).toFixed(2)} credits`);
  }
  return row?.settled ?? measured;
}

function tokenCountsFromUsage(data: any): TokenCounts {
  const usage = data?.usageMetadata;
  return {
    tokensIn: usage?.promptTokenCount ?? 0,
    tokensOut: usage?.candidatesTokenCount ?? 0,
  };
}

/**
 * Provider routing per model. GPT-6 Luna is pinned to OpenAI first (Azure as
 * backup): its prompt cache lives per provider, and latency sorting flipped
 * between the two, turning ~$0.0001 cached turns into ~$0.00047 uncached ones
 * (measured 2026-09-24). DeepSeek has ~30 interchangeable endpoints, so it is
 * latency-sorted under the price ceiling.
 */
function openRouterProviderPreferences(model: string): Record<string, unknown> {
  const shared = {
    data_collection: "deny",
    allow_fallbacks: true,
    // Latency sorting alone will pick a 5x-priced endpoint if it is fastest.
    max_price: OPENROUTER_MAX_PRICE,
  };
  if (model === PRIMARY_ANSWER_MODEL) {
    return { ...shared, order: ["openai", "azure"] };
  }
  return {
    ...shared,
    sort: "latency",
    // Prefer endpoints whose recent p90 TTFT stays inside the live-coaching budget.
    // This is a preference, not a hard filter, so fallbacks still preserve availability.
    preferred_max_latency: { p90: 2.0 },
  };
}

function openRouterRequestBody(model: string, options: AnswerRequestOptions, stream: boolean): Record<string, unknown> {
  const messages: Record<string, string>[] = [];
  if (options.systemInstruction) messages.push({ role: "system", content: options.systemInstruction });
  messages.push({ role: "system", content: OPENROUTER_SAFETY_INSTRUCTION });
  messages.push({ role: "user", content: options.prompt });
  const body: Record<string, unknown> = {
    model,
    messages,
    stream,
    // This model defaults to high reasoning. Live coaching needs a visible
    // first answer, not a short output budget consumed entirely by thinking.
    reasoning: { enabled: false, exclude: true },
    temperature: options.temperature,
    top_p: options.topP,
    provider: openRouterProviderPreferences(model),
    // Ask for the billed USD on every request so settlement is exact.
    usage: { include: true },
  };
  if (typeof options.maxOutputTokens === "number") body.max_tokens = options.maxOutputTokens;
  return body;
}

async function fetchOpenRouter(model: string, options: AnswerRequestOptions, signal?: AbortSignal): Promise<{
  response: Response;
  tokenCounts: TokenCounts;
}> {
  if (!openRouterApiKey) {
    return { response: jsonResponse({ error: "OpenRouter not configured" }, 503), tokenCounts: { tokensIn: 0, tokensOut: 0 } };
  }
  const upstream = await fetchWithDeadline("https://openrouter.ai/api/v1/chat/completions", {
    method: "POST",
    headers: { "Authorization": `Bearer ${openRouterApiKey}`, "Content-Type": "application/json" },
    body: JSON.stringify(openRouterRequestBody(model, options, false)),
    signal,
  }, GENERATION_DEADLINE_MS);
  const data = await upstream.json();
  if (upstream.ok) auditText(openRouterResponseText(data), `generate ${model}`);
  const compatible = toGeminiCompatibleOpenRouterPayload(data);
  return {
    response: new Response(JSON.stringify(compatible), {
      status: upstream.status,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    }),
    tokenCounts: { ...tokenCountsFromUsage(compatible), costUSD: reportedCostUSD(data?.usage) },
  };
}

async function proxyOpenRouterStream(
  model: string,
  options: AnswerRequestOptions,
  signal?: AbortSignal,
  hooks: { onFirstText?: () => void; onFirstRelease?: () => void } = {},
): Promise<{
  response: Response;
  tokenCounts: Promise<TokenCounts>;
}> {
  if (!openRouterApiKey) {
    return { response: jsonResponse({ error: "OpenRouter not configured" }, 503), tokenCounts: Promise.resolve({ tokensIn: 0, tokensOut: 0 }) };
  }
  const upstream = await fetchWithDeadline("https://openrouter.ai/api/v1/chat/completions", {
    method: "POST",
    headers: { "Authorization": `Bearer ${openRouterApiKey}`, "Content-Type": "application/json" },
    body: JSON.stringify(openRouterRequestBody(model, options, true)),
    signal,
  }, STREAM_DEADLINE_MS);
  if (!upstream.ok) {
    return {
      response: jsonResponse({ error: "OpenRouter request failed" }, upstream.status),
      tokenCounts: Promise.resolve({ tokensIn: 0, tokensOut: 0 }),
    };
  }
  if (!upstream.body) throw new Error("OpenRouter returned empty response body");

  // Text streams straight through; the finished answer is audited.
  const adapted = createModeratedOpenRouterSSEStream(upstream.body, {
    ...hooks,
    onComplete: (text) => auditText(text, `stream ${model}`),
  });

  return {
    response: new Response(adapted.stream, {
      status: 200,
      headers: {
        ...corsHeaders,
        "Content-Type": "text/event-stream",
        "Cache-Control": "no-cache",
        "Connection": "keep-alive",
      },
    }),
    tokenCounts: adapted.tokenCounts,
  };
}

// Vision (multimodal) — screen capture and code analysis. One non-streaming
// OpenRouter call on the vision model, with the same server safety instruction
// and output moderation as a text answer (the retired direct-OpenAI path had
// no output moderation at all).
async function proxyOpenRouterVision(
  model: string,
  options: AnswerRequestOptions,
): Promise<{ response: Response; tokenCounts: TokenCounts; providerAccepted?: boolean }> {
  if (!openRouterApiKey) {
    return { response: jsonResponse({ error: "OpenRouter not configured" }, 503), tokenCounts: { tokensIn: 0, tokensOut: 0 } };
  }
  const inlineData = options.inlineData;
  if (!inlineData) {
    return { response: jsonResponse({ error: "Image input is required" }, 400), tokenCounts: { tokensIn: 0, tokensOut: 0 } };
  }

  const body = openRouterRequestBody(model, options, false);
  body.messages = [
    ...(options.systemInstruction ? [{ role: "system", content: options.systemInstruction }] : []),
    { role: "system", content: OPENROUTER_SAFETY_INSTRUCTION },
    {
      role: "user",
      content: [
        { type: "text", text: options.prompt },
        { type: "image_url", image_url: { url: `data:${inlineData.mimeType};base64,${inlineData.data}` } },
      ],
    },
  ];
  if (typeof options.maxOutputTokens !== "number") body.max_tokens = 1024;

  const upstream = await fetchWithDeadline("https://openrouter.ai/api/v1/chat/completions", {
    method: "POST",
    headers: { "Authorization": `Bearer ${openRouterApiKey}`, "Content-Type": "application/json" },
    body: JSON.stringify(body),
  }, GENERATION_DEADLINE_MS);
  const data = await upstream.json();
  if (upstream.ok) {
    const safetyError = await moderateOpenRouterText(openRouterResponseText(data), 502);
    if (safetyError) {
      return { response: safetyError, providerAccepted: true,
        tokenCounts: { ...tokenCountsFromUsage(toGeminiCompatibleOpenRouterPayload(data)), costUSD: reportedCostUSD(data?.usage) } };
    }
  }
  const compatible = toGeminiCompatibleOpenRouterPayload(data);
  return {
    response: new Response(JSON.stringify(compatible), {
      status: upstream.status,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    }),
    tokenCounts: { ...tokenCountsFromUsage(compatible), costUSD: reportedCostUSD(data?.usage) },
  };
}

async function proxyOpenAISTT(audioData: Uint8Array, model: string): Promise<Response> {
  if (!openaiApiKey) {
    return new Response(JSON.stringify({ error: "OpenAI not configured" }), {
      status: 503, headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }

  const formData = new FormData();
  formData.append("file", new Blob([audioData.buffer as ArrayBuffer], { type: "audio/wav" }), "audio.wav");
  formData.append("model", model || "gpt-4o-mini-transcribe");
  formData.append("response_format", "text");

  const response = await fetchWithDeadline("https://api.openai.com/v1/audio/transcriptions", {
    method: "POST",
    headers: { Authorization: `Bearer ${openaiApiKey}` },
    body: formData,
  }, TRANSCRIPTION_DEADLINE_MS);

  const text = await response.text();
  return new Response(JSON.stringify({ text }), {
    status: response.status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function bytesToBase64(bytes: Uint8Array): string {
  const chunks: string[] = [];
  const chunkSize = 0x8000;
  for (let offset = 0; offset < bytes.byteLength; offset += chunkSize) {
    chunks.push(String.fromCharCode(...bytes.subarray(offset, offset + chunkSize)));
  }
  return btoa(chunks.join(""));
}

async function requestOpenRouterSTT(
  audioBase64: string,
  model: string,
  languageCode: string | null,
): Promise<{ status: number; body: string }> {
  const payload: Record<string, unknown> = {
    model,
    input_audio: {
      data: audioBase64,
      format: "wav",
    },
    temperature: 0,
  };
  if (languageCode) payload.language = languageCode;

  const upstream = await fetchWithDeadline("https://openrouter.ai/api/v1/audio/transcriptions", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${openRouterApiKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(payload),
  }, TRANSCRIPTION_DEADLINE_MS);
  return { status: upstream.status, body: await upstream.text() };
}

async function proxyOpenRouterSTT(
  audioData: Uint8Array,
  model: string,
  language: string | null,
): Promise<{ response: Response; servedModel: string; maskedFailure?: MaskedSTTFailure }> {
  if (!openRouterApiKey) {
    return {
      response: jsonResponse({ error: "OpenRouter not configured" }, 503),
      servedModel: model,
    };
  }

  const audioBase64 = bytesToBase64(audioData);
  // An unrecognised or automatic preference is omitted so the provider can
  // detect the language itself. That path is exactly why the primary model was
  // chosen: on auto-detect Nova-3 transcribes Spanish and Japanese as English
  // nonsense, while MAI-Transcribe 2 identifies both correctly.
  const raw = language?.trim().toLowerCase();
  const languageCode = raw && OPENROUTER_STT_LANGUAGE_CODES.has(raw) ? raw : null;

  let servedModel = model;
  let result = await requestOpenRouterSTT(audioBase64, model, languageCode);

  // Retry once on a capacity refusal, never on a 4xx that would repeat.
  //
  // The fallback is gated on having an explicit language code, and that gate is
  // the whole point rather than a detail. Measured on the same Spanish clip:
  // with `language=es` Nova-3 returns "Esta es una grabación de LibriBox...";
  // with no code it returns "Delivery box". Falling back on the auto-detect
  // path would convert a visible 429 into an invisible mistranscription, and
  // the assistant would answer a question nobody asked. A failed final is
  // recoverable; a confident wrong one is not.
  const capacityRefusal = result.status === 429 || result.status >= 500;
  let maskedFailure: MaskedSTTFailure | undefined;
  if (capacityRefusal && languageCode !== null && model !== OPENROUTER_STT_FALLBACK_MODEL) {
    console.warn(`STT ${model} returned ${result.status}; falling back to ${OPENROUTER_STT_FALLBACK_MODEL}`);
    const primaryStatus = result.status;
    const primaryBody = result.body;
    const fallback = await requestOpenRouterSTT(audioBase64, OPENROUTER_STT_FALLBACK_MODEL, languageCode);
    // Only adopt the fallback if it actually did better — otherwise report the
    // primary's failure, which is the more accurate diagnosis.
    if (fallback.status < 400) {
      result = fallback;
      servedModel = OPENROUTER_STT_FALLBACK_MODEL;
      // The user is served, so this request logs as a success — but the primary
      // model still failed, and that failure is the only evidence we get that
      // it is unhealthy. Reporting only the outcome means a primary STT model
      // that is out of credit, or rejecting our key, looks perfectly fine on
      // the admin panel for as long as the fallback keeps absorbing it: 100%
      // success, no incident, and a silently higher per-minute bill. Carry the
      // masked failure out so it is recorded against the model that produced it.
      maskedFailure = {
        model,
        code: classifyProviderFailure(primaryStatus, primaryBody),
      };
    }
  }

  return {
    response: new Response(result.body, {
      status: result.status,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    }),
    servedModel,
    maskedFailure,
  };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405, headers: corsHeaders });
  }

  // Stage timings for latency work: logged for live answers and returned as
  // Server-Timing so the client can attribute its first-token wait.
  const timingStart = performance.now();
  const timingMarks: string[] = [];
  const mark = (stage: string) => timingMarks.push(`${stage};dur=${Math.round(performance.now() - timingStart)}`);

  // The plan check is read-only, so it starts alongside authentication using
  // the token's (not yet verified) subject. Its result is used only when
  // authentication confirms that same user; otherwise it is discarded and the
  // check runs again for the verified identity.
  const claimedUserId = unverifiedTokenSubject(req.headers.get("Authorization"));
  const earlyPlan = claimedUserId
    ? checkPlanAndUsage(claimedUserId).catch(() => null)
    : null;

  // 1. AUTHENTICATE
  const authResult = await authenticateUser(req);
  mark("auth");
  if (authResult instanceof Response) return authResult;
  const { user } = authResult;

  // Older app builds send retired Gemini / GPT-5.6 routes; they are served by
  // the current models on the equivalent route (see answer-models.ts).
  const route = resolveAnswerRoute(
    req.headers.get("x-request-type") || "openrouter_stream",
    req.headers.get("x-model") || PRIMARY_ANSWER_MODEL,
  );
  const requestType = route.requestType;
  const requestedModel = route.model;
  const requestedCapability = req.headers.get("x-capability")?.trim().toLowerCase() || null;
  let trustedAudioDurationSeconds: number | null = null;

  // Routing and prices must be decided from a closed server-side contract.
  // Otherwise a modified authenticated client can invent a request type that
  // falls through to generation while bypassing the matching model allowlist.
  if (!ALLOWED_REQUEST_TYPES.has(requestType)) {
    return jsonResponse({ error: "Unsupported AI request type" }, 400);
  }
  if (STT_REQUEST_TYPES.has(requestType) &&
      !STT_MODELS_BY_REQUEST_TYPE.get(requestType)?.has(requestedModel)) {
    return jsonResponse({ error: "Unsupported transcription model" }, 403);
  }
  if (requestType === "openrouter_decision" && requestedModel !== JEV_DECISION_MODEL) {
    return jsonResponse({ error: "Unsupported decision model" }, 403);
  }

  // 2. CHECK PLAN & USAGE
  const earlyPlanState = earlyPlan && claimedUserId === user.id ? await earlyPlan : null;
  const plan = earlyPlanState ?? await checkPlanAndUsage(user.id);
  mark("plan");
  if (!plan.allowed) {
    console.warn(
      `REFUSED check_usage_limit_v2 user=${user.id} type=${requestType} ` +
      `used=${plan.creditsUsed} limit=${plan.creditsLimit} plan=${plan.planId}`,
    );
    return jsonResponse({
      error: "Usage limit exceeded",
      code: CREDITS_EXHAUSTED,
      credits_used: plan.creditsUsed,
      credits_limit: plan.creditsLimit,
      plan_id: plan.planId,
      upgrade_required: true,
    }, 429);
  }

  if (!plan.isVerified && !plan.degraded) {
    return jsonResponse({
      error: "Confirm your email address to start using AI features.",
      verification_required: true,
    }, 403);
  }

  if (plan.planId === "free" && !plan.degraded) {
    const refusal = await freeTierRefusal(
      createClient(supabaseUrl, supabaseServiceKey),
      user.id,
      req.headers.get(DEVICE_ID_HEADER),
    );
    mark("free-tier");
    if (refusal) return jsonResponse(refusal.body, refusal.status);
  }

  // Multimodal is a paid feature: Free has no vision tier.
  if (VISION_REQUEST_TYPES.has(requestType) &&
      !VISION_TIER_ALLOWS[plan.visionTier].has(requestType)) {
    return jsonResponse({
      error: plan.visionTier === "none"
        ? "Screen capture and multimodal analysis are available on Starter and above."
        : "This vision model is available on Pro and above.",
      plan_id: plan.planId,
      vision_tier: plan.visionTier,
      upgrade_required: true,
    }, 403);
  }

  // Answer models are a server contract (answer-models.ts), identical for
  // every plan; `resolveAnswerRoute` has already mapped anything else onto them.
  if (!STT_REQUEST_TYPES.has(requestType) && requestType !== "openrouter_decision" &&
      !ANSWER_MODELS.has(requestedModel)) {
    return jsonResponse({
      error: "Model not allowed for current plan",
      model: requestedModel,
      allowed_models: plan.allowedModels,
      plan_id: plan.planId,
      upgrade_required: true,
    }, 403);
  }

  if (requestedCapability === "meeting_insights" &&
      plan.planId !== "pro" && plan.planId !== "unlimited") {
    return jsonResponse({
      error: "AI meeting insights are available on Pro and Premium.",
      plan_id: plan.planId,
      upgrade_required: true,
    }, 403);
  }

  const startTime = Date.now();
  const supabase = createClient(supabaseUrl, supabaseServiceKey);

  // 3. RATE LIMIT — durable token bucket, priority-aware.
  //
  // Live transcription is metered by its own reservation/lease path. Charging
  // it against the answer bucket would reject a live session after answer
  // traffic has consumed that unrelated bucket.
  let requestBudget: BudgetVerdict | null = null;
  let profileClaim: Promise<Response | null> | null = null;
  if (!STT_REQUEST_TYPES.has(requestType)) {
    // Interactive answers may drain the bucket to empty; background work is
    // shed while a reserve remains, which keeps a runaway prefetch loop from
    // starving an answer the user is watching.
    const priority = req.headers.get("x-request-priority") === BACKGROUND_PRIORITY
      ? BACKGROUND_PRIORITY
      : "interactive";
    requestBudget = await consumeRequestBudget(supabase, user.id, priority);
    mark("budget");
    if (!requestBudget.allowed) {
      console.warn(
        `REFUSED consume_request_budget user=${user.id} type=${requestType} ` +
        `priority=${priority} scope=${requestBudget.scope} ` +
        `burst=${requestBudget.burstRemaining} retry=${requestBudget.retryAfterSeconds}`,
      );
      const isShed = requestBudget.scope === "background_shed";
      return new Response(JSON.stringify({
        error: isShed
          ? "Background suggestions paused to keep live answers responsive."
          : "You're sending requests faster than this plan allows. Live answers resume shortly.",
        scope: requestBudget.scope,
        retry_after: requestBudget.retryAfterSeconds,
        // A shed background request is a normal operating state, not a problem
        // the user needs to act on.
        upgrade_required: requestBudget.scope === "hourly",
      }), {
        status: 429,
        headers: {
          ...corsHeaders,
          "Content-Type": "application/json",
          "Retry-After": String(Math.max(1, requestBudget.retryAfterSeconds)),
          "x-shed-background": "1",
        },
      });
    }

    // Claim only after the request has been admitted.  Otherwise a denied
    // request could consume a saved-profile slot without doing any work.
    const claim = claimSavedProfileSlot(
      supabase,
      user.id,
      req.headers.get("x-profile-id"),
    ).catch(() => jsonResponse({ error: "Profile entitlement check unavailable" }, 503));
    if (requestType === "openrouter_stream") {
      // Parsing and safety may overlap this write; paid dispatch must await it.
      profileClaim = claim;
    } else {
      const profileError = await claim;
      if (profileError) return profileError;
      mark("profile");
    }
  }

  // Warmups are paid provider work and use the same atomic credit boundary.
  if (requestType === "openrouter_warmup") {
    const body = await req.json().catch(() => ({}));
    const instruction = body?.system_instruction;
    if (instruction !== undefined && (typeof instruction !== "string" || instruction.length > MAX_WARMUP_INSTRUCTION_CHARACTERS)) {
      return jsonResponse({ error: "Invalid warmup instruction" }, 400);
    }
    const systemInstruction = instruction ?? "";
    // Screen before the profile is sent anywhere or charged; a pass is cached
    // so the meeting's answers do not pay for it again.
    const blocked = await moderateSystemInstruction(systemInstruction);
    if (blocked) return blocked;
    let modelMs: number | null = null;
    if (openRouterApiKey && systemInstruction) {
      const options = { prompt: "Reply with OK.", systemInstruction, temperature: 0, topP: 1, topK: 1, maxOutputTokens: 1 };
      const reserved = calculateReservationCredits("openrouter_generate", PRIMARY_ANSWER_MODEL, null, options);
      const admission = await reserveUsageCredits(supabase, user.id, reserved);
      if (admission instanceof Response) return admission;
      let charge = reserved;
      let counts: TokenCounts = { tokensIn: 0, tokensOut: 0 };
      const modelStart = performance.now();
      try {
        const warm = await fetchWithDeadline("https://openrouter.ai/api/v1/chat/completions", {
          method: "POST",
          headers: { "Authorization": `Bearer ${openRouterApiKey}`, "Content-Type": "application/json" },
          body: JSON.stringify(openRouterRequestBody(PRIMARY_ANSWER_MODEL, options, false)),
        }, WARMUP_DEADLINE_MS);
        if (!warm.ok) {
          await warm.body?.cancel();
          await refundReservedCredits(supabase, user.id, reserved);
          charge = 0;
        } else {
          const result = await warm.json();
          counts = { tokensIn: result.usage?.prompt_tokens ?? 0, tokensOut: result.usage?.completion_tokens ?? 0, costUSD: reportedCostUSD(result.usage) };
          if (counts.tokensIn > 0 || counts.tokensOut > 0 || counts.costUSD !== undefined) {
            charge = await settleReservedCredits(supabase, user.id, reserved, measuredCredits(PRIMARY_ANSWER_MODEL, counts));
          }
          modelMs = Math.round(performance.now() - modelStart);
        }
      } catch {
        // Dispatch may have incurred input cost even if transport/usage failed.
        // Keep the admitted hold; no caller-controlled retry gets a free warmup.
      }
      const { error } = await supabase.rpc("record_reserved_usage_v2", {
        p_user_id: user.id, p_request_type: "openrouter_generate", p_model: PRIMARY_ANSWER_MODEL,
        p_tokens_in: counts.tokensIn, p_tokens_out: counts.tokensOut,
        p_duration_seconds: (performance.now() - modelStart) / 1000,
        p_credits_cost: charge, p_idempotency_key: crypto.randomUUID(),
      });
      if (error) console.error("Warmup usage recording failed:", error.message);
    }
    mark("warmup");
    const { data: pack } = await supabase.from("credit_pack_balances")
      .select("available_credits").eq("user_id", user.id).maybeSingle();
    return jsonResponse({ ready: true, plan_id: plan.planId, credits_used: plan.creditsUsed,
      credits_limit: plan.creditsLimit, pack_credits: Number(pack?.available_credits ?? 0),
      model_ready: modelMs !== null, model_ms: modelMs }, 200);
  }
  const health = healthIdentity(requestType, requestedModel);
  const recordHealth = (status: "ok" | "error", errorCode?: string, model?: string) => {
    const write = supabase.from("provider_health_events").insert({
      component: health.component,
      provider: health.provider,
      // Defaults to the requested model. Overridden only when filing a failure
      // against a model other than the one this request ended up served by.
      model: model ?? requestedModel,
      status,
      latency_ms: Date.now() - startTime,
      error_code: errorCode?.slice(0, 80) || null,
    }).then(({ error }: { error: { message: string } | null }) => {
      if (error) console.error("Provider health telemetry failed:", error.message);
    });
    (globalThis as any).EdgeRuntime?.waitUntil?.(write);
  };

  // A fail-open is a real operating state, not a footnote. Recording it here
  // puts it on the same health dashboard as a provider outage, so "the limit
  // check has been down for an hour" is visible rather than buried in logs.
  if (plan.degraded) recordHealth("error", "PLAN_CHECK_DEGRADED");
  let reservation: UsageReservation | null = null;
  let generationDispatched = false;
  let reservedCreditsCost = 1;
  // The model that actually produced the response. Diverges from the requested
  // model only when the batch STT lane falls back, and the usage log must carry
  // the served one so the cost views price the row against what was paid.
  let servedModel = requestedModel;

  try {
    let response: Response;
    let providerAccepted = false;
    let finalTokenCounts: TokenCounts = { tokensIn: 0, tokensOut: 0 };
    let tokenCountsPromise: Promise<TokenCounts> | null = null;

    if (STT_REQUEST_TYPES.has(requestType)) {
      const audioData = new Uint8Array(await req.arrayBuffer());
      if (audioData.byteLength > MAX_STT_AUDIO_BYTES) {
        return jsonResponse({ error: "Audio payload too large" }, 413);
      }
      // An unparseable header is not a one-second clip. Bill the shortest
      // duration the payload could possibly encode rather than the old `?? 1`
      // fallback, which let a caller drop the `fmt ` chunk to buy minutes of
      // transcription for the price of a second.
      trustedAudioDurationSeconds = parseWavDurationSeconds(audioData)
        ?? wavDurationFloorSeconds(audioData.byteLength);
      // Reject before reserving or calling the provider: an over-long clip is a
      // forged or non-client payload, never something the desktop produces.
      if (trustedAudioDurationSeconds > MAX_STT_AUDIO_SECONDS) {
        return jsonResponse({ error: "Audio clip too long" }, 413);
      }
      reservedCreditsCost = calculateReservationCredits(requestType, requestedModel, trustedAudioDurationSeconds);
      const reserveResult = await reserveUsageCredits(supabase, user.id, reservedCreditsCost);
      if (reserveResult instanceof Response) return reserveResult;
      reservation = reserveResult;
      generationDispatched = true;
      if (requestType === "openrouter_stt") {
        const stt = await proxyOpenRouterSTT(audioData, requestedModel, req.headers.get("x-language"));
        response = stt.response;
        servedModel = stt.servedModel;
        if (stt.maskedFailure) {
          // Filed against the failing model, not the one that rescued the
          // request, so the incident view attributes it correctly.
          recordHealth("error", stt.maskedFailure.code, stt.maskedFailure.model);
          if (
            stt.maskedFailure.code === "PROVIDER_OUT_OF_CREDIT" ||
            stt.maskedFailure.code === "PROVIDER_AUTH_FAILED"
          ) {
            console.error(
              `PROVIDER INCIDENT ${stt.maskedFailure.code} — ${health.provider} / ${stt.maskedFailure.model} (masked by fallback)`,
            );
          }
        }
        if (servedModel !== requestedModel) {
          // The fallback is dearer than the model the hold was sized for, so
          // settle up. STT rows are otherwise logged at the reserved figure.
          reservedCreditsCost = await settleReservedCredits(
            supabase,
            user.id,
            reservedCreditsCost,
            calculateReservationCredits(requestType, servedModel, trustedAudioDurationSeconds),
          );
        }
      } else {
        response = await proxyOpenAISTT(audioData, requestedModel);
      }
    } else if (requestType === "openrouter_decision") {
      const body = await req.json();
      const payloadError = validateLiveTurnDecisionPayload(body);
      if (payloadError) return jsonResponse({ error: payloadError }, 400);
      reservedCreditsCost = calculateReservationCredits(requestType, requestedModel, null, body);
      const reserveResult = await reserveUsageCredits(supabase, user.id, reservedCreditsCost);
      mark("reserve");
      if (reserveResult instanceof Response) return reserveResult;
      reservation = reserveResult;
      if (!openRouterApiKey) {
        response = jsonResponse({ error: "OpenRouter not configured" }, 503);
      } else {
        generationDispatched = true;
        const upstream = await fetchWithDeadline("https://openrouter.ai/api/alpha/decisions", {
          method: "POST",
          headers: {
            "Authorization": `Bearer ${openRouterApiKey}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify(buildJevDecisionRequest(body)),
        }, DECISION_DEADLINE_MS);
        const rawText = await upstream.text();
        mark("jev");
        console.log(`timing openrouter_decision ${timingMarks.join(",")}`);
        let raw: unknown = null;
        try { raw = JSON.parse(rawText); } catch { /* classified below as malformed */ }
        if (!upstream.ok) {
          response = new Response(rawText || JSON.stringify({ error: "OpenRouter decision failed" }), {
            status: upstream.status,
            headers: { ...corsHeaders, "Content-Type": "application/json" },
          });
        } else {
          const normalized = normalizeJevDecisionResponse(raw);
          response = jsonResponse(normalized.body, 200);
          finalTokenCounts = { tokensIn: normalized.tokensIn, tokensOut: normalized.tokensOut };
        }
      }
    } else if (VISION_REQUEST_TYPES.has(requestType)) {
      // Vision (multimodal) — screen capture analysis
      const body = await req.json();
      const payloadError = validateGenerationPayload(body);
      if (payloadError) return payloadError;
      if (typeof body.image_base64 !== "string" || body.image_base64.length === 0) {
        return jsonResponse({ error: "Image payload is required" }, 400);
      }
      if (estimateBase64DecodedBytes(body.image_base64) > MAX_VISION_IMAGE_BYTES) {
        return jsonResponse({ error: "Image payload too large" }, 413);
      }
      const imageMimeType = validatedVisionImageMimeType(body);
      if (imageMimeType instanceof Response) return imageMimeType;
      const systemInstruction = body.system_instruction || body.systemInstruction || null;
      const safetyError = await moderateOpenRouterInput({
        prompt: body.prompt, systemInstruction, temperature: 0, topP: 1, topK: 1, maxOutputTokens: null,
      }).catch(() => jsonResponse({ error: "OpenRouter safety moderation is unavailable" }, 503));
      if (safetyError) return safetyError;
      reservedCreditsCost = calculateReservationCredits(requestType, requestedModel, null, body);
      const reserveResult = await reserveUsageCredits(supabase, user.id, reservedCreditsCost);
      if (reserveResult instanceof Response) return reserveResult;
      reservation = reserveResult;
      const topP = body.topP ?? 0.95;
      const topK = body.topK ?? 40;
      const maxOutputTokens = resolveMaxOutputTokens(body);
      const visionOptions = {
        prompt: body.prompt,
        systemInstruction,
        inlineData: { mimeType: imageMimeType, data: body.image_base64 },
        temperature: body.temperature ?? 0.2,
        topP,
        topK,
        maxOutputTokens,
      };
      generationDispatched = true;
      const result = await proxyOpenRouterVision(VISION_MODEL, visionOptions);
      response = result.response;
      finalTokenCounts = result.tokenCounts;
      providerAccepted = result.providerAccepted === true;
    } else if (requestType === "openrouter_generate") {
      const body = await req.json();
      const payloadError = validateGenerationPayload(body);
      if (payloadError) return payloadError;
      const systemInstruction = body.system_instruction || body.systemInstruction || null;
      const topP = body.topP ?? 0.95;
      const topK = body.topK ?? 40;
      const maxOutputTokens = resolveMaxOutputTokens(body);
      const options = {
        prompt: body.prompt,
        systemInstruction,
        temperature: body.temperature ?? 0.7,
        topP,
        topK,
        maxOutputTokens,
      };
      const safetyError = await moderateOpenRouterInput(options)
        .catch(() => jsonResponse({ error: "OpenRouter safety moderation is unavailable" }, 503));
      if (safetyError) return safetyError;
      reservedCreditsCost = calculateReservationCredits(requestType, requestedModel, null, body);
      const reserveResult = await reserveUsageCredits(supabase, user.id, reservedCreditsCost);
      if (reserveResult instanceof Response) return reserveResult;
      reservation = reserveResult;
      generationDispatched = true;
      const result = await fetchOpenRouter(requestedModel, options);
      response = result.response;
      finalTokenCounts = result.tokenCounts;
    } else {
      // The closed request-type validation above means this branch is
      // openrouter_stream.
      const body = await req.json();
      const payloadError = validateGenerationPayload(body);
      if (payloadError) return payloadError;
      const systemInstruction = body.system_instruction || body.systemInstruction || null;
      const topP = body.topP ?? 0.95;
      const topK = body.topK ?? 40;
      const maxOutputTokens = resolveMaxOutputTokens(body);
      const options = {
        prompt: body.prompt,
        systemInstruction,
        temperature: body.temperature ?? 0.7,
        topP,
        topK,
        maxOutputTokens,
      };
      // Admission, profile authorization and input safety all precede paid work.
      const inputSafety = moderateOpenRouterInput(options)
        .catch(() => jsonResponse({ error: "OpenRouter safety moderation is unavailable" }, 503));
      const profileError = profileClaim ? await profileClaim : null;
      if (profileError) return profileError;
      mark("profile");
      const safetyError = await inputSafety;
      if (safetyError) return safetyError;
      reservedCreditsCost = calculateReservationCredits(requestType, requestedModel, null, body);
      const reserveResult = await reserveUsageCredits(supabase, user.id, reservedCreditsCost);
      mark("reserve");
      if (reserveResult instanceof Response) return reserveResult;
      reservation = reserveResult;
      generationDispatched = true;
      const result = await proxyOpenRouterStream(requestedModel, options, undefined, {
        onFirstText: () => mark("first_text"),
        onFirstRelease: () => {
          mark("first_release");
          console.log(`timing ${requestType} ${requestedModel} ${timingMarks.join(",")}`);
        },
      });
      mark("upstream");
      response = result.response;
      if (response.ok) response.headers.set("Server-Timing", timingMarks.join(", "));
      tokenCountsPromise = result.tokenCounts;
    }

    // Provider errors deliver no billable value to the user. Release the
    // reservation instead of consuming monthly credits for a 4xx/5xx response.
    if (!response.ok && reservation && !providerAccepted) {
      // Read the body to classify the failure, then hand the client an
      // equivalent response — `Response` bodies are single-use, so the original
      // cannot be forwarded once it has been consumed.
      const failureBody = await response.clone().text().catch(() => "");
      const code = classifyProviderFailure(response.status, failureBody);
      recordHealth("error", code);
      if (code === "PROVIDER_OUT_OF_CREDIT" || code === "PROVIDER_AUTH_FAILED") {
        // Loud, because this one does not resolve on its own.
        console.error(`PROVIDER INCIDENT ${code} — ${health.provider} / ${requestedModel}`);
      }
      await refundReservedCredits(supabase, user.id, reservedCreditsCost);
      reservation = null;

      // Never hand the provider's own response back to the client.
      //
      // Forwarding it verbatim meant an upstream 429 — the provider throttling
      // *us* — arrived at the app indistinguishable from this function's own
      // quota and rate-limit refusals, which are also 429. The client could
      // only read the status, so it told the user "Monthly AI credits
      // exhausted. Upgrade your plan" while their credits were barely touched.
      // That is a false upsell caused by our own supplier.
      //
      // A provider rate limit is a transient capacity problem on our side of
      // the contract, so it is reported as 503: the client already treats
      // 500-503 as `modelOverloaded` ("AI model is busy"), which is both true
      // and the state its retry logic is built for. `upgrade_required` is
      // always false here — nothing the user buys fixes our supplier.
      const providerStatus = code === "PROVIDER_RATE_LIMITED" ? 503 : response.status;
      const retryAfter = response.headers.get("retry-after");
      return new Response(
        JSON.stringify({
          error: providerErrorMessage(code),
          provider_error: code,
          upgrade_required: false,
        }),
        {
          status: providerStatus,
          headers: {
            ...corsHeaders,
            "Content-Type": "application/json",
            ...(retryAfter ? { "Retry-After": retryAfter } : {}),
          },
        },
      );
    }

    // 5. LOG USAGE (fire-and-forget, don't block response)
    const elapsedSeconds = (Date.now() - startTime) / 1000;
    recordHealth("ok");
    const durationSeconds = STT_REQUEST_TYPES.has(requestType)
      ? Math.max(1, trustedAudioDurationSeconds ?? elapsedSeconds)
      : elapsedSeconds;
    // This key belongs to one provider request, not one logging attempt.  Keep
    // it outside `doLog` so an ambiguous RPC failure can safely retry.
    const usageLogIdempotencyKey = crypto.randomUUID();

    const logUsage = (tokensIn: number, tokensOut: number, creditsCost: number) =>
      supabase.rpc("record_reserved_usage_v2", {
        p_user_id: user.id,
        p_request_type: requestType,
        p_model: servedModel,
        p_tokens_in: tokensIn,
        p_tokens_out: tokensOut,
        p_duration_seconds: durationSeconds,
        p_credits_cost: creditsCost,
        p_idempotency_key: usageLogIdempotencyKey,
      });

    // For streaming: wait for token counts to resolve, then log.
    // For non-streaming: counts are already available synchronously.
    const doLog = async () => {
      let counts: TokenCounts;
      try {
        counts = tokenCountsPromise
          ? await Promise.race([
            tokenCountsPromise,
            tokenCountsTimeout(STREAM_DEADLINE_MS + 5_000),
          ])
          : finalTokenCounts;
      } catch (error) {
        // Missing final usage after dispatch is not proof of zero cost. Keep
        // and record the conservative hold, including client cancellation.
        const { error: accountingError } = await logUsage(0, 0, reservedCreditsCost);
        if (accountingError) console.error("Incomplete stream usage log failed:", accountingError.message);
        recordHealth(
          "error",
          isOutboundRequestTimeout(error) ? "PROVIDER_TIMEOUT" : "PROVIDER_STREAM_FAILED",
        );
        throw error;
      }

      let actualCreditsCost = reservedCreditsCost;
      if (!STT_REQUEST_TYPES.has(requestType) && (counts.tokensIn > 0 || counts.tokensOut > 0)) {
        // Settle to what the provider actually reported, in either direction.
        // Capping at the reservation used to make every under-estimate free,
        // and the estimate under-counts most on non-Latin scripts.
        const measured = measuredCredits(requestedModel, counts);
        actualCreditsCost = await settleReservedCredits(
          supabase, user.id, reservedCreditsCost, measured,
        );
      }

      const { error: logErr } = await logUsage(counts.tokensIn, counts.tokensOut, actualCreditsCost);
      if (logErr) {
        console.error("Usage log failed, retrying:", logErr.message);
        await Promise.resolve(logUsage(counts.tokensIn, counts.tokensOut, actualCreditsCost)).catch(
          (err: Error) => console.error("Usage log retry failed:", err),
        );
      }
    };
    const logPromise = doLog().catch((err: Error) => console.error("Usage log error:", err));
    (globalThis as any).EdgeRuntime?.waitUntil?.(logPromise);

    // Tell the desktop how much burst headroom is left so it can stand down
    // speculation and prefetch *before* they start being rejected. A client that
    // learns about pressure only from 429s has already spent the round trip.
    return annotateResponseWithBudget(response, requestBudget);
  } catch (err) {
    recordHealth(
      "error",
      isOutboundRequestTimeout(err)
        ? "PROVIDER_TIMEOUT"
        : err instanceof Error ? err.name : "PROXY_ERROR",
    );
    if (reservation && !generationDispatched) {
      await refundReservedCredits(supabase, user.id, reservedCreditsCost);
    } else if (reservation) {
      const { error: accountingError } = await supabase.rpc("record_reserved_usage_v2", {
        p_user_id: user.id, p_request_type: requestType, p_model: servedModel,
        p_tokens_in: 0, p_tokens_out: 0,
        p_duration_seconds: trustedAudioDurationSeconds ?? (Date.now() - startTime) / 1000,
        p_credits_cost: reservedCreditsCost, p_idempotency_key: crypto.randomUUID(),
      });
      if (accountingError) console.error("Unknown provider outcome accounting failed:", accountingError.message);
    }
    console.error("Proxy error:", err);
    return new Response(JSON.stringify({
      error: isOutboundRequestTimeout(err)
        ? "AI provider timed out"
        : "AI service unavailable",
    }), {
      status: isOutboundRequestTimeout(err) ? 504 : 502,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
});
