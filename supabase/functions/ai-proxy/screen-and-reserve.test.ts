import { strict as assert } from "node:assert";
import { generateWhileScreening, screenAndReserve, settledValue } from "./screen-and-reserve.ts";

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

Deno.test("the model starts while moderation is still running", async () => {
  const started = performance.now();
  let generationStartedAt = -1;
  const outcome = await generateWhileScreening(
    delay(150).then(() => null),
    async () => { generationStartedAt = performance.now() - started; await delay(150); return "answer"; },
    () => Promise.reject(new Error("must not discard a passed generation")),
  );
  assert.deepEqual(outcome, { result: "answer" });
  assert(generationStartedAt < 20, "generation must not wait for the verdict");
  assert(performance.now() - started < 250, "moderation and the model must overlap");
});

Deno.test("nothing is handed back before moderation passes", async () => {
  let verdictAt = 0;
  const started = performance.now();
  const outcome = await generateWhileScreening(
    delay(120).then(() => { verdictAt = performance.now() - started; return null; }),
    () => Promise.resolve("fast answer"),
    () => Promise.resolve(),
  );
  assert.deepEqual(outcome, { result: "fast answer" });
  assert(performance.now() - started >= verdictAt && verdictAt >= 100);
});

Deno.test("a flagged input aborts the generation and is refused", async () => {
  let aborted = false;
  let discarded = 0;
  const outcome = await generateWhileScreening(
    delay(30).then(() => refused(400)),
    (signal) => new Promise<string>((resolve) => {
      signal.addEventListener("abort", () => { aborted = true; });
      setTimeout(() => resolve("unsafe answer"), 200);
    }),
    async (generation) => { discarded++; await generation; },
  );
  assert.ok("blocked" in outcome);
  assert.equal(outcome.blocked.status, 400);
  assert.equal(aborted, true);
  assert.equal(discarded, 1);
});

Deno.test("a generation that fails after a refusal stays the refusal", async () => {
  const outcome = await generateWhileScreening(
    Promise.resolve(refused(503)),
    () => Promise.reject(new Error("aborted")),
    async (generation) => { await generation; },
  );
  assert.ok("blocked" in outcome);
  assert.equal(outcome.blocked.status, 503);
});

Deno.test("settledValue reports a verdict only once it is in", async () => {
  assert.equal(await settledValue(Promise.resolve(refused(400))).then((r) => r?.status), 400);
  assert.equal(await settledValue(delay(50).then(() => refused(400))), undefined);
});
