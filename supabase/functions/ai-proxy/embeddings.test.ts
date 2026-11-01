import { strict as assert } from "node:assert";
import {
  buildEmbeddingRequest,
  EMBEDDING_MODEL,
  MAX_DOCUMENT_INPUTS,
  QueryRateLimit,
  validateEmbeddingPayload,
  vectorsAsBase64,
} from "./embeddings.ts";

Deno.test("a query is one short input; a document batch is bounded", () => {
  assert.deepEqual(validateEmbeddingPayload({ input_type: "query", inputs: ["Can we cancel anytime?"] }),
    { inputType: "query", inputs: ["Can we cancel anytime?"] });
  assert.equal(typeof validateEmbeddingPayload({ input_type: "query", inputs: ["a", "b"] }), "string");
  assert.equal(typeof validateEmbeddingPayload({ input_type: "query", inputs: ["x".repeat(1_001)] }), "string");
  assert.equal(typeof validateEmbeddingPayload({ input_type: "document", inputs: new Array(MAX_DOCUMENT_INPUTS + 1).fill("x") }), "string");
  assert.equal(typeof validateEmbeddingPayload({ input_type: "document", inputs: ["x".repeat(2_001)] }), "string");
  assert.equal(typeof validateEmbeddingPayload({ input_type: "document", inputs: new Array(30).fill("x".repeat(1_700)) }), "string");
  for (const bad of [null, {}, { input_type: "other", inputs: ["x"] }, { input_type: "query", inputs: [] }, { input_type: "query", inputs: ["  "] }, { input_type: "query", inputs: [3] }]) {
    assert.equal(typeof validateEmbeddingPayload(bad), "string");
  }
});

Deno.test("the provider request names the model, the input type and base64 output", () => {
  const body = buildEmbeddingRequest({ inputType: "document", inputs: ["a", "b"] });
  assert.deepEqual(body, { model: EMBEDDING_MODEL, input: ["a", "b"], input_type: "document", encoding_format: "base64" });
});

Deno.test("vectors come back as base64 float32 in input order, whatever the provider sent", () => {
  const packed = vectorsAsBase64([
    { index: 1, embedding: [0.5, -1] },
    { index: 0, embedding: "AACAPwAAAEA=" }, // [1, 2] as float32 LE
  ], 2)!;
  assert.equal(packed[0], "AACAPwAAAEA=");
  const bytes = Uint8Array.from(atob(packed[1]), (c) => c.charCodeAt(0));
  assert.deepEqual(Array.from(new Float32Array(bytes.buffer)), [0.5, -1]);
  assert.equal(vectorsAsBase64([{ index: 0, embedding: [1] }], 2), null);
  assert.equal(vectorsAsBase64([{ index: 0, embedding: [] }], 1), null);
  assert.equal(vectorsAsBase64(undefined, 1), null);
});

Deno.test("query embeddings are limited per user per minute", () => {
  let now = 0;
  const limit = new QueryRateLimit(3, () => now);
  assert.ok(limit.allow("u") && limit.allow("u") && limit.allow("u"));
  assert.equal(limit.allow("u"), false);
  assert.ok(limit.allow("other"));
  now = 60_001;
  assert.ok(limit.allow("u"));
});

import { embeddingFailure, embeddingOutcome } from "./embeddings.ts";
import { OutboundRequestTimeoutError } from "../_shared/outbound-fetch.ts";

Deno.test("an embedding reply becomes vectors, token count and billed cost", () => {
  const body = { data: [{ index: 0, embedding: "AACAPwAAAEA=" }], usage: { prompt_tokens: 12, cost: 0.0001 } };
  assert.deepEqual(embeddingOutcome({ ok: true, status: 200 }, body, 1), {
    ok: true, vectors: ["AACAPwAAAEA="], tokens: 12, costUSD: 0.0001,
  });
});

Deno.test("the token count falls back to the total, then to zero, and the cost may be unreported", () => {
  const data = [{ index: 0, embedding: "AACAPwAAAEA=" }];
  assert.equal((embeddingOutcome({ ok: true, status: 200 }, { data, usage: { total_tokens: 9 } }, 1) as { tokens: number }).tokens, 9);
  const bare = embeddingOutcome({ ok: true, status: 200 }, { data }, 1) as { tokens: number; costUSD?: number };
  assert.equal(bare.tokens, 0);
  assert.equal(bare.costUSD, undefined);
});

Deno.test("a provider refusal keeps its status; a reply without the vectors is a bad gateway", () => {
  assert.deepEqual(embeddingOutcome({ ok: false, status: 429 }, { error: "slow down" }, 1), {
    ok: false, status: 429, error: "Embedding provider failed",
  });
  const unreadable = { ok: false, status: 502, error: "Embedding provider failed" };
  assert.deepEqual(embeddingOutcome({ ok: true, status: 200 }, { data: [] }, 1), unreadable);
  assert.deepEqual(embeddingOutcome({ ok: true, status: 200 }, null, 1), unreadable);
  assert.deepEqual(embeddingOutcome({ ok: true, status: 200 }, { data: [{ index: 0, embedding: "AACAPwAAAEA=" }] }, 2), unreadable, "one vector for two inputs");
});

Deno.test("a request that timed out is a gateway timeout; anything else is a bad gateway", () => {
  assert.deepEqual(embeddingFailure(new OutboundRequestTimeoutError(4_000)), { ok: false, status: 504, error: "Embedding timed out" });
  assert.deepEqual(embeddingFailure(new DOMException("slow", "TimeoutError")), { ok: false, status: 504, error: "Embedding timed out" });
  assert.deepEqual(embeddingFailure(new Error("socket closed")), { ok: false, status: 502, error: "Embedding provider failed" });
  assert.deepEqual(embeddingFailure("boom"), { ok: false, status: 502, error: "Embedding provider failed" });
});

import { MAX_DOCUMENT_BATCH_CHARS, MAX_DOCUMENT_INPUT_CHARS, MAX_QUERY_CHARS } from "./embeddings.ts";

Deno.test("each way an embedding payload is wrong says so, and the limits are inclusive", () => {
  const reason = (body: unknown) => validateEmbeddingPayload(body) as string;
  assert.equal(reason({ input_type: "other", inputs: ["x"] }), "input_type must be query or document");
  assert.equal(reason(null), "input_type must be query or document");
  for (const inputs of [undefined, "x", [], [""], ["a", " "], [1]]) {
    assert.equal(reason({ input_type: "document", inputs }), "inputs must be non-empty strings", JSON.stringify(inputs));
  }
  assert.equal(reason({ input_type: "query", inputs: ["a", "b"] }), "a query embeds one input");
  assert.equal(reason({ input_type: "query", inputs: ["x".repeat(MAX_QUERY_CHARS + 1)] }), "query too long");
  assert.equal(reason({ input_type: "document", inputs: new Array(MAX_DOCUMENT_INPUTS + 1).fill("x") }), "too many inputs");
  assert.equal(reason({ input_type: "document", inputs: ["x".repeat(MAX_DOCUMENT_INPUT_CHARS + 1)] }), "input too long");
  assert.equal(reason({ input_type: "document", inputs: new Array(25).fill("x".repeat(2_000)) }), "batch too large");

  const query = { inputType: "query", inputs: ["x".repeat(MAX_QUERY_CHARS)] };
  assert.deepEqual(validateEmbeddingPayload({ input_type: "query", inputs: query.inputs }), query);
  const full = new Array(MAX_DOCUMENT_INPUTS).fill("x".repeat(MAX_DOCUMENT_BATCH_CHARS / MAX_DOCUMENT_INPUTS));
  assert.deepEqual(validateEmbeddingPayload({ input_type: "document", inputs: full }), { inputType: "document", inputs: full });
});

Deno.test("a vector the provider sent badly makes the whole batch unusable", () => {
  for (const embedding of [undefined, null, "", [], [1, "2"], [1, null], { 0: 1 }, 5]) {
    assert.equal(vectorsAsBase64([{ index: 0, embedding }], 1), null, JSON.stringify(embedding));
  }
  assert.equal(vectorsAsBase64([{ index: 0, embedding: "AACAPw==" }, { index: 1 }], 2), null, "one bad vector spoils the batch");
  assert.equal(vectorsAsBase64([null], 1), null);
});

Deno.test("a long number vector is packed whole and in order", () => {
  const values = Array.from({ length: 9_000 }, (_, i) => i / 8); // 36,000 bytes: more than one 0x8000 chunk
  const [packed] = vectorsAsBase64([{ index: 0, embedding: values }], 1)!;
  const bytes = Uint8Array.from(atob(packed), (c) => c.charCodeAt(0));
  assert.deepEqual(Array.from(new Float32Array(bytes.buffer)), values);
});

Deno.test("vectors without an index keep their given order", () => {
  assert.deepEqual(vectorsAsBase64([{ embedding: "AA==" }, { embedding: "BB==" }], 2), ["AA==", "BB=="]);
  assert.deepEqual(vectorsAsBase64([{ index: 2, embedding: "C" }, { index: 0, embedding: "A" }, { index: 1, embedding: "B" }], 3), ["A", "B", "C"]);
});

Deno.test("users who have been quiet for a minute are forgotten once the table is large", () => {
  let now = 0;
  const limit = new QueryRateLimit(40, () => now);
  const hits = () => (limit as unknown as { hits: Map<string, number[]> }).hits;

  for (let i = 0; i < 5_001; i++) assert.equal(limit.allow(`user-${i}`), true);
  assert.equal(hits().size, 5_001, "a minute has not passed, so nobody is forgotten yet");

  now = 61_000;
  assert.equal(limit.allow("late"), true);
  assert.deepEqual([...hits().keys()], ["late"], "everyone idle for a minute was dropped");
});

Deno.test("a refused request is not counted and does not start the clean-up", () => {
  let now = 0;
  const limit = new QueryRateLimit(2, () => now);
  assert.equal(limit.allow("a"), true);
  assert.equal(limit.allow("a"), true);
  assert.equal(limit.allow("a"), false);
  now = 59_999;
  assert.equal(limit.allow("a"), false, "still inside the minute");
  now = 60_000;
  assert.equal(limit.allow("a"), true, "the first hits have aged out");
});
