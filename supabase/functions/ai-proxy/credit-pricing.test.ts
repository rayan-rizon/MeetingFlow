import { assert, assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { PRIMARY_ANSWER_MODEL, VISION_MODEL } from "./answer-models.ts";
import {
  calculateReservationCredits,
  creditsForBilledUSD,
  creditsForTokens,
  MAX_OUTPUT_TOKENS,
  measuredCredits,
  resolveMaxOutputTokens,
} from "./credit-pricing.ts";

// Expected values are worked from the published formula:
// credits = ceil(max(0.1, usd × fee × 1.20 / 0.001) × 100) / 100, fee 1.055.

Deno.test("batch STT is priced per audio minute with a one-second floor", () => {
  // MAI-Transcribe 2 is $0.10 per audio HOUR: 30s = 0.5 min.
  assertEquals(calculateReservationCredits("openrouter_stt", "microsoft/mai-transcribe-2", 30), 1.06);
  // An unknown STT model falls back to the Nova-3 rate, $0.0043 per minute.
  assertEquals(calculateReservationCredits("openrouter_stt", "nobody/stt", 60), 5.45);
});

Deno.test("an unpriced model is charged the ceiling rate, never a cheap one", () => {
  // (1000 × 1.25 + 1000 × 10) / 1M = $0.01125.
  assertEquals(creditsForTokens("nobody/new-model", 1000, 1000), 14.25);
});

Deno.test("model ids are matched trimmed and lowercased", () => {
  assertEquals(
    creditsForTokens(` ${PRIMARY_ANSWER_MODEL.toUpperCase()} `, 4000, 500),
    creditsForTokens(PRIMARY_ANSWER_MODEL, 4000, 500),
  );
});

Deno.test("every charge is at least a tenth of a credit", () => {
  assertEquals(creditsForTokens(PRIMARY_ANSWER_MODEL, 0, 0), 0.1);
  assertEquals(calculateReservationCredits("openrouter_decision", "typesafe/jev-1.14", null, { text: "" }), 0.1);
});

Deno.test("a decision's reservation counts the long supporting context it sends", () => {
  const without = calculateReservationCredits("openrouter_decision", "baseten/mammoth-1", null, { text: "ok" });
  const withContext = calculateReservationCredits("openrouter_decision", "baseten/mammoth-1", null, { text: "ok", supporting_context: "x".repeat(6000) });
  assert(withContext > without, `${withContext} should exceed ${without}`);
});

Deno.test("settlement prefers the provider's billed cost", () => {
  assertEquals(creditsForBilledUSD(PRIMARY_ANSWER_MODEL, 0.002), 2.54);
  assertEquals(measuredCredits(PRIMARY_ANSWER_MODEL, { tokensIn: 999_999, tokensOut: 999_999, costUSD: 0.002 }), 2.54);
  assertEquals(
    measuredCredits(PRIMARY_ANSWER_MODEL, { tokensIn: 1200, tokensOut: 300 }),
    creditsForTokens(PRIMARY_ANSWER_MODEL, 1200, 300),
  );
});

Deno.test("a vision hold is never under five credits", () => {
  assert(calculateReservationCredits("openrouter_vision", VISION_MODEL, null, { prompt: "What is this?" }) >= 5);
});

Deno.test("the output ceiling is shared by the reservation and the provider call", () => {
  assertEquals(resolveMaxOutputTokens({ maxOutputTokens: 99_999 }), MAX_OUTPUT_TOKENS);
  assertEquals(resolveMaxOutputTokens({ max_output_tokens: 300 }), 300);
  assertEquals(resolveMaxOutputTokens({ maxOutputTokens: 1.5 }), 1024);
  assertEquals(resolveMaxOutputTokens(null), 1024);
});

Deno.test("a longer answer budget reserves more", () => {
  const short = calculateReservationCredits("openrouter_generate", PRIMARY_ANSWER_MODEL, null, { prompt: "Hi", maxOutputTokens: 200 });
  const long = calculateReservationCredits("openrouter_generate", PRIMARY_ANSWER_MODEL, null, { prompt: "Hi", maxOutputTokens: 2000 });
  assert(long > short);
});
