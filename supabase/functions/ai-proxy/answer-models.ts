/**
 * The answer models this proxy serves, and how requests from older app builds
 * are routed onto them.
 *
 * Every Gemini model was removed on 2026-09-24 after the qa-eval comparison
 * (GPT-6 Luna 168/168, DeepSeek V4 Flash 153/168). Installed apps from before
 * that release still send `gemini_*` / `openai_vision` request types with
 * Gemini or GPT-5.6 model ids. Refusing them would break every user who has not
 * updated, so they are served by the primary model on the equivalent OpenRouter
 * route, and the reply keeps the Gemini-shaped JSON/SSE contract those clients
 * parse (the OpenRouter adapters already emit it).
 */

export const PRIMARY_ANSWER_MODEL = "openai/gpt-6-luna";
/** Automatic fallback only — a different upstream provider. */
export const FALLBACK_ANSWER_MODEL = "deepseek/deepseek-v4-flash-0731";

/**
 * Models any plan may use for answers and vision. Decided here rather than by
 * `subscription_plans.allowed_models` so the proxy and the plan migration can
 * deploy in either order without refusing anyone; the migration keeps the
 * table in step for the admin UI.
 */
export const ANSWER_MODELS: ReadonlySet<string> = new Set([
  PRIMARY_ANSWER_MODEL,
  FALLBACK_ANSWER_MODEL,
]);

/** Only the primary reads images; DeepSeek V4 Flash is text-only. */
export const VISION_MODEL = PRIMARY_ANSWER_MODEL;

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
 * this proxy no longer serves is answered by the primary model; vision always
 * runs on `VISION_MODEL`.
 */
export function resolveAnswerRoute(requestType: string, model: string): AnswerRoute {
  const mappedType = LEGACY_ROUTES[requestType];
  const type = mappedType ?? requestType;
  const isAnswer = type === "openrouter_generate" || type === "openrouter_stream";
  if (type === "openrouter_vision") {
    return { requestType: type, model: VISION_MODEL, legacy: mappedType !== undefined || model !== VISION_MODEL };
  }
  if (!isAnswer) return { requestType: type, model, legacy: false };
  const servedModel = ANSWER_MODELS.has(model) ? model : PRIMARY_ANSWER_MODEL;
  return {
    requestType: type,
    model: servedModel,
    legacy: mappedType !== undefined || servedModel !== model,
  };
}
