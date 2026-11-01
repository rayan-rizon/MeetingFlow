import { reportedCostUSD } from "./openrouter-cost.ts";
import { isOutboundRequestTimeout } from "../_shared/outbound-fetch.ts";

// Reference-document embeddings (`openrouter_embed`).
//
// Model chosen 2026-10-29 on 48 multilingual meeting questions
// (scripts/retrieval-eval): voyage-4-lite put the answering passage in the
// top 3 for 48/48 (BM25: 19/48), p50 ~750 ms from this region, $0.02/M.
//
// Two shapes with different costs:
// - `document`: indexing a reference document, a few batches per upload.
//   Metered like any request: credit hold, then settled on OpenRouter's
//   billed `usage.cost`.
// - `query`: one short question per live answer. Its real cost is ~0.0004
//   credit, far below the 0.1-credit settlement floor, and it runs on the
//   live path beside the Jev decision. It touches no database (the gateway
//   already verified the JWT); an in-memory limit caps abuse per isolate.

export const EMBEDDING_MODEL = "voyageai/voyage-4-lite";
/** List price, USD per 1M input tokens (OpenRouter, 2026-10-29). */
export const EMBEDDING_PRICE_PER_MILLION = 0.02;

export const MAX_QUERY_CHARS = 1_000;
export const MAX_DOCUMENT_INPUTS = 32;
export const MAX_DOCUMENT_INPUT_CHARS = 2_000;
export const MAX_DOCUMENT_BATCH_CHARS = 48_000;

export type EmbeddingInputType = "query" | "document";

export interface EmbeddingRequest {
  inputType: EmbeddingInputType;
  inputs: string[];
}

export function validateEmbeddingPayload(body: unknown): EmbeddingRequest | string {
  const value = body as { input_type?: unknown; inputs?: unknown } | null;
  const inputType = value?.input_type;
  if (inputType !== "query" && inputType !== "document") return "input_type must be query or document";
  const inputs = nonBlankStrings(value?.inputs);
  if (!inputs) return "inputs must be non-empty strings";
  const problem = inputType === "query" ? queryProblem(inputs) : documentProblem(inputs);
  return problem ?? { inputType, inputs };
}

function nonBlankStrings(value: unknown): string[] | null {
  if (!Array.isArray(value) || value.length === 0) return null;
  return value.every((i) => typeof i === "string" && i.trim().length > 0) ? value : null;
}

function queryProblem(inputs: string[]): string | null {
  if (inputs.length !== 1) return "a query embeds one input";
  return inputs[0].length > MAX_QUERY_CHARS ? "query too long" : null;
}

function documentProblem(inputs: string[]): string | null {
  if (inputs.length > MAX_DOCUMENT_INPUTS) return "too many inputs";
  if (inputs.some((i) => i.length > MAX_DOCUMENT_INPUT_CHARS)) return "input too long";
  const totalChars = inputs.reduce((sum, i) => sum + i.length, 0);
  return totalChars > MAX_DOCUMENT_BATCH_CHARS ? "batch too large" : null;
}

export function buildEmbeddingRequest(request: EmbeddingRequest): Record<string, unknown> {
  return {
    model: EMBEDDING_MODEL,
    input: request.inputs,
    input_type: request.inputType,
    // Base64 keeps a 32-input batch a few hundred KB of opaque strings instead
    // of tens of thousands of JSON numbers: parsing those exceeded the edge
    // CPU limit in testing.
    encoding_format: "base64",
  };
}

/**
 * Each vector as base64 float32 little-endian, in input order. Providers that
 * ignore `encoding_format` return number arrays; those are packed here.
 */
export function vectorsAsBase64(data: unknown, expected: number): string[] | null {
  if (!Array.isArray(data) || data.length !== expected) return null;
  const ordered = [...data].sort((a, b) => (a?.index ?? 0) - (b?.index ?? 0));
  const out: string[] = [];
  for (const item of ordered) {
    const vector = vectorAsBase64(item?.embedding);
    if (vector === null) return null;
    out.push(vector);
  }
  return out;
}

/** One vector as base64, or `null` when it is empty or not made of numbers. */
function vectorAsBase64(embedding: unknown): string | null {
  if (typeof embedding === "string") return embedding.length > 0 ? embedding : null;
  if (!Array.isArray(embedding) || embedding.length === 0) return null;
  return embedding.every((x) => typeof x === "number") ? float32Base64(embedding) : null;
}

function float32Base64(numbers: number[]): string {
  const bytes = new Uint8Array(new Float32Array(numbers).buffer);
  let binary = "";
  for (let i = 0; i < bytes.length; i += 0x8000) binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(binary);
}

/** Sliding one-minute window per user, local to this isolate. */
export class QueryRateLimit {
  private readonly hits = new Map<string, number[]>();
  constructor(private readonly perMinute = 40, private readonly now: () => number = Date.now) {}

  allow(userId: string): boolean {
    const now = this.now();
    const recent = this.recentHits(userId, now);
    const allowed = recent.length < this.perMinute;
    if (allowed) recent.push(now);
    this.hits.set(userId, recent);
    if (allowed) this.forgetIdleUsers(now);
    return allowed;
  }

  private recentHits(userId: string, now: number): number[] {
    return (this.hits.get(userId) ?? []).filter((t) => now - t < 60_000);
  }

  /** Keeps the map from growing without bound: users with no hit in the last minute are dropped. */
  private forgetIdleUsers(now: number): void {
    if (this.hits.size <= 5_000) return;
    for (const [key, times] of this.hits) {
      if (times.every((t) => now - t >= 60_000)) this.hits.delete(key);
    }
  }
}

export type EmbeddingResult =
  | { ok: true; vectors: string[]; tokens: number; costUSD?: number }
  | { ok: false; status: number; error: string };

const EMBEDDING_PROVIDER_FAILED = "Embedding provider failed";

/**
 * What the provider's reply amounts to: the vectors with the tokens and billed
 * cost, or a failure. A refusal keeps the provider's status; a reply that
 * carries no usable vectors is a bad gateway.
 */
export function embeddingOutcome(
  upstream: { ok: boolean; status: number },
  body: any,
  inputCount: number,
): EmbeddingResult {
  const vectors = upstream.ok ? vectorsAsBase64(body?.data, inputCount) : null;
  if (!vectors) return { ok: false, status: failureStatus(upstream), error: EMBEDDING_PROVIDER_FAILED };
  const usage = body?.usage ?? {};
  return { ok: true, vectors, tokens: tokensUsed(usage), costUSD: reportedCostUSD(usage) };
}

/** A refusal keeps its status; an accepted reply without usable vectors is a bad gateway. */
const failureStatus = (upstream: { ok: boolean; status: number }) => upstream.ok ? 502 : upstream.status;

const tokensUsed = (usage: { prompt_tokens?: number; total_tokens?: number }) =>
  usage.prompt_tokens ?? usage.total_tokens ?? 0;

/** A request that never got a reply: a gateway timeout if it ran out of time, else a bad gateway. */
export function embeddingFailure(error: unknown): EmbeddingResult {
  return isOutboundRequestTimeout(error)
    ? { ok: false, status: 504, error: "Embedding timed out" }
    : { ok: false, status: 502, error: EMBEDDING_PROVIDER_FAILED };
}
