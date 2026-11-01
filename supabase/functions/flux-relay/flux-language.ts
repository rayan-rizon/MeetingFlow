// Which engine really carries a lane, given the language the client asked for.
//
// Flux has an English model and a multilingual one that accepts ten languages
// as `language_hint`. Any other code is refused by Deepgram with HTTP 400
// (`INVALID_PARAMETER`), the socket never opens, and the meeting transcribes
// nothing. The Settings picker greys those languages out, but a saved choice
// or an older client can still ask for one, so the relay is the guard.
//
// AssemblyAI has the same shape: its Pro model covers 32 languages and its
// English model one, and its account-wide new-sessions-per-minute limit can
// refuse a lane outright.
//
// Soniox is the fallback: its frames are translated into Flux `TurnInfo`
// frames (soniox.ts), so a client that asked for Flux parses them unchanged,
// and it covers every language in the picker.

import { assemblyAISupportsLanguage } from "./assemblyai.ts";

// Deepgram's documented `flux-general-multi` set (developers.deepgram.com
// /docs/flux/language-prompting, checked 2026-11-01), plus English.
export const FLUX_LANGUAGES = [
  "en", "es", "fr", "de", "hi", "ru", "pt", "ja", "it", "nl",
] as const;

export type Engine = "flux" | "nova3" | "soniox" | "assemblyai" | "assemblyai-english";

export function isAssemblyAI(engine: Engine): engine is "assemblyai" | "assemblyai-english" {
  return engine === "assemblyai" || engine === "assemblyai-english";
}

function baseLanguage(language: string): string {
  return language.trim().toLowerCase().split(/[-_]/)[0];
}

// `auto` sends no hint, which flux-general-multi accepts.
export function fluxSupportsLanguage(language: string): boolean {
  if (language.trim().toLowerCase() === "auto") return true;
  const base = baseLanguage(language);
  return FLUX_LANGUAGES.some((code) => code === base);
}

function supports(engine: Engine, language: string): boolean {
  switch (engine) {
    case "flux":
      return fluxSupportsLanguage(language);
    case "assemblyai":
      return assemblyAISupportsLanguage(language);
    case "assemblyai-english":
      return baseLanguage(language) === "en";
    default:
      return true;
  }
}

export function engineForLanguage(engine: Engine, language: string, assemblyAIAvailable = true): Engine {
  if (isAssemblyAI(engine) && !assemblyAIAvailable) return "soniox";
  return supports(engine, language) ? engine : "soniox";
}
