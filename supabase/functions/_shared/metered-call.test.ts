import { strict as assert } from "node:assert";
import { CREDITS_EXHAUSTED, MeteredCall, MeteredLease, UsageAccounting } from "./metered-call.ts";
import { jsonResponder } from "./http.ts";
Deno.test("ambiguous completion retries the same request and payload", async () => {
  const keys: unknown[] = [];
  const accounting = new UsageAccounting({ rpc: (_: string, args: Record<string, unknown>) => {
    keys.push(args); return Promise.resolve(keys.length === 1 ? { error: { message: "lost ack" }, data: null } : { error: null, data: { pending: false } });
  } }, "user", "openrouter_stream", "model");
  await accounting.complete({ outcome: "settled", model: "model", credits: 4, tokensIn: 100, tokensOut: 8, durationSeconds: 2 });
  assert.equal(keys.length, 2); assert.deepEqual(keys[0], keys[1]);
});
Deno.test("dispatch requires a durable checkpoint before paid provider work", async () => {
  for (const data of [false, null]) {
    const accounting = new UsageAccounting({ rpc: () => Promise.resolve({ data, error: null }) }, "user", "route", "model");
    await assert.rejects(() => accounting.dispatch(), /checkpoint unavailable/);
  }
});

const json = jsonResponder({ "Content-Type": "application/json" });
const granted = { data: [{ allowed: true, credits_used: 3, credit_limit: 100, plan_id: "pro" }], error: null };

/** A ledger that records its writes. `answers` overrides a call by name. */
function ledger(answers: Record<string, unknown> = {}) {
  const writes: { name: string; args: Record<string, unknown> }[] = [];
  const db = {
    rpc: (name: string, args: Record<string, unknown>) => {
      writes.push({ name, args });
      const fallback = name === "reserve_ai_usage" ? granted
        : name === "dispatch_ai_usage" ? { data: true, error: null }
        : { data: { pending: false }, error: null };
      return Promise.resolve(answers[name] ?? fallback);
    },
  };
  const call = new MeteredCall(new UsageAccounting(db, "user", "route", "model"), json);
  const outcomes = () => writes.filter((w) => w.name === "complete_ai_usage").map((w) => w.args);
  return { call, writes, outcomes };
}

Deno.test("a hold reports the account's position", async () => {
  const { call } = ledger();
  assert.deepEqual(await call.hold(5), { creditsUsed: 3, creditsLimit: 100, planId: "pro" });
  assert.equal(call.isOpen, true);
  assert.equal(call.heldCredits, 5);
});

Deno.test("an unverified account is told to confirm its email, not to upgrade", async () => {
  const { call } = ledger({ reserve_ai_usage: { data: null, error: { code: "P0002", message: "x" } } });
  const refused = await call.hold(5) as Response;
  assert.equal(refused.status, 403);
  assert.equal((await refused.json()).verification_required, true);
  assert.equal(call.isOpen, false);
});

Deno.test("a concurrently exhausted capture quota returns a plan refusal before dispatch", async () => {
  const { call, writes } = ledger({ reserve_ai_usage: { data: null, error: { code: "P0005", message: "quota" } } });
  const refused = await call.hold(5) as Response;
  assert.equal(refused.status, 403);
  assert.equal((await refused.json()).code, "capture_limit");
  assert.equal(call.isOpen, false);
  assert.deepEqual(writes.map((w) => w.name), ["reserve_ai_usage"]);
});

Deno.test("a spent account gets the paywall marker", async () => {
  const { call } = ledger({
    reserve_ai_usage: { data: [{ allowed: false, credits_used: 100, credit_limit: 100, plan_id: "pro" }], error: null },
  });
  const refused = await call.hold(5) as Response;
  assert.equal(refused.status, 429);
  const body = await refused.json();
  assert.equal(body.code, CREDITS_EXHAUSTED);
  assert.equal(body.credits_used, 100);
});

Deno.test("an accounting failure is a 503, not a paywall", async () => {
  const { call } = ledger({ reserve_ai_usage: { data: null, error: { code: "57014", message: "timeout" } } });
  assert.equal((await call.hold(5) as Response).status, 503);
});

Deno.test("a refund waits for a hold still in flight, as a live answer's does", async () => {
  let grant!: (value: unknown) => void;
  const writes: string[] = [];
  const call = new MeteredCall(new UsageAccounting({
    rpc: (name: string) => {
      writes.push(name);
      if (name === "reserve_ai_usage") return new Promise((resolve) => { grant = resolve; });
      return Promise.resolve({ data: { pending: false }, error: null });
    },
  }, "user", "route", "model"), json);
  const held = call.hold(5);
  const refunded = call.refund("model");
  grant(granted);
  await Promise.all([held, refunded]);
  assert.deepEqual(writes, ["reserve_ai_usage", "complete_ai_usage"]);
});

Deno.test("refunding a refused hold writes nothing", async () => {
  const { call, outcomes } = ledger({ reserve_ai_usage: { data: [{ allowed: false }], error: null } });
  await call.hold(5);
  await call.refund("model");
  assert.deepEqual(outcomes(), []);
});

Deno.test("a failure before dispatch refunds", async () => {
  const { call, outcomes } = ledger();
  await call.hold(5);
  await call.abandon("model", 12);
  assert.equal(outcomes().length, 1);
  assert.equal(outcomes()[0].p_outcome, "refunded");
  assert.equal(outcomes()[0].p_credits, 0);
  assert.equal(outcomes()[0].p_duration_seconds, 0);
});

Deno.test("a failure after dispatch keeps the hold as unknown", async () => {
  const { call, outcomes } = ledger();
  await call.hold(5);
  await call.dispatch();
  await call.abandon("model", 12);
  assert.equal(outcomes()[0].p_outcome, "unknown");
  assert.equal(outcomes()[0].p_credits, 5);
  assert.equal(outcomes()[0].p_duration_seconds, 12);
});

Deno.test("a resized hold is what an unknown outcome keeps", async () => {
  const { call, outcomes } = ledger();
  await call.hold(5);
  await call.dispatch();
  call.resize(9);
  await call.markUnknown("fallback", 1);
  assert.equal(outcomes()[0].p_credits, 9);
  assert.equal(outcomes()[0].p_model, "fallback");
});

Deno.test("a dispatched call can still be refunded when nothing was delivered", async () => {
  const { call, outcomes } = ledger();
  await call.hold(5);
  await call.dispatch();
  await call.refund("model");
  assert.equal(outcomes()[0].p_outcome, "refunded");
});

Deno.test("a failed checkpoint leaves the call undispatched", async () => {
  const { call, outcomes } = ledger({ dispatch_ai_usage: { data: false, error: null } });
  await call.hold(5);
  await assert.rejects(() => call.dispatch());
  await call.abandon("model", 3);
  assert.equal(outcomes()[0].p_outcome, "refunded");
});

Deno.test("a call has one outcome", async () => {
  const { call, outcomes } = ledger();
  await call.hold(5);
  await call.dispatch();
  await call.settle({ model: "model", credits: 2, tokensIn: 10, tokensOut: 3, durationSeconds: 1 });
  await call.abandon("model", 9);
  await call.refund("model");
  await call.markUnknown("model", 9);
  assert.equal(outcomes().length, 1);
  assert.equal(outcomes()[0].p_outcome, "settled");
  assert.equal(call.isOpen, false);
});

Deno.test("a call that never held records nothing", async () => {
  const { call, outcomes } = ledger();
  await call.abandon("model", 1);
  await call.settle({ model: "model", credits: 2, tokensIn: 1, tokensOut: 1, durationSeconds: 1 });
  assert.deepEqual(outcomes(), []);
});

function leaseLedger(start: unknown, finalizeErrors = 0) {
  const finals: Record<string, unknown>[] = [];
  const delays: number[] = [];
  let failures = finalizeErrors;
  const db = {
    rpc: (name: string, args: Record<string, unknown>) => {
      if (name === "start_deepgram_stream_usage_lease") return Promise.resolve(start);
      finals.push(args);
      return Promise.resolve({ error: failures-- > 0 ? { message: "statement timeout" } : null });
    },
  };
  const sleep = (ms: number) => { delays.push(ms); return Promise.resolve(); };
  return { finals, delays, begin: () => MeteredLease.start(db, { userId: "user", model: "nova-3", lane: "mic" }, "nova3", sleep) };
}

const leaseGranted = { data: [{ allowed: true, lease_id: "lease" }], error: null };

Deno.test("a lease reports why it was not granted", async () => {
  const failed = await leaseLedger({ data: null, error: { code: "P0002", message: "not verified" } }).begin();
  assert.equal(failed.kind, "error");
  const refused = await leaseLedger({ data: [{ allowed: false, credits_used: 9 }], error: null }).begin();
  assert.equal(refused.kind, "refused");
  const noId = await leaseLedger({ data: [{ allowed: true }], error: null }).begin();
  assert.equal(noId.kind, "refused");
});

Deno.test("finalizing twice settles once, on the audio at the time", async () => {
  const { begin, finals } = leaseLedger(leaseGranted);
  const started = await begin();
  assert.equal(started.kind, "granted");
  if (started.kind !== "granted") return;
  await Promise.all([started.lease.finalize(() => 7), started.lease.finalize(() => 99)]);
  await started.lease.finalize(() => 100);
  assert.equal(finals.length, 1);
  assert.equal(finals[0].p_audio_seconds, 7);
  assert.equal(finals[0].p_lease_id, "lease");
});

Deno.test("a failed finalize retries with backoff and the latest audio", async () => {
  const { begin, finals, delays } = leaseLedger(leaseGranted, 2);
  const started = await begin();
  if (started.kind !== "granted") throw new Error("expected a lease");
  let seconds = 1;
  await started.lease.finalize(() => seconds++);
  assert.deepEqual(delays, [1_000, 3_000]);
  assert.deepEqual(finals.map((row) => row.p_audio_seconds), [1, 2, 3]);
});

Deno.test("finalize gives up after three tries and does not throw", async () => {
  const { begin, finals } = leaseLedger(leaseGranted, 99);
  const started = await begin();
  if (started.kind !== "granted") throw new Error("expected a lease");
  await started.lease.finalize(() => 1);
  assert.equal(finals.length, 3);
});

Deno.test("a lease with a device id is admitted and started in one database call", async () => {
  const calls: string[] = [];
  const db = {
    rpc: (name: string) => {
      calls.push(name);
      return Promise.resolve({ data: [{ refusal: null, allowed: true, lease_id: "lease" }], error: null });
    },
  };
  const started = await MeteredLease.start(db, { userId: "u", model: "nova-3", lane: "mic", deviceId: "dev" }, "nova3");
  assert.equal(started.kind, "granted");
  assert.deepEqual(calls, ["start_admitted_stream_usage_lease"]);
});

Deno.test("a Free-tier refusal arrives before any lease exists", async () => {
  const db = {
    rpc: () => Promise.resolve({ data: [{ refusal: "free_device_limit", allowed: false, lease_id: null }], error: null }),
  };
  const started = await MeteredLease.start(db, { userId: "u", model: "nova-3", lane: "mic", deviceId: "dev" }, "nova3");
  assert.deepEqual(started, { kind: "free_refused", reason: "free_device_limit" });
});

Deno.test("an exhausted balance is still a refused lease, not a Free-tier refusal", async () => {
  const db = {
    rpc: () => Promise.resolve({ data: [{ refusal: null, allowed: false, lease_id: null, credits_used: 5 }], error: null }),
  };
  const started = await MeteredLease.start(db, { userId: "u", model: "nova-3", lane: "mic", deviceId: "" }, "nova3");
  assert.equal(started.kind, "refused");
});
