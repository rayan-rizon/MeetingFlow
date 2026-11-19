import { strict as assert } from "node:assert";
import { MeteredRequest, type MeteredOperation, type MeteredEnvironment } from "./metered-request.ts";
import { MeteredCall, UsageAccounting } from "../_shared/metered-call.ts";
import { jsonResponder } from "../_shared/http.ts";
import { IncompleteStreamError } from "./openrouter-stream.ts";
import { creditsForTokens } from "./credit-pricing.ts";

const json = jsonResponder({ "Content-Type": "application/json" });
const allowed = { plan: { planId: "pro", creditsUsed: 0, creditsLimit: 100 }, budget: null };
function deferred<T>() {
  let resolve!: (value: T) => void;
  let reject!: (reason: unknown) => void;
  const promise = new Promise<T>((a, b) => { resolve = a; reject = b; });
  return { promise, resolve, reject };
}
function fixture(reserve?: (model: string) => Promise<unknown>) {
  const writes: { name: string; args: Record<string, unknown> }[] = [];
  const background: Promise<void>[] = [];
  const environment: MeteredEnvironment = {
    call: (model) => new MeteredCall(new UsageAccounting({ rpc: async (name: string, args: Record<string, unknown>) => {
      writes.push({ name, args });
      if (name === "reserve_ai_usage") return reserve ? await reserve(model)
        : { data: [{ allowed: true, credits_used: 0, credit_limit: 100, plan_id: "pro" }], error: null };
      return { data: name === "dispatch_ai_usage" ? true : { pending: false }, error: null };
    } }, "user", "openrouter_stream", model), json),
    unavailable: () => json({ error: "Usage accounting unavailable" }, 503),
    background: (work) => { background.push(work); },
    lookupGeneration: () => Promise.resolve(undefined),
    usageDeadlineMs: 20,
  };
  return { environment, writes, background,
    outcomes: () => writes.filter(w => w.name === "complete_ai_usage").map(w => w.args) };
}
async function start(f: ReturnType<typeof fixture>, early = false) {
  const result = await MeteredRequest.admit({ model: "deepseek/deepseek-v4-flash", admission: () => Promise.resolve(allowed),
    resolveModel: (model) => model, earlyCredits: early ? 4 : undefined }, f.environment);
  assert.ok(!(result instanceof Response));
  return result;
}
function operation(overrides: Partial<MeteredOperation> = {}): MeteredOperation {
  return { credits: 4, generate: () => Promise.resolve({ response: json({ answer: "safe" }, 200),
    usage: { tokensIn: 20, tokensOut: 10 } }), ...overrides };
}
Deno.test("interactive admission overlaps its hold and refusal refunds even a late grant", async () => {
  const hold = deferred<unknown>(); const admitted = deferred<typeof allowed | Response>();
  const f = fixture(() => hold.promise);
  const request = MeteredRequest.admit({ model: "model", admission: () => admitted.promise,
    resolveModel: model => model, earlyCredits: 4 }, f.environment);
  assert.deepEqual(f.writes.map(w => w.name), ["reserve_ai_usage"]);
  admitted.resolve(json({ error: "suspended" }, 403));
  hold.resolve({ data: [{ allowed: true, credits_used: 0, credit_limit: 100, plan_id: "pro" }], error: null });
  assert.equal((await request as Response).status, 403);
  assert.equal(f.outcomes()[0]?.p_outcome, "refunded");
  assert.equal(f.writes.some(w => w.name === "dispatch_ai_usage"), false);
});
Deno.test("background admission refuses without taking a speculative hold", async () => {
  const f = fixture();
  const result = await MeteredRequest.admit({ model: "model", admission: () => Promise.resolve(json({}, 429)),
    resolveModel: model => model }, f.environment);
  assert.equal((result as Response).status, 429); assert.equal(f.writes.length, 0);
});
Deno.test("a refused premium hold can retry the cheaper served model", async () => {
  const f = fixture(model => Promise.resolve({ data: [{ allowed: model === "cheap", credit_limit: 100 }], error: null }));
  const request = await MeteredRequest.admit({ model: "premium", admission: () => Promise.resolve(allowed),
    resolveModel: () => "cheap", earlyCredits: 9 }, f.environment);
  assert.ok(!(request instanceof Response));
  const result = await request.execute(operation()); assert.ok(!(result instanceof Response));
  await Promise.all(f.background);
  assert.deepEqual(f.writes.filter(w => w.name === "reserve_ai_usage").map(w => w.args.p_model), ["premium", "cheap"]);
  assert.equal(f.outcomes().length, 1); assert.equal(f.outcomes()[0]?.p_model, "cheap");
});
Deno.test("a granted premium hold is returned before the cheaper served model is held", async () => {
  // A hold sized for the premium model that is kept after a downgrade inflates
  // the usage total, which can fire an auto top-up charge the user never needed.
  const f = fixture();
  const request = await MeteredRequest.admit({ model: "premium", admission: () => Promise.resolve(allowed),
    resolveModel: () => "cheap", earlyCredits: 24 }, f.environment);
  assert.ok(!(request instanceof Response));
  const result = await request.execute(operation({ credits: 1.2 })); assert.ok(!(result instanceof Response));
  await Promise.all(f.background);
  const trail = f.writes.filter(w => w.name === "reserve_ai_usage" || w.name === "complete_ai_usage")
    .map(w => w.name === "reserve_ai_usage" ? `reserve ${w.args.p_model} ${w.args.p_credits}` : `${w.args.p_outcome} ${w.args.p_model}`);
  assert.deepEqual(trail, ["reserve premium 24", "refunded premium", "reserve cheap 1.2", "settled cheap"]);
});
Deno.test("a premium request served as itself keeps its single early hold", async () => {
  const f = fixture();
  const request = await MeteredRequest.admit({ model: "premium", admission: () => Promise.resolve(allowed),
    resolveModel: model => model, earlyCredits: 24 }, f.environment);
  assert.ok(!(request instanceof Response));
  await request.execute(operation({ credits: 24 })); await Promise.all(f.background);
  assert.equal(f.writes.filter(w => w.name === "reserve_ai_usage").length, 1);
  assert.equal(f.outcomes().some(o => o.p_outcome === "refunded"), false);
});
Deno.test("screening denial before dispatch refunds and never starts the provider", async () => {
  const f = fixture(); const request = await start(f, true);
  const result = await request.execute(operation({ screening: { mode: "overlap", check: () => Promise.resolve(json({}, 403)) },
    generate: () => { throw new Error("provider must not start"); } }));
  assert.equal((result as Response).status, 403); assert.equal(f.outcomes()[0]?.p_outcome, "refunded");
  assert.equal(f.writes.some(w => w.name === "dispatch_ai_usage"), false);
});
Deno.test("screening and provider overlap but denied output is discarded and refunded", async () => {
  const f = fixture(); const request = await start(f); const screen = deferred<Response | null>();
  const started = deferred<void>(); let aborted = false, discarded = false;
  const pending = request.execute(operation({ screening: { mode: "overlap", check: () => screen.promise,
    discard: async result => { await result.response.body?.cancel(); discarded = true; } },
    generate: signal => { signal.addEventListener("abort", () => { aborted = true; }); started.resolve();
      return Promise.resolve({ response: new Response("secret text"), usage: { tokensIn: 1, tokensOut: 1 } }); } }));
  await started.promise;
  assert.equal(f.outcomes().length, 0);
  screen.resolve(json({ error: "refused" }, 403));
  assert.equal((await pending as Response).status, 403);
  assert.ok(aborted && discarded); assert.equal(f.outcomes()[0]?.p_outcome, "refunded");
});
Deno.test("checkpoint failure prevents provider work and refunds; dispatched failure stays unknown", async () => {
  for (const dispatched of [false, true]) {
    const f = fixture();
    const original = f.environment.call;
    f.environment.call = model => { const call = original(model);
      if (!dispatched) call.dispatch = () => Promise.reject(new Error("checkpoint")); return call; };
    const request = await start(f);
    await assert.rejects(() => request.execute(operation({ generate: () => { throw new Error(dispatched ? "provider" : "unexpected provider"); } })),
      new RegExp(dispatched ? "provider" : "checkpoint"));
    assert.equal(f.outcomes()[0]?.p_outcome, dispatched ? "unknown" : "refunded");
  }
});
Deno.test("provider rejection refunds while accepted malformed output remains accounted", async () => {
  for (const accepted of [false, true]) {
    const f = fixture(); const request = await start(f);
    await request.execute(operation({ generate: () => Promise.resolve({ response: json({}, 502),
      providerAccepted: accepted, usage: { tokensIn: 20, tokensOut: 10 } }) }));
    await Promise.all(f.background);
    assert.equal(f.outcomes()[0]?.p_outcome, accepted ? "settled" : "refunded");
  }
});
Deno.test("partial streams settle below the hold; missing usage is unknown after its deadline", async () => {
  const f = fixture(); const request = await start(f);
  const result = await request.execute(operation({ generate: () => Promise.resolve({ response: new Response("partial"),
    usage: Promise.reject(new IncompleteStreamError(new Error("cut off"), "generation", "partial answer", true)) }) }));
  assert.ok(!(result instanceof Response)); await Promise.all(f.background);
  assert.equal(f.outcomes()[0]?.p_outcome, "settled"); assert.ok(Number(f.outcomes()[0]?.p_credits) <= 4);
  const missing = fixture(); const other = await start(missing);
  await other.execute(operation({ generate: () => Promise.resolve({ response: new Response("answer"), usage: new Promise(() => {}) }) }));
  await Promise.all(missing.background);
  assert.equal(missing.outcomes()[0]?.p_outcome, "unknown");
});
Deno.test("one request cannot dispatch twice or settle twice", async () => {
  const f = fixture(); const request = await start(f);
  await request.execute(operation()); await assert.rejects(() => request.execute(operation()), /already/);
  await Promise.all(f.background);
  assert.equal(f.writes.filter(w => w.name === "dispatch_ai_usage").length, 1);
  assert.equal(f.outcomes().length, 1);
});

Deno.test("an admission transport failure cleans up a hold granted later", async () => {
  const hold = deferred<unknown>(); const f = fixture(() => hold.promise);
  const request = MeteredRequest.admit({ model: "model", earlyCredits: 4,
    admission: () => Promise.reject(new Error("admission offline")), resolveModel: model => model }, f.environment);
  hold.resolve({ data: [{ allowed: true, credits_used: 0, credit_limit: 100, plan_id: "pro" }], error: null });
  await assert.rejects(() => request, /admission offline/);
  assert.equal(f.outcomes()[0]?.p_outcome, "refunded");
});
Deno.test("a billed-usage lookup failure still records an unknown terminal outcome", async () => {
  const f = fixture(); f.environment.lookupGeneration = () => Promise.reject(new Error("lookup offline"));
  const request = await start(f);
  await request.execute(operation({ generate: () => Promise.resolve({ response: new Response("partial"),
    usage: Promise.reject(new IncompleteStreamError(new Error("cut off"), "generation", "partial", true)) }) }));
  await Promise.all(f.background);
  assert.equal(f.outcomes()[0]?.p_outcome, "unknown");
});
Deno.test("a screening adapter rejection aborts already-started generation", async () => {
  const f = fixture(); const request = await start(f); const screen = deferred<Response | null>();
  const started = deferred<void>(); let aborted = false;
  const pending = request.execute(operation({ screening: { mode: "overlap", check: () => screen.promise },
    generate: signal => { signal.addEventListener("abort", () => { aborted = true; }); started.resolve();
      return Promise.resolve({ response: new Response("must not escape"), usage: { tokensIn: 1, tokensOut: 1 } }); } }));
  await started.promise; screen.reject(new Error("screening offline"));
  await assert.rejects(() => pending, /screening offline/);
  assert.equal(aborted, true);
  assert.equal(f.outcomes()[0]?.p_outcome, "unknown");
});

Deno.test("a mapped provider rejection stays a refusal rather than a successful-work result", async () => {
  const f = fixture(); const request = await start(f);
  const mapped = json({ provider_error: "PROVIDER_RATE_LIMITED", upgrade_required: false }, 503);
  const result = await request.execute(operation({ providerFailure: () => Promise.resolve(mapped),
    generate: () => Promise.resolve({ response: new Response("throttled", { status: 429 }), usage: { tokensIn: 0, tokensOut: 0 } }) }));
  assert.ok(result instanceof Response);
  assert.equal(result.status, 503);
  assert.equal((await result.json()).upgrade_required, false);
  assert.equal(f.outcomes()[0]?.p_outcome, "refunded");
});

Deno.test("usage is priced at the model that served the request, not the one requested", async () => {
  const f = fixture();
  const result = await MeteredRequest.admit({ model: "typesafe/jev-1.14", admission: () => Promise.resolve(allowed),
    resolveModel: model => model }, f.environment);
  assert.ok(!(result instanceof Response));
  const out = await result.execute({ credits: 200, generate: () => Promise.resolve({ response: json({ ok: true }, 200),
    usage: { tokensIn: 1_000_000, tokensOut: 0 }, servedModel: "baseten/mammoth-1" }) });
  assert.ok(!(out instanceof Response));
  await Promise.all(f.background);
  const settled = f.outcomes();
  assert.equal(settled.length, 1);
  assert.equal(settled[0].p_model, "baseten/mammoth-1");
  // 1M tokens at $0.10 x 1.055 fee x 1.2 buffer, 1 credit = $0.001; the old Jev rate gave ~53 credits.
  assert.equal(settled[0].p_credits, creditsForTokens("baseten/mammoth-1", 1_000_000, 0));
  assert.ok(Number(settled[0].p_credits) > creditsForTokens("typesafe/jev-1.14", 1_000_000, 0));
});
