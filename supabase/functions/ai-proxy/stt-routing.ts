/** When a speech-to-text request names a language, and when it is retried on the other model. */

// This mirrors the languages selectable in both native clients. Omit an absent
// or automatic preference so the provider can auto-detect; never turn an
// arbitrary three-letter value such as `auto` into an invalid two-letter
// provider code.
const STT_LANGUAGE_CODES = new Set([
  "ar", "bn", "da", "de", "en", "es", "fi", "fr", "hi", "it",
  "ja", "ko", "nl", "no", "pl", "pt", "ru", "sv", "tr", "zh",
]);

/**
 * The language to ask the provider for, or `null` to let it detect. An
 * unrecognised or automatic preference is omitted on purpose: on auto-detect the
 * primary model transcribes Spanish and Japanese correctly where Nova-3 returns
 * English nonsense.
 */
export function sttLanguageCode(language: string | null | undefined): string | null {
  const code = language?.trim().toLowerCase();
  return code && STT_LANGUAGE_CODES.has(code) ? code : null;
}

/**
 * Retry once on the other model after a capacity refusal (429 or a server
 * error), never after a 4xx that would only repeat.
 *
 * Only with an explicit language, and that gate is the point rather than a
 * detail: on the same Spanish clip, `language=es` gives the right text and no
 * code gives "Delivery box". Falling back on the auto-detect path would turn a
 * visible 429 into an invisible mistranscription, and the assistant would answer
 * a question nobody asked. A failed final is recoverable; a confident wrong one
 * is not.
 */
export function shouldFallBackToSecondaryModel(
  attempt: { status: number; languageCode: string | null; model: string; fallbackModel: string },
): boolean {
  const capacityRefusal = attempt.status === 429 || attempt.status >= 500;
  return capacityRefusal && attempt.languageCode !== null && attempt.model !== attempt.fallbackModel;
}

/**
 * Whether the fallback's reply should replace the primary's failure. If it did
 * no better, the primary's failure is the more accurate diagnosis.
 */
export function fallbackServedTheRequest(fallbackStatus: number): boolean {
  return fallbackStatus < 400;
}
