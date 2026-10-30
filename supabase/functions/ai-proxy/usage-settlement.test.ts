import { strict as assert } from "node:assert";
import { creditsForBilledUSD, creditsForTokens, measuredCredits } from "./credit-pricing.ts";
import { IncompleteStreamError } from "./openrouter-stream.ts";
import { OutboundRequestTimeoutError } from "../_shared/outbound-fetch.ts";
import { type SettlementTerms, settlementFor } from "./usage-settlement.ts";

const model = "openai/gpt-6-luna";
const terms = (overrides: Partial<SettlementTerms> = {}): SettlementTerms => ({
  pricedModel: model,
  fixedPrice: false,
  heldCredits: 50,
  estimatedInputTokens: 200,
  lookupGeneration: () => Promise.resolve(undefined),
  ...overrides,
});
const partial = (generationId?: string, closedByClient = false) =>
  Promise.reject(new IncompleteStreamError(new Error("cut"), generationId, "Partial answer", closedByClient));

Deno.test("a finished call settles on what it used", async () => {
  const counts = { tokensIn: 120, tokensOut: 40, costUSD: 0.0002 };
  assert.deepEqual(await settlementFor(Promise.resolve(counts), terms()), {
    outcome: "settled", credits: measuredCredits(model, counts), tokensIn: 120, tokensOut: 40,
  });
});

Deno.test("a call with no usage figures charges the hold", async () => {
  const settlement = await settlementFor(Promise.resolve({ tokensIn: 0, tokensOut: 0 }), terms());
  assert.equal(settlement.outcome === "settled" && settlement.credits, 50);
});

Deno.test("transcription is charged the hold whatever tokens it reports", async () => {
  const settlement = await settlementFor(Promise.resolve({ tokensIn: 500, tokensOut: 500 }), terms({ fixedPrice: true }));
  assert.equal(settlement.outcome === "settled" && settlement.credits, 50);
});

Deno.test("a cut stream settles on what the provider billed", async () => {
  const settlement = await settlementFor(partial("gen-1", true), terms({
    lookupGeneration: () => Promise.resolve({ tokensIn: 90, tokensOut: 7, costUSD: 0.0001 }),
  }));
  assert.deepEqual(settlement, {
    outcome: "settled", credits: creditsForBilledUSD(model, 0.0001), tokensIn: 90, tokensOut: 7, healthFailure: undefined,
  });
});

Deno.test("a cut stream with no billed figure settles on the tokens that arrived", async () => {
  const settlement = await settlementFor(partial(undefined), terms());
  if (settlement.outcome !== "settled") throw new Error("expected a settlement");
  assert.equal(settlement.tokensIn, 200);
  assert.ok(settlement.tokensOut > 0);
  assert.equal(settlement.credits, Math.min(creditsForTokens(model, 200, settlement.tokensOut), 50));
  assert.equal(settlement.healthFailure, "PROVIDER_STREAM_FAILED");
});

Deno.test("a cut stream never charges above the hold", async () => {
  const settlement = await settlementFor(partial("gen-1"), terms({
    heldCredits: 0.5,
    lookupGeneration: () => Promise.resolve({ tokensIn: 90, tokensOut: 7, costUSD: 1 }),
  }));
  assert.equal(settlement.outcome === "settled" && settlement.credits, 0.5);
});

Deno.test("a client hang-up is not a provider failure", async () => {
  const settlement = await settlementFor(partial(undefined, true), terms());
  assert.equal(settlement.healthFailure, undefined);
});

Deno.test("usage that never arrives is unknown", async () => {
  assert.deepEqual(await settlementFor(Promise.reject(new OutboundRequestTimeoutError(5)), terms()), {
    outcome: "unknown", healthFailure: "PROVIDER_TIMEOUT",
  });
  assert.deepEqual(await settlementFor(Promise.reject(new Error("socket")), terms()), {
    outcome: "unknown", healthFailure: "PROVIDER_STREAM_FAILED",
  });
});
