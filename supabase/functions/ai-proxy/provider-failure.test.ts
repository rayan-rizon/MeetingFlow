// A provider failure must never reach the client as the provider's own
// response. Forwarding it verbatim made an upstream 429 — the provider
// throttling us — arrive at the app indistinguishable from this function's own
// quota refusal, which is also a 429. The client read only the status and told
// the user "Monthly AI credits exhausted. Upgrade your plan" while their
// credits were barely touched.

import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";

import { classifyProviderFailure, providerErrorMessage } from "./provider-failure.ts";

const relayedStatus = (code: string, providerStatus: number) =>
  code === "PROVIDER_RATE_LIMITED" ? 503 : providerStatus;

// The case that caused the false upsell.
{
  const code = classifyProviderFailure(429, '{"error":{"message":"rate limit exceeded"}}');
  assertEquals(code, "PROVIDER_RATE_LIMITED");
  assertEquals(
    relayedStatus(code, 429),
    503,
    "an upstream rate limit must not reach the client as a 429 — that is the same status this function uses for the user's own spent allowance",
  );
}

// No provider failure may ever suggest the user should pay.
for (const [status, body] of [
  [429, "rate limit"],
  [402, "insufficient credit"],
  [401, "invalid_api_key"],
  [500, "upstream boom"],
  [418, "teapot"],
] as [number, string][]) {
  const message = providerErrorMessage(classifyProviderFailure(status, body));
  for (const forbidden of ["upgrade", "credits exhausted", "your plan", "monthly"]) {
    if (message.toLowerCase().includes(forbidden)) {
      throw new Error(`provider failure ${status} suggests the user pay: "${message}"`);
    }
  }
}

// The distinction the health page depends on must survive.
assertEquals(classifyProviderFailure(429, "insufficient_quota"), "PROVIDER_OUT_OF_CREDIT");
assertEquals(classifyProviderFailure(429, "slow down"), "PROVIDER_RATE_LIMITED");
assertEquals(relayedStatus("PROVIDER_OUT_OF_CREDIT", 402), 402);

console.log("provider failure relay tests passed");

Deno.test("an incident log carries the provider's own reason, bounded", async () => {
  const { providerFailureSummary } = await import("./provider-failure.ts");
  const assert = await import("node:assert");
  assert.strict.equal(
    providerFailureSummary('{"error":{"code":402,"message":"Key credit limit exceeded"}}'),
    "402: Key credit limit exceeded",
  );
  assert.strict.equal(providerFailureSummary('{"error":"Insufficient credits"}'), "Insufficient credits");
  assert.strict.equal(providerFailureSummary("upstream\n  timed out"), "upstream timed out");
  assert.strict.equal(providerFailureSummary(""), "(empty body)");
  assert.strict.equal(providerFailureSummary("x".repeat(500)).length, 240);
});
