import { classifyProviderFailure, providerErrorMessage, providerFailureSummary } from "./provider-failure.ts";
import { estimateTokensForText } from "./token-estimate.ts";
import { estimateImageTokens } from "./image-tokens.ts";
import {
  buildEmbeddingRequest,
  EMBEDDING_MODEL,
  EMBEDDING_PRICE_PER_MILLION,
  type EmbeddingRequest,
  QueryRateLimit,
  validateEmbeddingPayload,
  vectorsAsBase64,
} from "./embeddings.ts";
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { IncompleteStreamError, createModeratedOpenRouterSSEStream } from "./openrouter-stream.ts";
import { lookupGenerationUsage, reportedCostUSD } from "./openrouter-cost.ts";
import {
  ANSWER_MODEL_SPECS,
  answerModelSpec,
  modelForPlan,
  outputTokenLimit,
  reasoningParameter,
  PRIMARY_ANSWER_MODEL,
  resolveAnswerRoute,
  VISION_MODEL,
} from "./answer-models.ts";
import { annotateResponseWithBudget } from "./response-budget.ts";
import { DEVICE_ID_HEADER } from "../_shared/free-tier.ts";
import { admitAIRequest } from "./admission.ts";
import { userIdFromVerifiedJwt } from "./gateway-auth.ts";
import { generateWhileScreening, screenAndReserve, settledValue } from "./screen-and-reserve.ts";
import { UsageAccounting } from "./usage-accounting.ts";
import { parseWavDurationSeconds, wavDurationFloorSeconds } from "./wav-duration.ts";
import {
  buildJevDecisionRequest,
  JEV_ACCEPTED_MODELS,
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
  "openrouter_stt",
  "openrouter_generate",
  "openrouter_stream",
  "openrouter_vision",
  "openrouter_decision",
  "openrouter_warmup",
  "openrouter_embed",
]);
const STT_REQUEST_TYPES = new Set(["openrouter_stt"]);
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

/** The signed-in caller, from the gateway-verified access token (gateway-auth.ts). */
function authenticateUser(req: Request): { user: { id: string } } | Response {
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) {
    return new Response(JSON.stringify({ error: "Missing authorization" }), {
      status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
  const userId = userIdFromVerifiedJwt(authHeader);
  if (!userId) {
    return new Response(JSON.stringify({ error: "Invalid or expired token" }), {
      status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
  return { user: { id: userId } };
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

// Reservation rates in USD per 1M tokens, looked up by exact model id so a new
// model can never inherit another model's price by accident.
const TOKEN_PRICES: Record<string, { input: number; output: number; fee: number }> = {
  // Answer models reserve at the routing ceiling sent as `provider.max_price`,
  // so a hold can never be smaller than what any permitted endpoint charges.
  // They settle to OpenRouter's reported `usage.cost`; see openrouter-cost.ts.
  ...Object.fromEntries(Object.entries(ANSWER_MODEL_SPECS).map(([model, spec]) => [model, {
    input: spec.maxPrice.prompt,
    output: spec.maxPrice.completion,
    fee: OPENROUTER_FEE_FACTOR,
  }])),
  "typesafe/jev-1.13":      { input: 0.042, output: 0, fee: OPENROUTER_FEE_FACTOR },
  "typesafe/jev-1.14":      { input: 0.042, output: 0, fee: OPENROUTER_FEE_FACTOR },
  [EMBEDDING_MODEL]:        { input: EMBEDDING_PRICE_PER_MILLION, output: 0, fee: OPENROUTER_FEE_FACTOR },
};

// An unlisted model must never be cheap by accident. This rate is far above
// any served model, so a missing entry over-reserves and is reconciled down
// rather than being served below cost.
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
    return creditsForBilledUSD(model, counts.costUSD);
  }
  return creditsForTokens(model, counts.tokensIn, counts.tokensOut);
}

function creditsForBilledUSD(model: string, costUSD: number): number {
  const fee = tokenPricesPerMillion(model).fee;
  return roundCreditsUp((costUSD * fee * COST_BUFFER) / USD_PER_CREDIT);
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
    const providerRate = openRouterSTTRatePerMinute(requestedModel) * OPENROUTER_FEE_FACTOR;
    return roundCreditsUp((minutes * providerRate * COST_BUFFER) / USD_PER_CREDIT);
  }
  if (requestType === "openrouter_decision") {
    const turns = Array.isArray(body?.recent_turns) ? body.recent_turns : [];
    const text = [body?.text, body?.user_name, body?.last_answered, ...turns.map((turn: any) => turn?.text)]
      .filter((part) => typeof part === "string").join("\n");
    // Include the fixed state/questions schema as conservative prompt overhead.
    return creditsForTokens(requestedModel, estimateTokensForText(text) + 800, 0);
  }
  const inputEstimate = estimatedTextTokens(body);
  // Reserve for the floor a reasoning model is actually sent.
  const maxOutput = outputTokenLimit(requestedModel, resolveMaxOutputTokens(body));
  // Vision tokens are added by the provider, so the text estimate alone misses
  // them. Reserve for the image's own pixel size (2048px code captures count
  // ~2.5x a 1280px one) and settle to measured usage after the call.
  if (VISION_REQUEST_TYPES.has(requestType)) {
    const imageTokens = estimateImageTokens(body?.image_base64);
    return Math.max(5, creditsForTokens(requestedModel, inputEstimate + imageTokens, maxOutput));
  }
  return creditsForTokens(requestedModel, inputEstimate, maxOutput);
}

async function reserveUsageCredits(
  accounting: UsageAccounting,
  creditsCost: number,
): Promise<UsageReservation | Response> {
  const userId = accounting.userId;
  const { data, error } = await accounting.reserve(creditsCost);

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
    console.error("reserve_ai_usage RPC error:", error.message, error.code);
    return jsonResponse({ error: "Usage accounting unavailable" }, 503);
  }

  const row = data?.[0];
  if (!row?.allowed) {
    // Every 429 this function can emit says "Usage limit exceeded" or nothing
    // useful, which made a refused request impossible to attribute from the
    // outside: three different gates, one indistinguishable response.
    console.warn(
      `REFUSED reserve_ai_usage user=${userId} cost=${creditsCost} ` +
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


function tokenCountsFromUsage(data: any): TokenCounts {
  const usage = data?.usageMetadata;
  return {
    tokensIn: usage?.promptTokenCount ?? 0,
    tokensOut: usage?.candidatesTokenCount ?? 0,
  };
}

/**
 * Provider routing per model (answer-models.ts). Models whose prompt cache
 * lives per provider (GPT-6 Luna, Claude) are pinned to a provider order; the
 * open-weight models have dozens of interchangeable endpoints, so they are
 * latency-sorted under the price ceiling.
 */
function openRouterProviderPreferences(model: string): Record<string, unknown> {
  const spec = answerModelSpec(model) ?? ANSWER_MODEL_SPECS[PRIMARY_ANSWER_MODEL];
  const shared = {
    data_collection: "deny",
    allow_fallbacks: true,
    // Latency sorting alone will pick a 5x-priced endpoint if it is fastest.
    max_price: spec.maxPrice,
  };
  if (spec.providerOrder) {
    return { ...shared, order: spec.providerOrder };
  }
  return {
    ...shared,
    sort: "latency",
    // Prefer endpoints whose recent p90 TTFT stays inside the live-coaching budget.
    // This is a preference, not a hard filter, so fallbacks still preserve availability.
    preferred_max_latency: { p90: 2.0 },
  };
}

/**
 * System messages for `model`. The profile-bearing system instruction is the
 * stable prefix of every turn in a meeting; Anthropic caches it only when it is
 * marked, so it carries `cache_control` there (cached reads bill at 10%).
 */
function openRouterSystemMessages(model: string, systemInstruction: string | null | undefined): Record<string, unknown>[] {
  const messages: Record<string, unknown>[] = [];
  if (systemInstruction) {
    messages.push({
      role: "system",
      content: answerModelSpec(model)?.explicitPromptCache
        ? [{ type: "text", text: systemInstruction, cache_control: { type: "ephemeral" } }]
        : systemInstruction,
    });
  }
  messages.push({ role: "system", content: OPENROUTER_SAFETY_INSTRUCTION });
  return messages;
}

function openRouterRequestBody(model: string, options: AnswerRequestOptions, stream: boolean): Record<string, unknown> {
  const messages = openRouterSystemMessages(model, options.systemInstruction);
  messages.push({ role: "user", content: options.prompt });
  const body: Record<string, unknown> = {
    model,
    messages,
    stream,
    // Live coaching needs a visible first answer, not a short output budget
    // consumed by thinking: reasoning is off, or at the lowest effort where a
    // model refuses to turn it off (answer-models.ts).
    reasoning: reasoningParameter(model),
    temperature: options.temperature,
    top_p: options.topP,
    provider: openRouterProviderPreferences(model),
    // Ask for the billed USD on every request so settlement is exact.
    usage: { include: true },
  };
  if (typeof options.maxOutputTokens === "number") body.max_tokens = outputTokenLimit(model, options.maxOutputTokens);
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
    ...openRouterSystemMessages(model, options.systemInstruction),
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

const EMBED_QUERY_DEADLINE_MS = 4_000;
const EMBED_DOCUMENT_DEADLINE_MS = 30_000;
const embedQueryLimit = new QueryRateLimit();

async function fetchEmbeddings(request: EmbeddingRequest): Promise<
  { ok: true; vectors: string[]; tokens: number; costUSD?: number } | { ok: false; status: number; error: string }
> {
  try {
    const upstream = await fetchWithDeadline("https://openrouter.ai/api/v1/embeddings", {
      method: "POST",
      headers: { "Authorization": `Bearer ${openRouterApiKey}`, "Content-Type": "application/json" },
      body: JSON.stringify(buildEmbeddingRequest(request)),
    }, request.inputType === "query" ? EMBED_QUERY_DEADLINE_MS : EMBED_DOCUMENT_DEADLINE_MS);
    const body = await upstream.json().catch(() => null);
    const vectors = upstream.ok ? vectorsAsBase64(body?.data, request.inputs.length) : null;
    if (!vectors) {
      console.error("embedding provider failed", upstream.status, JSON.stringify(body)?.slice(0, 300));
      return { ok: false, status: upstream.ok ? 502 : upstream.status, error: "Embedding provider failed" };
    }
    const usage = body?.usage ?? {};
    return {
      ok: true,
      vectors,
      tokens: usage.prompt_tokens ?? usage.total_tokens ?? 0,
      costUSD: reportedCostUSD(usage),
    };
  } catch (error) {
    const timedOut = isOutboundRequestTimeout(error);
    return { ok: false, status: timedOut ? 504 : 502, error: timedOut ? "Embedding timed out" : "Embedding provider failed" };
  }
}

/**
 * `openrouter_embed`. A `query` never touches the database: admission and
 * credit holds are database transactions that stall for seconds on this
 * instance, and a question's embedding runs on the live path. A `document`
 * batch is metered: credit hold (which also enforces balance and email
 * verification), dispatch, then settlement on the billed cost.
 */
async function handleEmbedding(req: Request, userId: string, model: string, startedAt: number): Promise<Response> {
  if (model !== EMBEDDING_MODEL) return jsonResponse({ error: "Unsupported embedding model" }, 403);
  if (!openRouterApiKey) return jsonResponse({ error: "OpenRouter not configured" }, 503);
  const request = validateEmbeddingPayload(await req.json().catch(() => null));
  if (typeof request === "string") return jsonResponse({ error: request }, 400);

  if (request.inputType === "query") {
    if (!embedQueryLimit.allow(userId)) {
      return new Response(JSON.stringify({ error: "Too many embedding requests" }), {
        status: 429, headers: { ...corsHeaders, "Content-Type": "application/json", "Retry-After": "5" },
      });
    }
    const result = await fetchEmbeddings(request);
    console.log(`timing openrouter_embed query upstream;dur=${Math.round(performance.now() - startedAt)} ok=${result.ok}`);
    if (!result.ok) return jsonResponse({ error: result.error }, result.status);
    return jsonResponse({ model, vectors: result.vectors }, 200);
  }

  const supabase = createClient(supabaseUrl, supabaseServiceKey);
  const accounting = new UsageAccounting(supabase, userId, "openrouter_embed", model);
  const inputTokens = estimateTokensForText(request.inputs.join("\n"));
  const reserved = creditsForTokens(model, inputTokens, 0);
  const reservation = await reserveUsageCredits(accounting, reserved);
  if (reservation instanceof Response) return reservation;
  try {
    await accounting.dispatch();
  } catch {
    await accounting.complete({ outcome: "refunded", model, credits: 0, tokensIn: 0, tokensOut: 0, durationSeconds: 0 });
    return jsonResponse({ error: "Usage accounting unavailable" }, 503);
  }
  const result = await fetchEmbeddings(request);
  const durationSeconds = (performance.now() - startedAt) / 1000;
  if (!result.ok) {
    await accounting.complete({ outcome: "refunded", model, credits: 0, tokensIn: 0, tokensOut: 0, durationSeconds });
    return jsonResponse({ error: result.error }, result.status);
  }
  const credits = measuredCredits(model, { tokensIn: result.tokens || inputTokens, tokensOut: 0, costUSD: result.costUSD });
  await accounting.complete({ outcome: "settled", model, credits, tokensIn: result.tokens || inputTokens, tokensOut: 0, durationSeconds });
  console.log(`timing openrouter_embed document inputs=${request.inputs.length} dur=${Math.round(durationSeconds * 1000)} credits=${credits}`);
  return jsonResponse({ model, vectors: result.vectors, credits }, 200);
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

  // 1. AUTHENTICATE
  const authResult = authenticateUser(req);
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
  let requestedModel = route.model;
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
  if (requestType === "openrouter_decision" && !JEV_ACCEPTED_MODELS.has(requestedModel)) {
    return jsonResponse({ error: "Unsupported decision model" }, 403);
  }
  if (requestType === "openrouter_embed") {
    return await handleEmbedding(req, user.id, requestedModel, timingStart);
  }

  // A live answer's input screening is an OpenAI round trip (~0.5-1 s from
  // Singapore). It starts here, before admission, so it overlaps the database
  // work instead of following it; the model still starts only once it passes.
  let liveAnswer: { body: any; options: AnswerRequestOptions; screening: Promise<Response | null> } | null = null;
  if (requestType === "openrouter_stream") {
    const body = await req.json().catch(() => null);
    const payloadError = validateGenerationPayload(body);
    if (payloadError) return payloadError;
    const options = {
      prompt: body.prompt,
      systemInstruction: body.system_instruction || body.systemInstruction || null,
      temperature: body.temperature ?? 0.7,
      topP: body.topP ?? 0.95,
      topK: body.topK ?? 40,
      maxOutputTokens: resolveMaxOutputTokens(body),
    };
    const screening = moderateOpenRouterInput(options)
      .catch(() => jsonResponse({ error: "OpenRouter safety moderation is unavailable" }, 503))
      .finally(() => mark("moderated"));
    liveAnswer = { body, options, screening };
  }

  const supabase = createClient(supabaseUrl, supabaseServiceKey);
  const profileId = req.headers.get("x-profile-id")?.trim() || LEGACY_PROFILE_ID;
  if (!STT_REQUEST_TYPES.has(requestType) && profileId !== LEGACY_PROFILE_ID && !UUID_PATTERN.test(profileId)) {
    return jsonResponse({ error: "Invalid profile identifier" }, 400);
  }
  // A live answer's credit hold runs beside admission instead of after it:
  // each is a database transaction, and on this instance either can stall for
  // a second or more, so waiting for them in turn added the stalls together.
  // They cannot deadlock: admission locks the per-user advisory key and the
  // `request_budgets` row; the hold locks a per-request key and the
  // `usage_summaries` / `credit_pack_balances` rows. A hold taken for a request
  // admission then refuses is refunded at once, so it never costs credits.
  // Background requests (prefetch) keep the sequential order: admission sheds
  // them most often, and a hold-then-refund would be two extra writes on a
  // database short of disk I/O, for a request nobody is waiting on.
  const priority = req.headers.get("x-request-priority") === "background" ? "background" : "interactive";
  let liveHold: { accounting: UsageAccounting; credits: number; result: Promise<UsageReservation | Response> } | null = null;
  if (liveAnswer && priority === "interactive") {
    const holdAccounting = new UsageAccounting(supabase, user.id, requestType, requestedModel);
    const credits = calculateReservationCredits(requestType, requestedModel, null, liveAnswer.body);
    const result = reserveUsageCredits(holdAccounting, credits)
      .catch((error) => {
        console.error("reserve_ai_usage call failed:", error instanceof Error ? error.message : error);
        return jsonResponse({ error: "Usage accounting unavailable" }, 503);
      })
      .finally(() => mark("reserved"));
    liveHold = { accounting: holdAccounting, credits, result };
  }
  const releaseLiveHold = async () => {
    if (!liveHold || (await liveHold.result) instanceof Response) return;
    await liveHold.accounting.complete({ outcome: "refunded", model: requestedModel, credits: 0, tokensIn: 0, tokensOut: 0, durationSeconds: 0 });
  };

  const admission = await admitAIRequest(supabase, user.id, requestType, priority,
    STT_REQUEST_TYPES.has(requestType) ? null : profileId.toLowerCase(),
    req.headers.get(DEVICE_ID_HEADER), requestedCapability, corsHeaders);
  mark("admission");
  if (admission instanceof Response) {
    // Admission's refusal (credits, verification, Free limits, rate budget)
    // is the one the client acts on, as when it ran first.
    await releaseLiveHold();
    return admission;
  }
  const { plan, budget: requestBudget } = admission;
  // Premium models are served only to plans that include them; everyone else
  // gets the primary model at its price (see `modelForPlan`).
  const planModel = modelForPlan(requestedModel, plan.planId,
    VISION_REQUEST_TYPES.has(requestType) ? VISION_MODEL : PRIMARY_ANSWER_MODEL);
  if (planModel !== requestedModel) {
    console.log(`model ${requestedModel} not on plan ${plan.planId}; serving ${planModel}`);
    requestedModel = planModel;
    // The hold was sized for the premium model. A granted one stays (it only
    // over-holds; settlement charges the served model's billed cost); a refused
    // one must not read as "out of credits" when the cheaper model would fit,
    // so the request reserves again at the served model's price.
    if (liveHold && (await liveHold.result) instanceof Response) liveHold = null;
  }
  const startTime = Date.now();
  const accounting = liveHold?.accounting ?? new UsageAccounting(supabase, user.id,
    requestType === "openrouter_warmup" ? "openrouter_generate" : requestType, requestedModel);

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
      const admission = await reserveUsageCredits(accounting, reserved);
      if (admission instanceof Response) return admission;
      let charge = reserved;
      let outcome: "settled" | "refunded" | "unknown" = "unknown";
      let warmDispatched = false;
      let counts: TokenCounts = { tokensIn: 0, tokensOut: 0 };
      const modelStart = performance.now();
      try {
        await accounting.dispatch();
        warmDispatched = true;
        const warm = await fetchWithDeadline("https://openrouter.ai/api/v1/chat/completions", {
          method: "POST",
          headers: { "Authorization": `Bearer ${openRouterApiKey}`, "Content-Type": "application/json" },
          body: JSON.stringify(openRouterRequestBody(PRIMARY_ANSWER_MODEL, options, false)),
        }, WARMUP_DEADLINE_MS);
        if (!warm.ok) {
          await warm.body?.cancel();
          charge = 0;
          outcome = "refunded";
        } else {
          const result = await warm.json();
          counts = { tokensIn: result.usage?.prompt_tokens ?? 0, tokensOut: result.usage?.completion_tokens ?? 0, costUSD: reportedCostUSD(result.usage) };
          if (counts.tokensIn > 0 || counts.tokensOut > 0 || counts.costUSD !== undefined) {
            charge = measuredCredits(PRIMARY_ANSWER_MODEL, counts);
          }
          outcome = "settled";
          modelMs = Math.round(performance.now() - modelStart);
        }
      } catch {
        // Dispatch may have incurred input cost even if transport/usage failed.
        // Keep the admitted hold; no caller-controlled retry gets a free warmup.
        if (!warmDispatched) outcome = "refunded";
      }
      await accounting.complete({ outcome, model: PRIMARY_ANSWER_MODEL, credits: charge,
        tokensIn: counts.tokensIn, tokensOut: counts.tokensOut, durationSeconds: (performance.now() - modelStart) / 1000 });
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

  let reservation: UsageReservation | null = null;
  let generationDispatched = false;
  let reservedCreditsCost = 1;
  // Input-token estimate behind a stream's reservation, kept for settling a
  // stream that ends before its usage chunk.
  let streamInputTokens = 0;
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
      const reserveResult = await reserveUsageCredits(accounting, reservedCreditsCost);
      if (reserveResult instanceof Response) return reserveResult;
      reservation = reserveResult;
      await accounting.dispatch();
      generationDispatched = true;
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
        reservedCreditsCost = calculateReservationCredits(requestType, servedModel, trustedAudioDurationSeconds);
      }
    } else if (requestType === "openrouter_decision") {
      const body = await req.json();
      const payloadError = validateLiveTurnDecisionPayload(body);
      if (payloadError) return jsonResponse({ error: payloadError }, 400);
      reservedCreditsCost = calculateReservationCredits(requestType, requestedModel, null, body);
      const reserveResult = await reserveUsageCredits(accounting, reservedCreditsCost);
      mark("reserve");
      if (reserveResult instanceof Response) return reserveResult;
      reservation = reserveResult;
      if (!openRouterApiKey) {
        response = jsonResponse({ error: "OpenRouter not configured" }, 503);
      } else {
        await accounting.dispatch();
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
      const reserveResult = await reserveUsageCredits(accounting, reservedCreditsCost);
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
      await accounting.dispatch();
      generationDispatched = true;
      // `resolveAnswerRoute` already chose a vision-capable model.
      const result = await proxyOpenRouterVision(requestedModel, visionOptions);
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
      reservedCreditsCost = calculateReservationCredits(requestType, requestedModel, null, body);
      const reserveResult = await screenAndReserve(
        () => moderateOpenRouterInput(options)
          .catch(() => jsonResponse({ error: "OpenRouter safety moderation is unavailable" }, 503)),
        () => reserveUsageCredits(accounting, reservedCreditsCost),
        () => accounting.complete({ outcome: "refunded", model: requestedModel, credits: 0, tokensIn: 0, tokensOut: 0, durationSeconds: 0 }),
      );
      if (reserveResult instanceof Response) return reserveResult;
      reservation = reserveResult;
      await accounting.dispatch();
      generationDispatched = true;
      const result = await fetchOpenRouter(requestedModel, options);
      response = result.response;
      finalTokenCounts = result.tokenCounts;
    } else {
      // The closed request-type validation above means this branch is
      // openrouter_stream, parsed and already being screened before admission.
      const { body, options, screening } = liveAnswer!;
      // Admission, profile authorization and the credit hold precede paid
      // work; screening and the hold started beside admission. Input safety
      // no longer delays the model: it starts once the hold is in place, and
      // its output is released only after screening passes (see
      // `generateWhileScreening`).
      const hold = liveHold;
      reservedCreditsCost = hold ? hold.credits : calculateReservationCredits(requestType, requestedModel, null, body);
      streamInputTokens = estimatedTextTokens(body);
      const refundHold = () => accounting.complete({ outcome: "refunded", model: requestedModel, credits: 0, tokensIn: 0, tokensOut: 0, durationSeconds: 0 });
      const reserveResult = await (hold ? hold.result : reserveUsageCredits(accounting, reservedCreditsCost).finally(() => mark("reserved")));
      mark("reserve");
      // A refusal already known costs no provider work. When both refuse, the
      // safety refusal wins, as before.
      const earlyRefusal = reserveResult instanceof Response ? await screening : await settledValue(screening);
      if (earlyRefusal) {
        if (!(reserveResult instanceof Response)) await refundHold();
        return earlyRefusal;
      }
      if (reserveResult instanceof Response) return reserveResult;
      reservation = reserveResult;
      await accounting.dispatch();
      mark("dispatch");
      generationDispatched = true;
      // The stream buffers provider text while screening runs, so text is
      // released to the client only once it is both written and screened.
      let textBuffered = false;
      let screenPassed = false;
      let releaseLogged = false;
      const logFirstRelease = () => {
        if (releaseLogged || !textBuffered || !screenPassed) return;
        releaseLogged = true;
        mark("first_release");
        console.log(`timing ${requestType} ${requestedModel} ${timingMarks.join(",")}`);
      };
      const screened = await generateWhileScreening(
        screening,
        (signal) => proxyOpenRouterStream(requestedModel, options, signal, {
          onFirstText: () => mark("first_text"),
          onFirstRelease: () => {
            textBuffered = true;
            logFirstRelease();
          },
        }),
        async (generation) => {
          const { response: discarded, tokenCounts } = await generation;
          tokenCounts.catch(() => undefined);
          await discarded.body?.cancel("Input refused by moderation").catch(() => undefined);
        },
      );
      mark("upstream");
      if ("blocked" in screened) {
        // The provider already started; that cost is ours. The user is refunded.
        console.warn(`SCREENED_AFTER_DISPATCH ${requestedModel} status=${screened.blocked.status}`);
        await refundHold();
        reservation = null;
        return screened.blocked;
      }
      screenPassed = true;
      logFirstRelease();
      const result = screened.result;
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
        // Loud, because this one does not resolve on its own. The provider's
        // own words say which account or limit it means: a 402 from OpenRouter
        // can be the balance, a key's credit limit or a per-model restriction,
        // and answers kept working while MAI-Transcribe was refused.
        console.error(
          `PROVIDER INCIDENT ${code} — ${health.provider} / ${requestedModel}: ${providerFailureSummary(failureBody)}`,
        );
      }
      await accounting.complete({ outcome: "refunded", model: servedModel, credits: 0, tokensIn: 0, tokensOut: 0, durationSeconds: 0 });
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
    const doLog = async () => {
      let counts: TokenCounts;
      try {
        counts = tokenCountsPromise
          ? await Promise.race([tokenCountsPromise, tokenCountsTimeout(STREAM_DEADLINE_MS + 5_000)])
          : finalTokenCounts;
      } catch (error) {
        if (error instanceof IncompleteStreamError) {
          // Charging the whole reservation billed a cancelled answer ~7x what
          // it cost (5% of streams, Oct 2026). Settle on what OpenRouter billed
          // for the generation, else on the tokens that had arrived.
          const billed = error.generationId
            ? await lookupGenerationUsage(error.generationId, openRouterApiKey)
            : undefined;
          const tokensIn = billed?.tokensIn || streamInputTokens;
          const tokensOut = billed?.tokensOut || estimateTokensForText(error.outputText);
          const credits = billed
            ? creditsForBilledUSD(requestedModel, billed.costUSD)
            : creditsForTokens(requestedModel, tokensIn, tokensOut);
          await accounting.complete({ outcome: "settled", model: servedModel,
            credits: Math.min(credits, reservedCreditsCost), tokensIn, tokensOut, durationSeconds });
          if (!error.closedByClient) recordHealth("error", "PROVIDER_STREAM_FAILED");
          return;
        }
        await accounting.complete({ outcome: "unknown", model: servedModel, credits: reservedCreditsCost,
          tokensIn: 0, tokensOut: 0, durationSeconds });
        recordHealth("error", isOutboundRequestTimeout(error) ? "PROVIDER_TIMEOUT" : "PROVIDER_STREAM_FAILED");
        return;
      }
      const credits = !STT_REQUEST_TYPES.has(requestType) && (counts.tokensIn > 0 || counts.tokensOut > 0 || counts.costUSD !== undefined)
        ? measuredCredits(requestedModel, counts) : reservedCreditsCost;
      await accounting.complete({ outcome: "settled", model: servedModel, credits,
        tokensIn: counts.tokensIn, tokensOut: counts.tokensOut, durationSeconds });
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
      await accounting.complete({ outcome: "refunded", model: servedModel, credits: 0, tokensIn: 0, tokensOut: 0, durationSeconds: 0 });
    } else if (reservation) {
      await accounting.complete({ outcome: "unknown", model: servedModel, credits: reservedCreditsCost,
        tokensIn: 0, tokensOut: 0, durationSeconds: trustedAudioDurationSeconds ?? (Date.now() - startTime) / 1000 });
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
