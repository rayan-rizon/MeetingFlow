// Nova-3's streaming `language` for a meeting language.
//
// `multi` is Nova's code-switching mode and is kept wherever it applies: it
// stops foreign speech in, say, an English meeting being forced through an
// English decoder. But it only covers ten languages. Bangla sent through it
// came back as Spanish and French guesses ("Allô. ¿Marco un tepacho?"), so a
// meeting set to a language outside `multi` is pinned to that language, which
// Nova-3 transcribes on its own.

// Deepgram's documented `multi` set for Nova-3 streaming.
export const NOVA_MULTI_LANGUAGES = [
  "en", "es", "fr", "de", "hi", "ru", "pt", "ja", "it", "nl",
] as const;

// Picker languages outside `multi` that Nova-3 supports monolingually.
export const NOVA_PINNED_LANGUAGES = [
  "zh", "ar", "ko", "tr", "pl", "sv", "da", "no", "fi", "bn",
] as const;

export function novaStreamingLanguage(language: string): string {
  const base = language.trim().toLowerCase().split(/[-_]/)[0];
  return NOVA_PINNED_LANGUAGES.some((code) => code === base) ? base : "multi";
}

// The lease model a Nova-3 lane is billed under. Deepgram prices `multi` at its
// Multilingual rate; a pinned language is billed as monolingual Nova-3.
export function novaLeaseModel(language: string): "nova-3" | "nova-3-multi" {
  return novaStreamingLanguage(language) === "multi" ? "nova-3-multi" : "nova-3";
}
