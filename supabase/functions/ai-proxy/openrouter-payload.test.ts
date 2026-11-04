import { strict as assert } from "node:assert";
import {
  openRouterContentText,
  openRouterResponseText,
  toGeminiCompatibleOpenRouterPayload,
} from "./openrouter-payload.ts";

Deno.test("content is text, or the text of its parts, and nothing else", () => {
  assert.equal(openRouterContentText("hello"), "hello");
  assert.equal(openRouterContentText(["a", { text: "b" }, "c"]), "abc");
  assert.equal(openRouterContentText([{ type: "text", text: "x" }, { type: "image_url", url: "u" }, { text: 5 }, null, 7, {}]), "x");
  for (const value of [undefined, null, 5, true, {}, { text: "x" }]) assert.equal(openRouterContentText(value), "", String(value));
  assert.equal(openRouterContentText([]), "");
});

Deno.test("a streamed delta wins over a whole message, and either may be missing", () => {
  assert.equal(openRouterResponseText({ choices: [{ delta: { content: "d" }, message: { content: "m" } }] }), "d");
  assert.equal(openRouterResponseText({ choices: [{ message: { content: "m" } }] }), "m");
  assert.equal(openRouterResponseText({ choices: [{ delta: { content: null }, message: { content: "m" } }] }), "m");
  assert.equal(openRouterResponseText({ choices: [{ delta: { content: "" }, message: { content: "m" } }] }), "", "an empty delta is still a delta");
  assert.equal(openRouterResponseText({ choices: [{ message: { content: [{ text: "p" }, { text: "q" }] } }] }), "pq");
  for (const data of [undefined, null, {}, { choices: [] }, { choices: [{}] }]) assert.equal(openRouterResponseText(data), "");
});

Deno.test("the reply is reshaped as the candidates the desktop apps already read", () => {
  assert.deepEqual(
    toGeminiCompatibleOpenRouterPayload({
      choices: [{ message: { content: "Hi" } }],
      usage: { prompt_tokens: 10, completion_tokens: 4, total_tokens: 14 },
    }),
    {
      candidates: [{ content: { parts: [{ text: "Hi" }] } }],
      usageMetadata: { promptTokenCount: 10, candidatesTokenCount: 4, totalTokenCount: 14 },
    },
  );
});

Deno.test("no text means no candidates, missing counts are zero, and an error is passed through", () => {
  assert.deepEqual(toGeminiCompatibleOpenRouterPayload({ choices: [{ message: { content: "" } }] }), { candidates: [] });
  assert.deepEqual(toGeminiCompatibleOpenRouterPayload({ usage: {} }), {
    candidates: [],
    usageMetadata: { promptTokenCount: 0, candidatesTokenCount: 0, totalTokenCount: 0 },
  });
  const error = { message: "rate limited", code: 429 };
  assert.deepEqual(toGeminiCompatibleOpenRouterPayload({ error }), { candidates: [], error });
  assert.deepEqual(toGeminiCompatibleOpenRouterPayload(null), { candidates: [] });
});

Deno.test("normalization retains actual provider identity and truncation status", () => {
  const result = toGeminiCompatibleOpenRouterPayload({model:"served-model", provider:"served-endpoint",
    choices:[{finish_reason:"length", message:{content:"partial"}}]});
  assert.equal(result.model, "served-model");
  assert.equal(result.provider, "served-endpoint");
  assert.equal(result.finishReason, "length");
});
