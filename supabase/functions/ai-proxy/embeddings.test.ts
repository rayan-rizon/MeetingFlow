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
