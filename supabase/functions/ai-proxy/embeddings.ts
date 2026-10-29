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
  const inputs = value?.inputs;
  if (!Array.isArray(inputs) || inputs.length === 0 || !inputs.every((i) => typeof i === "string" && i.trim().length > 0)) {
    return "inputs must be non-empty strings";
  }
  if (inputType === "query") {
    if (inputs.length !== 1) return "a query embeds one input";
    if (inputs[0].length > MAX_QUERY_CHARS) return "query too long";
  } else {
    if (inputs.length > MAX_DOCUMENT_INPUTS) return "too many inputs";
    if (inputs.some((i) => i.length > MAX_DOCUMENT_INPUT_CHARS)) return "input too long";
    if (inputs.reduce((sum, i) => sum + i.length, 0) > MAX_DOCUMENT_BATCH_CHARS) return "batch too large";
  }
  return { inputType, inputs };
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
    const embedding = item?.embedding;
    if (typeof embedding === "string" && embedding.length > 0) {
      out.push(embedding);
    } else if (Array.isArray(embedding) && embedding.length > 0 && embedding.every((x) => typeof x === "number")) {
      const floats = new Float32Array(embedding);
      const bytes = new Uint8Array(floats.buffer);
      let binary = "";
      for (let i = 0; i < bytes.length; i += 0x8000) binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
      out.push(btoa(binary));
    } else {
      return null;
    }
  }
  return out;
}

/** Sliding one-minute window per user, local to this isolate. */
export class QueryRateLimit {
  private readonly hits = new Map<string, number[]>();
  constructor(private readonly perMinute = 40, private readonly now: () => number = Date.now) {}

  allow(userId: string): boolean {
    const now = this.now();
    const recent = (this.hits.get(userId) ?? []).filter((t) => now - t < 60_000);
    if (recent.length >= this.perMinute) {
      this.hits.set(userId, recent);
      return false;
    }
    recent.push(now);
    this.hits.set(userId, recent);
    if (this.hits.size > 5_000) {
      for (const [key, times] of this.hits) {
        if (times.every((t) => now - t >= 60_000)) this.hits.delete(key);
      }
    }
    return true;
  }
}
