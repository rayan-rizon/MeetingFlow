import { strict as assert } from "node:assert";
import { fallbackServedTheRequest, shouldFallBackToSecondaryModel, sttLanguageCode } from "./stt-routing.ts";

Deno.test("only a language the clients offer is passed to the provider", () => {
  for (const code of ["en", "bn", "zh", "pt", "no"]) assert.equal(sttLanguageCode(code), code);
  assert.equal(sttLanguageCode("  EN "), "en", "trimmed and lowercased");
  // Automatic detection is the point: never turn "auto" or a stray value into a code.
  for (const other of [null, "", "   ", "auto", "xx", "eng", "en-US"]) assert.equal(sttLanguageCode(other), null, String(other));
});

const primary = "microsoft/mai-transcribe-2";
const secondary = "deepgram/nova-3";
const wanted = (status: number, languageCode: string | null, model = primary) =>
  shouldFallBackToSecondaryModel({ status, languageCode, model, fallbackModel: secondary });

Deno.test("a capacity refusal with an explicit language retries on the other model", () => {
  for (const status of [429, 500, 502, 503, 504]) assert.equal(wanted(status, "es"), true, String(status));
});

Deno.test("a request that would only repeat is never retried", () => {
  for (const status of [200, 400, 401, 402, 403, 404, 413, 422]) assert.equal(wanted(status, "es"), false, String(status));
});

/** Without a language the fallback model mistranscribes: a visible 429 beats an invisible wrong answer. */
Deno.test("without an explicit language there is no fallback", () => {
  assert.equal(wanted(429, null), false);
  assert.equal(wanted(503, null), false);
});

Deno.test("the fallback model is not retried on itself", () => {
  assert.equal(wanted(429, "es", secondary), false);
});

Deno.test("the fallback is used only when it did better", () => {
  for (const status of [200, 201, 399]) assert.equal(fallbackServedTheRequest(status), true, String(status));
  for (const status of [400, 429, 500, 503]) assert.equal(fallbackServedTheRequest(status), false, String(status));
});
