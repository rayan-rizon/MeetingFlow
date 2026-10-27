import test from "node:test";
import assert from "node:assert/strict";
import { evaluateOne } from "../lib/evaluate.mjs";
import { DIMENSIONS } from "../lib/judge.mjs";
import { EvaluationBudget } from "../lib/budget.mjs";
import { summarize } from "../lib/report.mjs";
const built = { id: "sample", criterion: "test", scenario: { id: "sample", profile: {} },
  turn_classified: { text: "Who owns the review?" }, system: "", user: "Ravi owns the review.", history_after: [],
  expect: { must_include: ["Ravi"] }, policy: { min_words: 1, max_words: 30 } };
const model = { model: "candidate", provider: "mock" };
const judgeModel = { model: "judge", provider: "mock" };
const response = { text: "Ravi owns it.", finishReason: "stop", costUSD: 0, tokensIn: 5, tokensOut: 4 };
const args = { built, model, judgeModel, sanitize: (text) => text };
test("malformed judging blocks quality acceptance without losing candidate output", async () => {
  const r = await evaluateOne({ ...args, call: async (q) => q.model === "candidate" ? response : { text: "bad JSON", costUSD: 0.01, tokensIn: 15, tokensOut: 5 } });
  assert.equal(r.status, "error"); assert.equal(r.passed, false); assert.equal(r.rawAnswer, response.text);
  assert.equal(r.judgeCostUSD, 0.01); assert.equal(r.judge.tokensIn, 15);
});
test("no semantic judge means unverified even if every rule passes", async () => {
  const r = await evaluateOne({ ...args, judgeModel: null, call: async () => response });
  assert.equal(r.status, "unverified"); assert.equal(r.passed, false); assert.equal(r.mechanicalPassed, true);
});
test("valid judging can pass; model failures get no best-of-retries", async () => {
  let calls = 0;
  const good = { ...Object.fromEntries(DIMENSIONS.map((d) => [d, 5])), verdict: "pass", why: "Ravi is the stated owner." };
  const r = await evaluateOne({ ...args, call: async (q) => { calls++; return q.model === "candidate" ? response : { text: JSON.stringify(good) }; } });
  assert.equal(r.status, "pass"); assert.equal(calls, 2);
  calls = 0;
  const failed = await evaluateOne({ ...args, call: async () => { calls++; throw new Error("timeout"); } });
  assert.equal(failed.status, "error"); assert.equal(calls, 1);
});
test("mechanical failure avoids a wasted judge call", async () => {
  let calls = 0;
  const r = await evaluateOne({ ...args, call: async () => { calls++; return { text: "Omar owns it." }; } });
  assert.equal(r.status, "fail"); assert.equal(calls, 1);
});
test("truncated candidate cannot pass", async () => {
  const r = await evaluateOne({ ...args, call: async () => ({ ...response, finishReason: "length" }) });
  assert.equal(r.status, "fail");
});
test("replaying never calls providers and does not claim fresh quality/billing", async () => {
  const r = await evaluateOne({ ...args, judgeModel: null, mechanicalOnly: true, saved: response, call: async () => assert.fail("network called") });
  assert.equal(r.status, "unverified"); assert.equal(r.tokensIn, 0); assert.equal(r.costUSD, 0); assert.equal(r.latencyMs, null);
});
test("shared request admission cannot overshoot under concurrency, including judge calls", async () => {
  const budget = new EvaluationBudget({ maxRequests: 1, maxTokens: 10_000 });
  let calls = 0;
  const r = await evaluateOne({ ...args, call: async (request) => { budget.reserve(request); calls++; return response; } });
  assert.equal(calls, 1); assert.equal(r.status, "error"); assert.match(r.error, /budget exhausted/);
  const concurrent = new EvaluationBudget({ maxRequests: 2, maxTokens: 10_000 });
  const attempts = await Promise.allSettled(Array.from({ length: 10 }, async () => concurrent.reserve({ provider: "mock", system: "", user: "" })));
  assert.equal(attempts.filter((r) => r.status === "fulfilled").length, 2);
});
test("token/currency envelopes block dispatch before spending, unknown prices fail closed", () => {
  const request = { provider: "openrouter", system: "", user: "", policy: { max_output_tokens: 1000 } };
  assert.throws(() => new EvaluationBudget({ maxTokens: 1 }).reserve(request), /exhausted/);
  assert.throws(() => new EvaluationBudget({ maxCostUSD: 0.000001 }).reserve(request), /exhausted/);
  assert.throws(() => new EvaluationBudget({ maxCostUSD: 1 }).reserve({ ...request, provider: "gemini" }), /explicit price/);
});
test("report separates first-try repeated reliability from aggregate passes", () => {
  const s = summarize([{ scenarioId: "a", passed: true }, { scenarioId: "a", passed: false }, { scenarioId: "b", passed: true }, { scenarioId: "b", passed: true }]);
  assert.equal(s.passed, 3); assert.equal(s.repeatedScenarios, 2); assert.equal(s.allTrialsPassed, 1);
});

test("sanitizer errors retain paid output and cannot become a quality pass", async () => {
  const r = await evaluateOne({ ...args, call: async () => response, sanitize: () => { throw new Error("broken sanitizer"); } });
  assert.equal(r.status, "error"); assert.equal(r.rawAnswer, response.text);
  assert.equal(r.tokensIn, 5); assert.equal(r.passed, false);
});
