/**
 * The answer models this proxy serves, what each may cost, who may use it, and
 * how requests from older app builds are routed onto them.
 *
 * Every Gemini model was removed on 2026-09-24 after the qa-eval comparison
 * (GPT-6 Luna 168/168, DeepSeek V4 Flash 153/168). Installed apps from before
 * that release still send `gemini_*` / `openai_vision` request types with
 * Gemini or GPT-5.6 model ids. Refusing them would break every user who has not
 * updated, so they are served by the primary model on the equivalent OpenRouter
 * route, and the reply keeps the Gemini-shaped JSON/SSE contract those clients
 * parse (the OpenRouter adapters already emit it).
 *
 * Users pick their answer model in Settings (2026-10-27). Each entry below is
 * the whole server-side contract for one model; nothing else in the proxy names
 * a model.
 */

export const PRIMARY_ANSWER_MODEL = "openai/gpt-6-luna";
/** Automatic fallback only — a different upstream provider. */
export const FALLBACK_ANSWER_MODEL = "deepseek/deepseek-v4-flash-0731";
/** Claude Sonnet: for hard coding and reasoning questions, Premium plan only. */
export const PREMIUM_ANSWER_MODEL = "anthropic/claude-sonnet-5.5";

/**
 * Plans that may use premium models. `premium` is the plan with the Sonnet model.
 * Credits are charged on the provider's billed cost for every model, so a
 * premium answer costs proportionally more credits rather than a flat markup.
 */
export const PREMIUM_PLAN_IDS: ReadonlySet<string> = new Set(["premium"]);

/**
 * Plans limited to a short list of answer models. Free gets GPT-6 Luna plus
 * the automatic fallback (the app retries on it, so it must be served even
 * though the picker never shows it). Every other plan may name any
 * non-premium model. `billing_catalogue.json` must list the same models for
 * these plans; a test fails when they drift.
 */
export const PLAN_ANSWER_MODELS: Readonly<Record<string, ReadonlySet<string>>> = {
  free: new Set([PRIMARY_ANSWER_MODEL, FALLBACK_ANSWER_MODEL]),
};

/** USD per 1M tokens. */
export interface TokenPrice {
  prompt: number;
  completion: number;
}

export interface AnswerModelSpec {
  /**
   * Sent as `provider.max_price` and used as the reservation rate, so routing
   * can never land on an endpoint dearer than the hold. Settlement uses the
   * billed `usage.cost` (see openrouter-cost.ts).
   */
  maxPrice: TokenPrice;
  /**
   * Pinned provider order. Set where the prompt cache lives per provider:
   * latency sorting would hop providers and pay full price for every turn.
   * Without it the request is latency-sorted under the price ceiling.
   */
  providerOrder?: readonly string[];
  /** Anthropic models only cache prompt prefixes marked with `cache_control`. */
  explicitPromptCache?: boolean;
  /**
   * For models whose endpoints refuse `reasoning: { enabled: false }` (HTTP
   * 400 "Reasoning is mandatory"): the lowest effort they accept. Reasoning is
   * still excluded from the reply.
   */
  reasoningEffort?: "low";
  /**
   * Output-token floor: for models that may reason before answering, so hidden
   * reasoning cannot spend a short reply's whole budget (a micro reply is 48
   * tokens), and for models that overrun short budgets mid-sentence. The
   * prompt still sets the visible length; billing settles on what was
   * generated.
   */
  minOutputTokens?: number;
  /** May read screenshots. Vision for any other model runs on `VISION_MODEL`. */
  vision: boolean;
  /** Only `PREMIUM_PLAN_IDS` may use it; others are served the primary model. */
  premium: boolean;
}

/** The ceiling every cheap model shares: $0.15 in / $0.70 out per 1M. */
const FAST_TIER_MAX_PRICE: TokenPrice = { prompt: 0.15, completion: 0.70 };

/**
 * List prices on OpenRouter, 2026-10-27 (USD per 1M in / out):
 * GPT-6 Luna 0.10/0.50, Claude Haiku 5.5 0.10/0.50 (0.11/0.55 regional),
 * DeepSeek V4.1 Flash ~0.09–0.30 / 0.18–1.20 across ~40 endpoints,
 * GLM 5.3 Flash ~0.04–0.15 / 0.08–0.50, Claude Sonnet 5.5 2.00/10.00
 * (2.20/11.00 regional).
 */
export const ANSWER_MODEL_SPECS: Readonly<Record<string, AnswerModelSpec>> = {
  [PRIMARY_ANSWER_MODEL]: {
    maxPrice: FAST_TIER_MAX_PRICE,
    // Measured 2026-09-24: latency sorting flipped OpenAI/Azure and lost the
    // cache, turning ~$0.0001 cached turns into ~$0.00047 uncached ones.
    providerOrder: ["openai", "azure"],
    vision: true,
    premium: false,
  },
  [FALLBACK_ANSWER_MODEL]: {
    maxPrice: FAST_TIER_MAX_PRICE,
    vision: false,
    premium: false,
  },
  "anthropic/claude-haiku-5.5": {
    maxPrice: FAST_TIER_MAX_PRICE,
    providerOrder: ["anthropic", "amazon-bedrock", "google-vertex"],
    explicitPromptCache: true,
    // qa-eval 2026-10-27: Haiku runs a sentence past the micro/short budgets
    // (48/96 tokens) and was cut mid-word in 7 of 62 answers. The headroom
    // lets it finish the sentence; the prompt still sets the length.
    minOutputTokens: 256,
    vision: true,
    premium: false,
  },
  "deepseek/deepseek-v4.1-flash": {
    maxPrice: FAST_TIER_MAX_PRICE,
    vision: false,
    premium: false,
  },
  "z-ai/glm-5.3-flash": {
    maxPrice: FAST_TIER_MAX_PRICE,
    // Probed 2026-10-27: reasoning cannot be disabled; `low` spent ~10 hidden
    // tokens, `minimal` and the default spent 170–290.
    reasoningEffort: "low",
    minOutputTokens: 1024,
    vision: false,
    premium: false,
  },
  [PREMIUM_ANSWER_MODEL]: {
    maxPrice: { prompt: 2.20, completion: 11.00 },
    providerOrder: ["anthropic", "amazon-bedrock", "google-vertex"],
    explicitPromptCache: true,
    // Probed 2026-10-27: reasoning cannot be disabled; at `low` it answered a
    // short question with no hidden reasoning in 1.5 s, and reasons adaptively
    // on hard ones.
    reasoningEffort: "low",
    minOutputTokens: 1024,
    vision: true,
    premium: true,
  },
};

/**
 * Models a request may name for answers. Decided here rather than by
 * `subscription_plans.allowed_models` so the proxy and the plan migration can
 * deploy in either order without refusing anyone; the migration keeps the
 * table in step for the apps' model pickers.
 */
export const ANSWER_MODELS: ReadonlySet<string> = new Set(Object.keys(ANSWER_MODEL_SPECS));

/**
 * Screen vision for every model but Sonnet. Measured 2026-10-29 transcribing a
 * full-screen 16-inch MacBook editor at 10pt (2048px): Claude Haiku 5.5 got
 * 53/54 lines exact with 1 character wrong; GPT-6 Luna 47/54 with 11, and at
 * 1280px Luna invented code. Same list price, ~7% more image tokens.
 */
export const VISION_MODEL = "anthropic/claude-haiku-5.5";

export function answerModelSpec(model: string): AnswerModelSpec | undefined {
  return ANSWER_MODEL_SPECS[model];
}

/** The `reasoning` request field for `model`: off where allowed, else lowest effort. */
export function reasoningParameter(model: string): Record<string, unknown> {
  const effort = answerModelSpec(model)?.reasoningEffort;
  return effort ? { effort, exclude: true } : { enabled: false, exclude: true };
}

/** `max_tokens` for `model`: the requested budget, raised to the model's floor. */
export function outputTokenLimit(model: string, requested: number): number {
  return Math.max(requested, answerModelSpec(model)?.minOutputTokens ?? 0);
}

/**
 * The model a plan is actually served. A model the plan does not include (a
 * premium model after a downgrade, a stale picker, a Free account naming a
 * model beyond its list) is answered by the primary model (vision:
 * `VISION_MODEL`) and charged at its price, rather than refused: a refusal
 * would cost the user the answer, and the 4xx would not trigger a fallback.
 * Models that are not answer models (decisions, embeddings, speech) pass
 * through untouched.
 */
export function modelForPlan(model: string, planId: string, standIn: string = PRIMARY_ANSWER_MODEL): string {
  const spec = answerModelSpec(model);
  if (!spec) return model;
  if (spec.premium && !PREMIUM_PLAN_IDS.has(planId)) return standIn;
  const allowed = PLAN_ANSWER_MODELS[planId];
  return allowed && !allowed.has(model) && model !== standIn ? standIn : model;
}

const LEGACY_ROUTES: Record<string, string> = {
  gemini_generate: "openrouter_generate",
  gemini_stream: "openrouter_stream",
  gemini_vision: "openrouter_vision",
  openai_vision: "openrouter_vision",
};

export interface AnswerRoute {
  requestType: string;
  model: string;
  /** True when an older client's request was re-routed. */
  legacy: boolean;
}

/**
 * Map a request onto a served route. Request types outside the answer family
 * (STT, decisions) pass through untouched. An answer request naming a model
 * this proxy does not serve is answered by the primary model; vision runs on
 * the named premium model, otherwise on `VISION_MODEL`.
 */
export function resolveAnswerRoute(requestType: string, model: string): AnswerRoute {
  const mappedType = LEGACY_ROUTES[requestType];
  const type = mappedType ?? requestType;
  const isAnswer = type === "openrouter_generate" || type === "openrouter_stream";
  if (type === "openrouter_vision") {
    // Only Sonnet out-reads Haiku; every other pick (and every older client,
    // which names GPT-6 Luna) reads screens on `VISION_MODEL`.
    const servedModel = answerModelSpec(model)?.premium ? model : VISION_MODEL;
    return { requestType: type, model: servedModel, legacy: mappedType !== undefined || model !== servedModel };
  }
  if (!isAnswer) return { requestType: type, model, legacy: false };
  const servedModel = ANSWER_MODELS.has(model) ? model : PRIMARY_ANSWER_MODEL;
  return {
    requestType: type,
    model: servedModel,
    legacy: mappedType !== undefined || servedModel !== model,
  };
}
