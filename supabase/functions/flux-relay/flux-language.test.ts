import { assertEquals } from "jsr:@std/assert";
import { engineForLanguage, FLUX_LANGUAGES, fluxSupportsLanguage } from "./flux-language.ts";

Deno.test("Flux keeps every language Deepgram documents for flux-general-multi", () => {
  for (const code of FLUX_LANGUAGES) assertEquals(engineForLanguage("flux", code), "flux");
  assertEquals(engineForLanguage("flux", "pt-BR"), "flux");
  assertEquals(engineForLanguage("flux", "en-GB"), "flux");
  assertEquals(engineForLanguage("flux", "auto"), "flux");
});

Deno.test("a Flux lane asked for a language Deepgram refuses moves to Soniox", () => {
  for (const code of ["bn", "zh", "ar", "ko", "tr", "pl", "sv", "da", "no", "fi"]) {
    assertEquals(fluxSupportsLanguage(code), false);
    assertEquals(engineForLanguage("flux", code), "soniox");
  }
});

Deno.test("Nova-3 and Soniox lanes are never rerouted", () => {
  assertEquals(engineForLanguage("nova3", "bn"), "nova3");
  assertEquals(engineForLanguage("soniox", "bn"), "soniox");
});

Deno.test("AssemblyAI lanes move to Soniox for unsupported languages or when the provider is limited", () => {
  assertEquals(engineForLanguage("assemblyai", "hi"), "assemblyai");
  assertEquals(engineForLanguage("assemblyai", "bn"), "soniox");
  assertEquals(engineForLanguage("assemblyai", "pl"), "soniox");
  assertEquals(engineForLanguage("assemblyai-english", "en-GB"), "assemblyai-english");
  assertEquals(engineForLanguage("assemblyai-english", "es"), "soniox");
  assertEquals(engineForLanguage("assemblyai", "en", false), "soniox");
  assertEquals(engineForLanguage("assemblyai-english", "en", false), "soniox");
});
