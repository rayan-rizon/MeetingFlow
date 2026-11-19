// Credit pricing for every metered AI request: what to reserve before the
// provider call, and what to settle after it. One credit is $0.001 of
// buffered provider cost; every rate lives here.
//
// The streaming relay's per-minute lane rates are priced in SQL
// (`start_deepgram_stream_usage_lease`), not here.

import { ANSWER_MODEL_SPECS, outputTokenLimit } from "./answer-models.ts";
import { EMBEDDING_MODEL, EMBEDDING_PRICE_PER_MILLION } from "./embeddings.ts";
import { estimateImageTokens } from "./image-tokens.ts";
import { estimateTokensForText } from "./token-estimate.ts";

export const STT_REQUEST_TYPES = new Set(["openrouter_stt"]);
export const VISION_REQUEST_TYPES = new Set(["openrouter_vision"]);
/** The most output tokens any request may ask the provider for. */
export const MAX_OUTPUT_TOKENS = 2_048;

/** Usage measured after a call. */
export interface PricedUsage {
  tokensIn: number;
  tokensOut: number;
  /** USD the provider billed, when it reports one (OpenRouter `usage.cost`). */
  costUSD?: number;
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
  "baseten/mammoth-1":      { input: 0.10, output: 0, fee: OPENROUTER_FEE_FACTOR },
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
export function measuredCredits(model: string, counts: PricedUsage): number {
  if (typeof counts.costUSD === "number" && counts.costUSD > 0) {
    return creditsForBilledUSD(model, counts.costUSD);
  }
  return creditsForTokens(model, counts.tokensIn, counts.tokensOut);
}

export function creditsForBilledUSD(model: string, costUSD: number): number {
  const fee = tokenPricesPerMillion(model).fee;
  return roundCreditsUp((costUSD * fee * COST_BUFFER) / USD_PER_CREDIT);
}

export function creditsForTokens(model: string, tokensIn: number, tokensOut: number): number {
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
export function estimatedTextTokens(body: any): number {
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
export function resolveMaxOutputTokens(body: any): number {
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
export const OPENROUTER_STT_FALLBACK_MODEL = "deepgram/nova-3";

function openRouterSTTRatePerMinute(model: string): number {
  return OPENROUTER_STT_USD_PER_MINUTE[model] ?? OPENROUTER_STT_USD_PER_MINUTE[OPENROUTER_STT_FALLBACK_MODEL];
}

export function calculateReservationCredits(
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
    const text = [body?.text, body?.user_name, body?.last_answered, body?.supporting_context, ...turns.map((turn: any) => turn?.text)]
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
