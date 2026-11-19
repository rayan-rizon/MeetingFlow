import { classifyProviderFailure, providerErrorMessage, providerFailureSummary } from "./provider-failure.ts";
import { estimateTokensForText } from "./token-estimate.ts";
import {
  calculateReservationCredits,
  creditsForTokens,
  estimatedTextTokens,
  MAX_OUTPUT_TOKENS,
  measuredCredits,
  OPENROUTER_STT_FALLBACK_MODEL,
  resolveMaxOutputTokens,
  STT_REQUEST_TYPES,
  VISION_REQUEST_TYPES,
} from "./credit-pricing.ts";
import {
  buildEmbeddingRequest,
  EMBEDDING_MODEL,
  embeddingFailure,
  embeddingOutcome,
  type EmbeddingRequest,
  type EmbeddingResult,
  QueryRateLimit,
  validateEmbeddingPayload,
} from "./embeddings.ts";
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { createModeratedOpenRouterSSEStream } from "./openrouter-stream.ts";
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
import { MeteredCall, UsageAccounting } from "../_shared/metered-call.ts";
import { MeteredRequest, type MeteredEnvironment, type MeteredProviderResult } from "./metered-request.ts";
import { parseWavDurationSeconds, wavDurationFloorSeconds } from "./wav-duration.ts";
import {
  DECISION_PRIMARY_MODEL,
  decideWithFallback,
  JEV_ACCEPTED_MODELS,
  validateLiveTurnDecisionPayload,
} from "./live-turn-decision.ts";
import { type ModerationVerdict, ScreenedInstructionCache } from "./instruction-screen.ts";
import {
  fetchWithDeadline,
  isOutboundRequestTimeout,
} from "../_shared/outbound-fetch.ts";
import { jsonResponder, RFC_UUID } from "../_shared/http.ts";
import { type PayloadProblem, validateGenerationPayload, validateVisionPayload } from "./payload-validation.ts";
import { openRouterResponseText, toGeminiCompatibleOpenRouterPayload } from "./openrouter-payload.ts";
import { fallbackServedTheRequest, shouldFallBackToSecondaryModel, sttLanguageCode } from "./stt-routing.ts";
import { moderationChunks, moderationVerdictFromBody } from "./moderation.ts";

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
const MODERATION_DEADLINE_MS = 15_000;
const GENERATION_DEADLINE_MS = 90_000;
const STREAM_DEADLINE_MS = 120_000;
const WARMUP_DEADLINE_MS = 8_000;
const MAX_WARMUP_INSTRUCTION_CHARACTERS = 60_000;
const TRANSCRIPTION_DEADLINE_MS = 90_000;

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

const jsonResponse = jsonResponder({ ...corsHeaders, "Content-Type": "application/json" });

function problemResponse(problem: PayloadProblem): Response {
  return jsonResponse({ error: problem.error }, problem.status);
}


const LEGACY_PROFILE_ID = "00000000-0000-0000-0000-000000000000";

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

  const verdict = moderationVerdictFromBody(data);
  if (verdict === "unavailable") console.warn("MODERATION_UNAVAILABLE malformed response");
  return verdict;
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
  const languageCode = sttLanguageCode(language);

  let servedModel = model;
  let result = await requestOpenRouterSTT(audioBase64, model, languageCode);

  // Retry once on the other model after a capacity refusal, and only with an
  // explicit language (see stt-routing.ts for why that gate matters).
  let maskedFailure: MaskedSTTFailure | undefined;
  if (shouldFallBackToSecondaryModel({
    status: result.status, languageCode, model, fallbackModel: OPENROUTER_STT_FALLBACK_MODEL,
  })) {
    console.warn(`STT ${model} returned ${result.status}; falling back to ${OPENROUTER_STT_FALLBACK_MODEL}`);
    const primaryStatus = result.status;
    const primaryBody = result.body;
    const fallback = await requestOpenRouterSTT(audioBase64, OPENROUTER_STT_FALLBACK_MODEL, languageCode);
    // Only adopt the fallback if it actually did better — otherwise report the
    // primary's failure, which is the more accurate diagnosis.
    if (fallbackServedTheRequest(fallback.status)) {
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

function answerOptions(body: any, defaultTemperature: number): AnswerRequestOptions {
  return { prompt: body.prompt, systemInstruction: body.system_instruction || body.systemInstruction || null,
    temperature: body.temperature ?? defaultTemperature, topP: body.topP ?? 0.95, topK: body.topK ?? 40,
    maxOutputTokens: resolveMaxOutputTokens(body) };
}

function meteredEnvironment(identity: { db: any; userId: string; requestType: string },
  telemetry: Pick<MeteredEnvironment, "mark" | "health"> = {}): MeteredEnvironment {
  return {
    call: model => new MeteredCall(new UsageAccounting(identity.db, identity.userId, identity.requestType, model), jsonResponse),
    unavailable: () => jsonResponse({ error: "Usage accounting unavailable" }, 503),
    background: work => { (globalThis as any).EdgeRuntime?.waitUntil?.(work); },
    lookupGeneration: id => lookupGenerationUsage(id, openRouterApiKey),
    usageDeadlineMs: STREAM_DEADLINE_MS + 5_000,
    ...telemetry,
  };
}

const EMBED_QUERY_DEADLINE_MS = 4_000;
const EMBED_DOCUMENT_DEADLINE_MS = 30_000;
const embedQueryLimit = new QueryRateLimit();

async function fetchEmbeddings(request: EmbeddingRequest): Promise<EmbeddingResult> {
  try {
    const upstream = await fetchWithDeadline("https://openrouter.ai/api/v1/embeddings", {
      method: "POST",
      headers: { "Authorization": `Bearer ${openRouterApiKey}`, "Content-Type": "application/json" },
      body: JSON.stringify(buildEmbeddingRequest(request)),
    }, request.inputType === "query" ? EMBED_QUERY_DEADLINE_MS : EMBED_DOCUMENT_DEADLINE_MS);
    const body = await upstream.json().catch(() => null);
    const outcome = embeddingOutcome(upstream, body, request.inputs.length);
    if (!outcome.ok) console.error("embedding provider failed", upstream.status, JSON.stringify(body)?.slice(0, 300));
    return outcome;
  } catch (error) {
    return embeddingFailure(error);
  }
}

/**
 * Both embedding shapes pass shared account, Free eligibility and request
 * budgets before provider work. Queries remain free; document batches also
 * reserve credits and settle on measured usage.
 */
async function handleEmbedding(req: Request, userId: string, model: string, startedAt: number): Promise<Response> {
  if (model !== EMBEDDING_MODEL) return jsonResponse({ error: "Unsupported embedding model" }, 403);
  if (!openRouterApiKey) return jsonResponse({ error: "OpenRouter not configured" }, 503);
  const request = validateEmbeddingPayload(await req.json().catch(() => null));
  if (typeof request === "string") return jsonResponse({ error: request }, 400);

  const db = createClient(supabaseUrl, supabaseServiceKey);
  const admit = () => admitAIRequest(db, userId, `openrouter_embed_${request.inputType}`,
    "interactive", null, req.headers.get(DEVICE_ID_HEADER), null, corsHeaders);
  if (request.inputType === "document") {
    const metered = await MeteredRequest.admit({ model, admission: admit, resolveModel: model => model },
      meteredEnvironment({ db, userId, requestType: "openrouter_embed" }));
    return metered instanceof Response ? metered : await handleDocumentEmbedding(request, metered, startedAt);
  }
  const admission = await admit();
  return admission instanceof Response ? admission : await handleQueryEmbedding(request, userId, model, startedAt);
}

/** One short question, free after shared admission; a local limiter also sheds bursts. */
async function handleQueryEmbedding(
  request: EmbeddingRequest,
  userId: string,
  model: string,
  startedAt: number,
): Promise<Response> {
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

/** A batch of reference-document passages: credit hold, dispatch, then settle on the billed cost. */
async function handleDocumentEmbedding(request: EmbeddingRequest, metered: MeteredRequest, startedAt: number): Promise<Response> {
  const model = metered.model;
  const inputTokens = estimateTokensForText(request.inputs.join("\n"));
  try {
    const result = await metered.execute({
      credits: creditsForTokens(model, inputTokens, 0), waitForSettlement: true,
      generate: async () => {
        const embedded = await fetchEmbeddings(request);
        if (!embedded.ok) return { response: jsonResponse({ error: embedded.error }, embedded.status), usage: { tokensIn: 0, tokensOut: 0 } };
        const usage = { tokensIn: embedded.tokens || inputTokens, tokensOut: 0, costUSD: embedded.costUSD };
        const credits = measuredCredits(model, usage);
        console.log(`timing openrouter_embed document inputs=${request.inputs.length} dur=${Math.round(performance.now() - startedAt)} credits=${credits}`);
        return { response: jsonResponse({ model, vectors: embedded.vectors, credits }, 200), usage };
      },
    });
    return result instanceof Response ? result : result.response;
  } catch {
    return jsonResponse({ error: "Usage accounting unavailable" }, 503);
  }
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
  // work; output is released only after a clean screening verdict.
  let liveAnswer: { body: any; options: AnswerRequestOptions; screening: Promise<Response | null> } | null = null;
  if (requestType === "openrouter_stream") {
    const body = await req.json().catch(() => null);
    const payloadProblem = validateGenerationPayload(body);
    if (payloadProblem) return problemResponse(payloadProblem);
    const options = answerOptions(body, 0.7);
    const screening = moderateOpenRouterInput(options)
      .catch(() => jsonResponse({ error: "OpenRouter safety moderation is unavailable" }, 503))
      .finally(() => mark("moderated"));
    liveAnswer = { body, options, screening };
  }

  const supabase = createClient(supabaseUrl, supabaseServiceKey);
  const profileId = req.headers.get("x-profile-id")?.trim() || LEGACY_PROFILE_ID;
  if (!STT_REQUEST_TYPES.has(requestType) && profileId !== LEGACY_PROFILE_ID && !RFC_UUID.test(profileId)) {
    return jsonResponse({ error: "Invalid profile identifier" }, 400);
  }
  const priority = req.headers.get("x-request-priority") === "background" ? "background" : "interactive";
  const metered = await MeteredRequest.admit({
    model: requestedModel,
    earlyCredits: liveAnswer && priority === "interactive"
      ? calculateReservationCredits(requestType, requestedModel, null, liveAnswer.body) : undefined,
    admission: () => admitAIRequest(supabase, user.id, requestType, priority,
      STT_REQUEST_TYPES.has(requestType) ? null : profileId.toLowerCase(),
      req.headers.get(DEVICE_ID_HEADER), requestedCapability, corsHeaders),
    resolveModel: (model, admitted) => requestType === "openrouter_warmup" ? PRIMARY_ANSWER_MODEL
      : modelForPlan(model, admitted.plan.planId, VISION_REQUEST_TYPES.has(requestType) ? VISION_MODEL : PRIMARY_ANSWER_MODEL),
  }, meteredEnvironment({ db: supabase, userId: user.id,
    requestType: requestType === "openrouter_warmup" ? "openrouter_generate" : requestType },
    { mark, health: requestType === "openrouter_warmup" ? undefined : (status, failure) => recordHealth(status, failure) }));
  if (metered instanceof Response) return metered;
  requestedModel = metered.model;
  const { plan, budget: requestBudget } = metered.admission;
  const startTime = Date.now();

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
      const modelStart = performance.now();
      try {
        const outcome = await metered.execute({ credits: reserved, waitForSettlement: true,
          generate: async () => {
            const warm = await fetchWithDeadline("https://openrouter.ai/api/v1/chat/completions", {
              method: "POST", headers: { "Authorization": `Bearer ${openRouterApiKey}`, "Content-Type": "application/json" },
              body: JSON.stringify(openRouterRequestBody(PRIMARY_ANSWER_MODEL, options, false)),
            }, WARMUP_DEADLINE_MS);
            if (!warm.ok) {
              await warm.body?.cancel();
              return { response: warm, usage: { tokensIn: 0, tokensOut: 0 } };
            }
            const result = await warm.json();
            modelMs = Math.round(performance.now() - modelStart);
            return { response: warm, usage: { tokensIn: result.usage?.prompt_tokens ?? 0,
              tokensOut: result.usage?.completion_tokens ?? 0, costUSD: reportedCostUSD(result.usage) } };
          },
        });
        if (outcome instanceof Response) return outcome;
      } catch { /* The lifecycle recorded pre-dispatch refund or post-dispatch uncertainty. */ }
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

  const providerFailure = async (response: Response): Promise<Response> => {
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
  };

  try {
    let outcome: MeteredProviderResult | Response;
    if (STT_REQUEST_TYPES.has(requestType)) {
      const audioData = new Uint8Array(await req.arrayBuffer());
      if (audioData.byteLength > MAX_STT_AUDIO_BYTES) return jsonResponse({ error: "Audio payload too large" }, 413);
      // Upstream decodes this as PCM WAV. A payload whose header cannot be priced
      // (compressed codec, missing/duplicate chunks, out-of-range format) is
      // refused: billing it at the byte floor under-charged it by 20x or more.
      const parsedDuration = parseWavDurationSeconds(audioData);
      if (parsedDuration === null) return jsonResponse({ error: "Unsupported audio format" }, 400);
      trustedAudioDurationSeconds = Math.max(parsedDuration, wavDurationFloorSeconds(audioData.byteLength));
      if (trustedAudioDurationSeconds > MAX_STT_AUDIO_SECONDS) return jsonResponse({ error: "Audio clip too long" }, 413);
      const duration = trustedAudioDurationSeconds;
      outcome = await metered.execute({ credits: calculateReservationCredits(requestType, requestedModel, duration),
        fixedPrice: true, durationSeconds: Math.max(1, duration), providerFailure,
        generate: async () => {
          const stt = await proxyOpenRouterSTT(audioData, requestedModel, req.headers.get("x-language"));
          if (stt.maskedFailure) {
            recordHealth("error", stt.maskedFailure.code, stt.maskedFailure.model);
            if (stt.maskedFailure.code === "PROVIDER_OUT_OF_CREDIT" || stt.maskedFailure.code === "PROVIDER_AUTH_FAILED") {
              console.error(`PROVIDER INCIDENT ${stt.maskedFailure.code} — ${health.provider} / ${stt.maskedFailure.model} (masked by fallback)`);
            }
          }
          return { response: stt.response, usage: { tokensIn: 0, tokensOut: 0 }, servedModel: stt.servedModel,
            servedCredits: stt.servedModel === requestedModel ? undefined
              : calculateReservationCredits(requestType, stt.servedModel, duration) };
        },
      });
    } else if (requestType === "openrouter_decision") {
      const body = await req.json();
      const problem = validateLiveTurnDecisionPayload(body);
      if (problem) return jsonResponse({ error: problem }, 400);
      // Hold for the dearest model in the chain; a Jev answer resizes it down.
      outcome = await metered.execute({ credits: calculateReservationCredits(requestType, DECISION_PRIMARY_MODEL, null, body), providerFailure,
        generate: async () => {
          if (!openRouterApiKey) return { response: jsonResponse({ error: "OpenRouter not configured" }, 503), usage: { tokensIn: 0, tokensOut: 0 } };
          const decided = await decideWithFallback(body, async (request, deadlineMs) => {
            const upstream = await fetchWithDeadline("https://openrouter.ai/api/alpha/decisions", {
              method: "POST", headers: { "Authorization": `Bearer ${openRouterApiKey}`, "Content-Type": "application/json" },
              body: JSON.stringify(request),
            }, deadlineMs);
            return { ok: upstream.ok, status: upstream.status, text: await upstream.text() };
          });
          mark("jev");
          if (!decided.ok) return { response: new Response(decided.text, {
            status: decided.status, headers: { ...corsHeaders, "Content-Type": "application/json" },
          }), usage: { tokensIn: 0, tokensOut: 0 } };
          return {
            response: jsonResponse(decided.normalized.body, 200),
            usage: { tokensIn: decided.normalized.tokensIn, tokensOut: decided.normalized.tokensOut },
            servedModel: decided.model,
            servedCredits: decided.model === DECISION_PRIMARY_MODEL ? undefined
              : calculateReservationCredits(requestType, decided.model, null, body),
          };
        },
      });
    } else if (VISION_REQUEST_TYPES.has(requestType)) {
      const body = await req.json();
      const vision = validateVisionPayload(body);
      if ("error" in vision) return problemResponse(vision);
      const options = answerOptions(body, 0.2);
      outcome = await metered.execute({ credits: calculateReservationCredits(requestType, requestedModel, null, body), providerFailure,
        screening: { mode: "before", check: () => moderateOpenRouterInput(options)
          .catch(() => jsonResponse({ error: "OpenRouter safety moderation is unavailable" }, 503)) },
        generate: async () => {
          const result = await proxyOpenRouterVision(requestedModel, { ...options,
            inlineData: { mimeType: vision.mimeType, data: body.image_base64 } });
          return { response: result.response, usage: result.tokenCounts, providerAccepted: result.providerAccepted };
        },
      });
    } else if (requestType === "openrouter_generate") {
      const body = await req.json();
      const problem = validateGenerationPayload(body);
      if (problem) return problemResponse(problem);
      const options = answerOptions(body, 0.7);
      outcome = await metered.execute({ credits: calculateReservationCredits(requestType, requestedModel, null, body), providerFailure,
        screening: { mode: "parallelHold", check: () => moderateOpenRouterInput(options)
          .catch(() => jsonResponse({ error: "OpenRouter safety moderation is unavailable" }, 503)) },
        generate: async () => {
          const result = await fetchOpenRouter(requestedModel, options);
          return { response: result.response, usage: result.tokenCounts };
        },
      });
    } else {
      const { body, options, screening } = liveAnswer!;
      let textBuffered = false, screenPassed = false, releaseLogged = false;
      const logFirstRelease = () => {
        if (releaseLogged) return;
        if (!textBuffered || !screenPassed) return;
        releaseLogged = true;
        mark("first_release");
        console.log(`timing ${requestType} ${requestedModel} ${timingMarks.join(",")}`);
      };
      outcome = await metered.execute({ credits: calculateReservationCredits(requestType, requestedModel, null, body),
        estimatedInputTokens: estimatedTextTokens(body), providerFailure,
        screening: { mode: "overlap", check: () => screening },
        generate: async signal => {
          const result = await proxyOpenRouterStream(requestedModel, options, signal, {
            onFirstText: () => mark("first_text"),
            onFirstRelease: () => { textBuffered = true; logFirstRelease(); },
          });
          return { response: result.response, usage: result.tokenCounts };
        },
      });
      mark("upstream");
      screenPassed = !(outcome instanceof Response);
      logFirstRelease();
      if (!(outcome instanceof Response) && outcome.response.ok) outcome.response.headers.set("Server-Timing", timingMarks.join(", "));
    }
    return outcome instanceof Response ? outcome : annotateResponseWithBudget(outcome.response, requestBudget);
  } catch (err) {
    recordHealth(
      "error",
      isOutboundRequestTimeout(err)
        ? "PROVIDER_TIMEOUT"
        : err instanceof Error ? err.name : "PROXY_ERROR",
    );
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
