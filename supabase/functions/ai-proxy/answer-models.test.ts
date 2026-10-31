import { strict as assert } from "node:assert";
import {
  ANSWER_MODEL_SPECS,
  ANSWER_MODELS,
  FALLBACK_ANSWER_MODEL,
  modelForPlan,
  outputTokenLimit,
  PLAN_ANSWER_MODELS,
  PREMIUM_ANSWER_MODEL,
  PREMIUM_PLAN_IDS,
  PRIMARY_ANSWER_MODEL,
  reasoningParameter,
  resolveAnswerRoute,
  VISION_MODEL,
} from "./answer-models.ts";

const SELECTABLE = [
  "anthropic/claude-haiku-5.5",
  "deepseek/deepseek-v4.1-flash",
  "z-ai/glm-5.3-flash",
  PREMIUM_ANSWER_MODEL,
];

function testCurrentClientsPassThrough() {
  for (const type of ["openrouter_generate", "openrouter_stream"]) {
    for (const model of [PRIMARY_ANSWER_MODEL, FALLBACK_ANSWER_MODEL, ...SELECTABLE]) {
      assert.deepEqual(resolveAnswerRoute(type, model), { requestType: type, model, legacy: false });
    }
  }
  assert.deepEqual(
    resolveAnswerRoute("openrouter_vision", VISION_MODEL),
    { requestType: "openrouter_vision", model: VISION_MODEL, legacy: false },
  );
}

function testOlderClientsAreServedByTheCurrentModels() {
  const cases: Array<[string, string, string]> = [
    ["gemini_stream", "gemini-2.5-flash", "openrouter_stream"],
    ["gemini_stream", "gemini-2.5-flash-lite", "openrouter_stream"],
    ["gemini_generate", "gemini-3.0-flash", "openrouter_generate"],
    ["openrouter_stream", "gemini-2.5-pro", "openrouter_stream"],
  ];
  for (const [type, model, served] of cases) {
    assert.deepEqual(resolveAnswerRoute(type, model), {
      requestType: served, model: PRIMARY_ANSWER_MODEL, legacy: true,
    });
  }
  // An old client that already used DeepSeek over the Gemini-named route keeps it.
  assert.deepEqual(resolveAnswerRoute("gemini_generate", FALLBACK_ANSWER_MODEL), {
    requestType: "openrouter_generate", model: FALLBACK_ANSWER_MODEL, legacy: true,
  });
  for (const [type, model] of [["gemini_vision", "gemini-2.5-flash-lite"], ["openai_vision", "gpt-5.6-luna"]]) {
    assert.deepEqual(resolveAnswerRoute(type, model), {
      requestType: "openrouter_vision", model: VISION_MODEL, legacy: true,
    });
  }
  // Vision never runs on the text-only fallback.
  assert.equal(resolveAnswerRoute("openrouter_vision", FALLBACK_ANSWER_MODEL).model, VISION_MODEL);
}

function testNonAnswerRoutesAreUntouched() {
  for (const [type, model] of [
    ["openrouter_stt", "microsoft/mai-transcribe-2"],
    ["openrouter_decision", "typesafe/jev-1.14"],
    ["made_up", "anything"],
  ]) {
    assert.deepEqual(resolveAnswerRoute(type, model), { requestType: type, model, legacy: false });
  }
  assert.equal(ANSWER_MODELS.size, 6);
}

function testScreensAreReadByHaikuUnlessSonnetIsChosen() {
  assert.equal(VISION_MODEL, "anthropic/claude-haiku-5.5");
  assert.deepEqual(resolveAnswerRoute("openrouter_vision", PREMIUM_ANSWER_MODEL),
    { requestType: "openrouter_vision", model: PREMIUM_ANSWER_MODEL, legacy: false });
  // Installed clients name GPT-6 Luna for vision; they are read by Haiku too.
  for (const model of [PRIMARY_ANSWER_MODEL, "deepseek/deepseek-v4.1-flash", "z-ai/glm-5.3-flash", "made/up"]) {
    assert.equal(resolveAnswerRoute("openrouter_vision", model).model, VISION_MODEL);
  }
  // A plan without Sonnet that still names it reads on Haiku, answers on Luna.
  assert.equal(modelForPlan(PREMIUM_ANSWER_MODEL, "pro", VISION_MODEL), VISION_MODEL);
  assert.equal(modelForPlan(PREMIUM_ANSWER_MODEL, "pro"), PRIMARY_ANSWER_MODEL);
}

function testPremiumModelsNeedThePremiumPlan() {
  assert.equal(modelForPlan(PREMIUM_ANSWER_MODEL, "unlimited"), PREMIUM_ANSWER_MODEL);
  for (const plan of ["free", "starter", "pro"]) {
    assert.equal(modelForPlan(PREMIUM_ANSWER_MODEL, plan), PRIMARY_ANSWER_MODEL);
  }
  for (const plan of ["starter", "pro"]) {
    for (const model of SELECTABLE.filter((m) => m !== PREMIUM_ANSWER_MODEL)) {
      assert.equal(modelForPlan(model, plan), model);
    }
  }
}

function testFreeIsLimitedToLunaAndTheFallback() {
  const allowed = [PRIMARY_ANSWER_MODEL, FALLBACK_ANSWER_MODEL];
  for (const model of allowed) assert.equal(modelForPlan(model, "free"), model);
  for (const model of ["anthropic/claude-haiku-5.5", "deepseek/deepseek-v4.1-flash", "z-ai/glm-5.3-flash", PREMIUM_ANSWER_MODEL]) {
    assert.equal(modelForPlan(model, "free"), PRIMARY_ANSWER_MODEL, model);
  }
  // Screens are still read by the vision model on Free; that is not an answer pick.
  assert.equal(modelForPlan(VISION_MODEL, "free", VISION_MODEL), VISION_MODEL);
  // Models outside the answer family are never remapped.
  for (const model of ["typesafe/jev-1.14", "microsoft/mai-transcribe-2"]) assert.equal(modelForPlan(model, "free"), model);
  // Paid plans below Premium keep every non-premium model.
  for (const plan of ["starter", "pro"]) {
    for (const model of SELECTABLE.filter((m) => m !== PREMIUM_ANSWER_MODEL)) assert.equal(modelForPlan(model, plan), model);
  }
}

async function testPlanModelListsMatchTheSharedCatalogue() {
  const catalogue = JSON.parse(await Deno.readTextFile(
    new URL("../../../shared/crates/core/src/billing_catalogue.json", import.meta.url)));
  for (const plan of catalogue.plans) {
    const listed: string[] = plan.allowed_models;
    assert.equal(listed.includes(PREMIUM_ANSWER_MODEL), PREMIUM_PLAN_IDS.has(plan.id), `${plan.id} premium`);
    const restricted = PLAN_ANSWER_MODELS[plan.id];
    if (restricted) assert.deepEqual([...restricted].sort(), [...listed].sort(), `${plan.id} models`);
    else assert.deepEqual(listed.filter((m) => m !== PREMIUM_ANSWER_MODEL).sort(),
      [PRIMARY_ANSWER_MODEL, ...SELECTABLE, FALLBACK_ANSWER_MODEL].filter((m) => m !== PREMIUM_ANSWER_MODEL).sort(), `${plan.id} models`);
  }
}

function testReasoningIsOffUnlessTheEndpointRequiresIt() {
  for (const model of [PRIMARY_ANSWER_MODEL, FALLBACK_ANSWER_MODEL, "anthropic/claude-haiku-5.5", "deepseek/deepseek-v4.1-flash"]) {
    assert.deepEqual(reasoningParameter(model), { enabled: false, exclude: true });
  }
  assert.equal(outputTokenLimit(PRIMARY_ANSWER_MODEL, 48), 48);
  // Haiku overruns short budgets mid-sentence without headroom.
  assert.equal(outputTokenLimit("anthropic/claude-haiku-5.5", 48), 256);
  // Both refuse `enabled: false` with HTTP 400 (probed 2026-10-27).
  for (const model of ["z-ai/glm-5.3-flash", PREMIUM_ANSWER_MODEL]) {
    assert.deepEqual(reasoningParameter(model), { effort: "low", exclude: true });
    assert.equal(outputTokenLimit(model, 48), 1024);
    assert.equal(outputTokenLimit(model, 1500), 1500);
  }
}

function testEveryModelHasAPriceCeiling() {
  for (const [model, spec] of Object.entries(ANSWER_MODEL_SPECS)) {
    assert.ok(spec.maxPrice.prompt > 0 && spec.maxPrice.completion > 0, model);
    // A cheap model with a premium-sized ceiling would reserve (and could be
    // routed to an endpoint) far above what it should cost.
    if (!spec.premium) assert.ok(spec.maxPrice.completion <= 0.70, model);
  }
}

testCurrentClientsPassThrough();
testOlderClientsAreServedByTheCurrentModels();
testNonAnswerRoutesAreUntouched();
testScreensAreReadByHaikuUnlessSonnetIsChosen();
testPremiumModelsNeedThePremiumPlan();
testFreeIsLimitedToLunaAndTheFallback();
await testPlanModelListsMatchTheSharedCatalogue();
testEveryModelHasAPriceCeiling();
testReasoningIsOffUnlessTheEndpointRequiresIt();
console.log("answer model routing tests passed");
