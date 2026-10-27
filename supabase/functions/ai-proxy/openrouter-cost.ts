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

export interface GenerationUsage {
  costUSD: number;
  tokensIn: number;
  tokensOut: number;
}

const GENERATION_ID = /^gen-[0-9A-Za-z-]{1,124}$/;
// The generation record appears some seconds after the stream ends; a lookup
// that races it gets a 404. Live on 2026-10-27 a cancelled answer was still
// 404 after 5s, so the schedule spans ~30s. Settlement runs in `waitUntil`, so
// nobody waits on it.
const GENERATION_LOOKUP_DELAYS_MS = [1_000, 2_000, 4_000, 8_000, 15_000];

/**
 * What OpenRouter billed for one generation, from `GET /api/v1/generation`.
 * Used when a stream ended before its final usage chunk, so a cancelled answer
 * is charged for what it generated instead of its whole reservation.
 */
export async function lookupGenerationUsage(
  generationId: string,
  apiKey: string,
  fetcher: typeof fetch = fetch,
  delaysMs: readonly number[] = GENERATION_LOOKUP_DELAYS_MS,
): Promise<GenerationUsage | undefined> {
  if (!apiKey || !GENERATION_ID.test(generationId)) return undefined;
  let lastStatus = "none";
  for (const [attempt, delayMs] of delaysMs.entries()) {
    await new Promise((resolve) => setTimeout(resolve, delayMs));
    try {
      const response = await fetcher(
        `https://openrouter.ai/api/v1/generation?id=${encodeURIComponent(generationId)}`,
        { headers: { Authorization: `Bearer ${apiKey}` }, signal: AbortSignal.timeout(4_000) },
      );
      lastStatus = String(response.status);
      if (response.status === 404) continue;
      if (!response.ok) break;
      const data = (await response.json())?.data;
      const cost = data?.total_cost;
      if (typeof cost !== "number" || !Number.isFinite(cost) || cost < 0) {
        lastStatus = "no_cost";
        break;
      }
      console.log(`generation lookup settled on billed cost after attempt ${attempt + 1}`);
      return {
        costUSD: cost,
        tokensIn: Number(data.tokens_prompt) || 0,
        tokensOut: Number(data.tokens_completion) || 0,
      };
    } catch {
      // A timed-out lookup is retried; the caller falls back to an estimate.
      lastStatus = "timeout";
    }
  }
  // No id in the log: this line says only why settlement fell back.
  console.warn(`generation lookup unavailable status=${lastStatus}; settling on estimated tokens`);
  return undefined;
}
