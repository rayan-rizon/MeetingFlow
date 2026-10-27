import { strict as assert } from "node:assert";
import { estimateTokensForText } from "./token-estimate.ts";
import { classifyProviderFailure } from "./provider-failure.ts";

// Keep the original branch-based classifier as a reference for boundary parity.
function originalDense(code: number): boolean {
  if (code >= 0x20000) return true;
  const block = code >> 8;
  if (block === 0x05) return code >= 0x0590;
  if (block === 0x10) return code <= 0x109f || code >= 0x10a0;
  if (block === 0xd7) return code <= 0xd7af;
  return DENSE_BLOCKS.has(block);
}
const DENSE_BLOCKS = new Set([
  0x06, 0x07, 0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f, 0x11, 0x1e, 0x1f,
  ...Array.from({length: 0x9f - 0x30 + 1}, (_, i) => i + 0x30),
  ...Array.from({length: 0xd6 - 0xac + 1}, (_, i) => i + 0xac), 0xf9, 0xfa,
]);

function originalEstimate(text: string): number {
  if (!text.length) return 0;
  const stride = Math.max(1, Math.floor(text.length / 2000));
  let count = 0, dense = 0;
  for (let i = 0; i < text.length; i += stride) {
    count++;
    if (originalDense(text.codePointAt(i) ?? 0)) dense++;
  }
  const ratio = count ? dense / count : 0;
  return Math.ceil(text.length / (4 * (1 - ratio) + 1.6 * ratio));
}

Deno.test("token reservations preserve every Unicode boundary and surrogate behavior", () => {
  const edges = [0x0590, 0x08ff, 0x0900, 0x0dff, 0x0e00, 0x0fff, 0x1000, 0x109f,
    0x10a0, 0x11ff, 0x1e00, 0x1fff, 0x3000, 0x9fff, 0xac00, 0xd7af, 0xf900, 0xfaff, 0x20000];
  for (const edge of edges) for (const offset of [-1, 0, 1]) {
    const text = String.fromCodePoint(edge + offset).repeat(37);
    assert.equal(estimateTokensForText(text), originalEstimate(text));
  }
});

Deno.test("token reservations preserve empty, mixed, multilingual and sampled long prompts", () => {
  for (const text of ["", " ", "English", "বাংলা লেখা", "日本語", "العربية", "hello বাংলা 世界 😀", "\ud800", "\udfff"]) {
    for (const length of [1, 3999, 4000, 4001, 120000]) {
      const expanded = text.repeat(Math.ceil(length / Math.max(1, text.length))).slice(0, length);
      assert.equal(estimateTokensForText(expanded), originalEstimate(expanded));
    }
  }
});

Deno.test("provider classification preserves precedence, case and bounded inspection", () => {
  for (const marker of ["insufficient_quota", "insufficient credit", "insufficient funds", "exceeded your current quota", "billing_hard_limit", "credit balance is too low", "add more credits"]) {
    assert.equal(classifyProviderFailure(401, marker.toUpperCase()), "PROVIDER_OUT_OF_CREDIT");
  }
  assert.equal(classifyProviderFailure(402, ""), "PROVIDER_OUT_OF_CREDIT");
  assert.equal(classifyProviderFailure(429, "invalid_api_key"), "PROVIDER_AUTH_FAILED");
  assert.equal(classifyProviderFailure(429, "x".repeat(2000) + "insufficient_quota"), "PROVIDER_RATE_LIMITED");
  assert.equal(classifyProviderFailure(418, ""), "HTTP_418");
});
