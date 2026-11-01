import { strict as assert } from "node:assert";
import { moderationChunks, moderationVerdictFromBody } from "./moderation.ts";

const SIZE = 12_000;

Deno.test("short text is one chunk", () => {
  assert.deepEqual(moderationChunks("hello"), ["hello"]);
  assert.deepEqual(moderationChunks("x".repeat(11_000)), ["x".repeat(11_000)]);
});

Deno.test("long text is cut into overlapping chunks that together cover all of it", () => {
  const text = Array.from({ length: 30_000 }, (_, i) => String.fromCharCode(97 + (i % 26))).join("");
  const chunks = moderationChunks(text);

  assert.ok(chunks.length >= 3);
  for (const chunk of chunks) assert.ok(chunk.length > 0 && chunk.length <= SIZE, `chunk of ${chunk.length}`);
  assert.equal(chunks[0], text.slice(0, SIZE));
  // Each chunk starts 256 characters before the previous one ended, so a phrase on a seam is seen whole.
  for (let i = 1; i < chunks.length; i++) {
    const start = i * (SIZE - 256);
    assert.equal(chunks[i], text.slice(start, start + SIZE), `chunk ${i}`);
  }
  assert.ok(text.endsWith(chunks[chunks.length - 1]), "the last chunk reaches the end");
});

Deno.test("an empty text has nothing to screen", () => {
  assert.deepEqual(moderationChunks(""), []);
});

Deno.test("one flagged result flags the text; none clears it", () => {
  assert.equal(moderationVerdictFromBody({ results: [{ flagged: false }, { flagged: true }] }), "flagged");
  assert.equal(moderationVerdictFromBody({ results: [{ flagged: false }, {}] }), "clear");
  assert.equal(moderationVerdictFromBody({ results: [] }), "clear");
});

/** Only a positive verdict blocks: a malformed answer from the screen must not stop an answer. */
Deno.test("only a literal true counts as flagged", () => {
  for (const flagged of ["true", 1, "yes", null, undefined]) {
    assert.equal(moderationVerdictFromBody({ results: [{ flagged }] }), "clear", String(flagged));
  }
});

Deno.test("an answer that is not a list of results is unavailable, not clear", () => {
  for (const body of [null, undefined, {}, { results: "x" }, { results: {} }, "text", 5]) {
    assert.equal(moderationVerdictFromBody(body), "unavailable", JSON.stringify(body));
  }
});
