// A provider failure must never reach the client as the provider's own
// response. Forwarding it verbatim made an upstream 429 — the provider
// throttling us — arrive at the app indistinguishable from this function's own
// quota refusal, which is also a 429. The client read only the status and told
// the user "Monthly AI credits exhausted. Upgrade your plan" while their
// credits were barely touched.

import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";

function classifyProviderFailure(status: number, body: string): string {
  const text = body.slice(0, 2_000).toLowerCase();
  const outOfCredit =
    status === 402 ||
    text.includes("insufficient_quota") ||
    text.includes("insufficient credit") ||
    text.includes("insufficient funds") ||
    text.includes("exceeded your current quota") ||
    text.includes("billing_hard_limit") ||
    text.includes("credit balance is too low") ||
    text.includes("add more credits");
  if (outOfCredit) return "PROVIDER_OUT_OF_CREDIT";
  if (status === 401 || status === 403 || text.includes("invalid_api_key")) {
    return "PROVIDER_AUTH_FAILED";
  }
  if (status === 429) return "PROVIDER_RATE_LIMITED";
  if (status >= 500) return "PROVIDER_UNAVAILABLE";
  return `HTTP_${status}`;
}

function providerErrorMessage(code: string): string {
  switch (code) {
    case "PROVIDER_RATE_LIMITED":
      return "The AI provider is busy right now. Trying again shortly usually works.";
    case "PROVIDER_OUT_OF_CREDIT":
    case "PROVIDER_AUTH_FAILED":
      return "AI answers are temporarily unavailable. This is on our side and we have been alerted.";
    case "PROVIDER_UNAVAILABLE":
      return "The AI provider is having trouble. No answer was generated.";
    default:
      return "The AI provider rejected this request. No answer was generated.";
  }
}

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
