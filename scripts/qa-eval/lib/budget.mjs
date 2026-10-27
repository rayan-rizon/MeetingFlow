// Admission is synchronous before dispatch, so concurrent workers share one cap.
// Reserve the entire conservative envelope; failed/unknown calls keep it spent.
export class EvaluationBudget {
  constructor({ maxRequests = 80, maxTokens = 250_000, maxCostUSD = null } = {}) {
    this.limits = { maxRequests, maxTokens, maxCostUSD };
    this.requests = 0; this.reservedTokens = 0; this.reservedCostUSD = 0;
  }

  reserve(request) {
    const options = request.options ?? {};
    const input = Buffer.byteLength(JSON.stringify([request.system, request.user]), "utf8") + 512;
    const output = Math.max(request.policy?.max_output_tokens ?? 512, options.minOutputTokens ?? 0,
      options.body?.max_tokens ?? 0, options.body?.generationConfig?.maxOutputTokens ?? 0);
    const tokens = input + output;
    const rates = request.provider === "mock" ? { prompt: 0, completion: 0 }
      : request.provider === "openrouter" ? options.body?.provider?.max_price ?? { prompt: 0.15, completion: 0.7 } : null;
    const cost = rates ? (input * rates.prompt + output * rates.completion) / 1_000_000 : null;
    const { maxRequests, maxTokens, maxCostUSD } = this.limits;
    if (maxCostUSD !== null && (!rates || !Number.isFinite(cost) || cost < 0)) {
      throw new Error("Currency cap requires a provider with an explicit price ceiling (OpenRouter or mock)");
    }
    if (this.requests + 1 > maxRequests || this.reservedTokens + tokens > maxTokens ||
        (maxCostUSD !== null && this.reservedCostUSD + cost > maxCostUSD)) {
      throw new Error("Evaluation budget exhausted; run is incomplete (raise the explicit caps to finish)");
    }
    this.requests += 1; this.reservedTokens += tokens; this.reservedCostUSD += cost ?? 0;
  }

  snapshot() {
    return { ...this.limits, requests: this.requests, reservedTokens: this.reservedTokens,
      reservedCostUSD: this.reservedCostUSD, policy: "conservative reservations; no automatic retries" };
  }
}
