/**
 * What an OpenRouter answer really costs, and the ceiling it may cost.
 *
 * `provider.sort: "latency"` sends each request to whichever endpoint is fastest
 * right now, and DeepSeek V4 Flash 0731 is listed by ~30 endpoints whose prices
 * span roughly $0.04–$0.44 per million input tokens and $0.16–$1.32 output. A
 * single table price therefore cannot be the settlement price: measured on
 * 2026-09-24 the table under-charged the typical endpoint (Wafer) by the whole
 * 20% buffer and Cohere by 1.68x, and the dearest endpoints would be ~5x.
 *
 * Two controls close that gap:
 *   1. `OPENROUTER_MAX_PRICE` is sent as `provider.max_price`, so routing may
 *      never land on an endpoint dearer than the reservation assumes.
 *   2. Settlement uses the USD OpenRouter reports in `usage.cost` when present,
 *      falling back to the table only when it is missing.
 */

/** USD per 1M tokens. Hard filter in OpenRouter routing; also the reservation rate. */
export const OPENROUTER_MAX_PRICE = { prompt: 0.15, completion: 0.70 } as const;

/** `usage.cost` from an OpenRouter response or final stream chunk, if it is usable. */
export function reportedCostUSD(usage: unknown): number | undefined {
  if (!usage || typeof usage !== "object") return undefined;
  const cost = (usage as Record<string, unknown>).cost;
  return typeof cost === "number" && Number.isFinite(cost) && cost >= 0 ? cost : undefined;
}
