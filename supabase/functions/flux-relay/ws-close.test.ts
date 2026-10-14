import { strict as assert } from "node:assert";
import { closeQuietly, safeCloseCode } from "./ws-close.ts";

Deno.test("registered codes Deno rejects are mapped into the allowed range", () => {
  for (const code of [1008, 1009, 1011, 1012]) {
    const mapped = safeCloseCode(code);
    assert.ok(mapped === 1000 || (mapped >= 3000 && mapped <= 4999));
  }
  assert.equal(safeCloseCode(1011), 4011);
  assert.equal(safeCloseCode(1000), 1000);
  assert.equal(safeCloseCode(4001), 4001);
  assert.equal(safeCloseCode(5), 4000);
});

Deno.test("closeQuietly never throws and skips sockets already closing", () => {
  const sent: number[] = [];
  const ok = { readyState: 1, close: (c?: number) => void sent.push(c!) };
  assert.equal(closeQuietly(ok, 1011, "x"), true);
  assert.deepEqual(sent, [4011]);
  const throwing = { readyState: 1, close: () => { throw new Error("boom"); } };
  assert.equal(closeQuietly(throwing, 1000, "x"), false);
  assert.equal(closeQuietly({ readyState: 2, close: () => { throw new Error("no"); } }, 1000, "x"), false);
  assert.equal(closeQuietly(null, 1000, "x"), false);
});
