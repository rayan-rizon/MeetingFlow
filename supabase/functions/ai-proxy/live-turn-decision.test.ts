import { strict as assert } from "node:assert";
import {
  buildJevDecisionRequest,
  JEV_DECISION_MODEL,
  normalizeJevDecisionResponse,
  validateLiveTurnDecisionPayload,
} from "./live-turn-decision.ts";

const partial = {
  text: "Can you explain how the cache invalidation strategy",
  phase: "partial" as const,
  local_intent: "question",
  local_category: "technical",
};

assert.equal(validateLiveTurnDecisionPayload(partial), null);
assert.match(validateLiveTurnDecisionPayload({ ...partial, text: "" }) ?? "", /required/);
assert.match(validateLiveTurnDecisionPayload({ ...partial, phase: "maybe" }) ?? "", /phase/);
assert.match(validateLiveTurnDecisionPayload({ ...partial, local_intent: "invented" }) ?? "", /intent/);

const request = buildJevDecisionRequest(partial) as any;
assert.equal(request.model, JEV_DECISION_MODEL);
assert.equal(request.state.transcript, partial.text);
assert.equal(request.questions.route.type, "choice");
assert.deepEqual(Object.keys(request.questions.route.criteria), ["wait", "ignore", "brief", "answer"]);
// The alpha Decisions endpoint currently accepts only its documented
// model/state/questions schema. Provider-routing controls belong to the chat
// endpoint and make Decisions reject an otherwise valid request with HTTP 400.
assert.equal(request.provider, undefined);
assert.equal(JSON.stringify(request).includes("API_KEY"), false);

const normalized = normalizeJevDecisionResponse({
  model: "typesafe/jev-1.13-20260917",
  answers: {
    route: {
      type: "choice",
      choice: "wait",
      probabilities: { wait: 0.91, ignore: 0.04, brief: 0.01, answer: 0.04 },
    },
    category: {
      type: "choice",
      choice: "technical",
      confidence: 0.82,
      probabilities: { technical: 0.82, unknown: 0.18 },
    },
  },
  usage: { input_tokens: 476, output_tokens: 20 },
});
assert.equal(normalized.body.route, "wait");
assert.equal(normalized.body.confidence, 0.91);
assert.equal(normalized.body.category, "technical");
assert.equal(normalized.body.category_confidence, 0.82);
assert.equal(normalized.tokensIn, 476);
assert.equal(normalized.tokensOut, 20);

assert.throws(() => normalizeJevDecisionResponse({
  answers: {
    route: { type: "choice", choice: "speak", confidence: 0.9 },
    category: { type: "choice", choice: "unknown", confidence: 0.9 },
  },
}));

assert.throws(() => normalizeJevDecisionResponse({
  answers: {
    route: { type: "choice", choice: "answer", confidence: 0.9 },
    category: { type: "choice", choice: "invented", confidence: 0.9 },
  },
}));

console.log("live turn decision tests passed");
