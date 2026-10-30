import { creditsForBilledUSD, creditsForTokens, measuredCredits } from "./credit-pricing.ts";
import type { GenerationUsage } from "./openrouter-cost.ts";
import { IncompleteStreamError, type TokenCounts } from "./openrouter-stream.ts";
import { estimateTokensForText } from "./token-estimate.ts";
import { isOutboundRequestTimeout } from "../_shared/outbound-fetch.ts";

export interface SettlementTerms {
  /** The model the price is read from. */
  pricedModel: string;
  /** Priced by audio length, not tokens: the hold is the charge. */
  fixedPrice: boolean;
  heldCredits: number;
  /** Input-token estimate, for a stream that ended before its usage chunk. */
  estimatedInputTokens: number;
  lookupGeneration: (generationId: string) => Promise<GenerationUsage | undefined>;
}

export type Settlement =
  | { outcome: "settled"; credits: number; tokensIn: number; tokensOut: number; healthFailure?: string }
  | { outcome: "unknown"; healthFailure: string };

/** What a call that reached the provider should be charged, once its usage is in. */
export async function settlementFor(usage: Promise<TokenCounts>, terms: SettlementTerms): Promise<Settlement> {
  let counts: TokenCounts;
  try {
    counts = await usage;
  } catch (error) {
    if (error instanceof IncompleteStreamError) return settlementForPartialStream(error, terms);
    return {
      outcome: "unknown",
      healthFailure: isOutboundRequestTimeout(error) ? "PROVIDER_TIMEOUT" : "PROVIDER_STREAM_FAILED",
    };
  }
  const measured = !terms.fixedPrice && (counts.tokensIn > 0 || counts.tokensOut > 0 || counts.costUSD !== undefined);
  return {
    outcome: "settled",
    credits: measured ? measuredCredits(terms.pricedModel, counts) : terms.heldCredits,
    tokensIn: counts.tokensIn,
    tokensOut: counts.tokensOut,
  };
}

/**
 * Charging the whole reservation billed a cancelled answer ~7x what it cost (5%
 * of streams, Oct 2026). Settle on what OpenRouter billed for the generation,
 * else on the tokens that had arrived.
 */
async function settlementForPartialStream(error: IncompleteStreamError, terms: SettlementTerms): Promise<Settlement> {
  const billed = error.generationId ? await terms.lookupGeneration(error.generationId) : undefined;
  const tokensIn = billed?.tokensIn || terms.estimatedInputTokens;
  const tokensOut = billed?.tokensOut || estimateTokensForText(error.outputText);
  const credits = billed
    ? creditsForBilledUSD(terms.pricedModel, billed.costUSD)
    : creditsForTokens(terms.pricedModel, tokensIn, tokensOut);
  return {
    outcome: "settled",
    credits: Math.min(credits, terms.heldCredits),
    tokensIn,
    tokensOut,
    healthFailure: error.closedByClient ? undefined : "PROVIDER_STREAM_FAILED",
  };
}
