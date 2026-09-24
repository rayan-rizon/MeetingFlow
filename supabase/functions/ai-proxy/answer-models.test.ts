import { strict as assert } from "node:assert";
import {
  ANSWER_MODELS,
  FALLBACK_ANSWER_MODEL,
  PRIMARY_ANSWER_MODEL,
  resolveAnswerRoute,
} from "./answer-models.ts";

function testCurrentClientsPassThrough() {
  for (const type of ["openrouter_generate", "openrouter_stream"]) {
    for (const model of [PRIMARY_ANSWER_MODEL, FALLBACK_ANSWER_MODEL]) {
      assert.deepEqual(resolveAnswerRoute(type, model), { requestType: type, model, legacy: false });
    }
  }
  assert.deepEqual(
    resolveAnswerRoute("openrouter_vision", PRIMARY_ANSWER_MODEL),
    { requestType: "openrouter_vision", model: PRIMARY_ANSWER_MODEL, legacy: false },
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
      requestType: "openrouter_vision", model: PRIMARY_ANSWER_MODEL, legacy: true,
    });
  }
  // Vision never runs on the text-only fallback.
  assert.equal(resolveAnswerRoute("openrouter_vision", FALLBACK_ANSWER_MODEL).model, PRIMARY_ANSWER_MODEL);
}

function testNonAnswerRoutesAreUntouched() {
  for (const [type, model] of [
    ["openrouter_stt", "microsoft/mai-transcribe-2"],
    ["openai_stt", "gpt-4o-mini-transcribe"],
    ["openrouter_decision", "typesafe/jev-1.13"],
    ["made_up", "anything"],
  ]) {
    assert.deepEqual(resolveAnswerRoute(type, model), { requestType: type, model, legacy: false });
  }
  assert.equal(ANSWER_MODELS.size, 2);
}

testCurrentClientsPassThrough();
testOlderClientsAreServedByTheCurrentModels();
testNonAnswerRoutesAreUntouched();
console.log("answer model routing tests passed");
