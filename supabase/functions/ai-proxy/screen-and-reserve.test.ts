import { strict as assert } from "node:assert";
import { screenAndReserve } from "./screen-and-reserve.ts";

const delay = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));
const refused = (status: number) => new Response(null, { status });

Deno.test("moderation and reservation overlap instead of queueing", async () => {
  const started = performance.now();
  const result = await screenAndReserve(
    async () => { await delay(120); return null; },
    async () => { await delay(120); return { planId: "free" }; },
    () => Promise.reject(new Error("must not refund a passed request")),
  );
  assert.deepEqual(result, { planId: "free" });
  assert(performance.now() - started < 200, "the two waits must not add up");
});

Deno.test("a flagged input is refused and its reservation refunded", async () => {
  let refunds = 0;
  const result = await screenAndReserve(
    () => Promise.resolve(refused(400)),
    () => Promise.resolve({ planId: "pro" }),
    () => { refunds++; return Promise.resolve(); },
  );
  assert(result instanceof Response);
  assert.equal(result.status, 400);
  assert.equal(refunds, 1);
});

Deno.test("when both refuse, the safety refusal wins and nothing is refunded", async () => {
  let refunds = 0;
  const result = await screenAndReserve(
    () => Promise.resolve(refused(503)),
    () => Promise.resolve(refused(429)),
    () => { refunds++; return Promise.resolve(); },
  );
  assert(result instanceof Response);
  assert.equal(result.status, 503);
  assert.equal(refunds, 0);
});

Deno.test("a credit refusal is returned when the input is clean", async () => {
  const result = await screenAndReserve(
    () => Promise.resolve(null),
    () => Promise.resolve(refused(429)),
    () => Promise.reject(new Error("nothing to refund")),
  );
  assert(result instanceof Response);
  assert.equal(result.status, 429);
});
