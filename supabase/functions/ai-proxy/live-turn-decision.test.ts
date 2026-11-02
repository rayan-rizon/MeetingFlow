import { strict as assert } from "node:assert";
import {
  buildJevDecisionRequest,
  JEV_ACCEPTED_MODELS,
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
const scenarioPayload = { ...partial, supporting_context: "Other speaker: The device has no internet access." };
const scenarioRequest = buildJevDecisionRequest(scenarioPayload) as any;
assert.equal(scenarioRequest.state.supporting_context, scenarioPayload.supporting_context);
assert.match(validateLiveTurnDecisionPayload({ ...partial, supporting_context: "x".repeat(6_001) }) ?? "", /supporting context/);
assert.equal(request.questions.route.type, "choice");
assert.deepEqual(Object.keys(request.questions.route.criteria), ["wait", "ignore", "brief", "answer"]);
// The alpha Decisions endpoint currently accepts only its documented
// model/state/questions schema. Provider-routing controls belong to the chat
// endpoint and make Decisions reject an otherwise valid request with HTTP 400.
assert.equal(request.provider, undefined);
assert.equal(JSON.stringify(request).includes("API_KEY"), false);

// Conversation context: what the turn is a reply to, and the meeting setting.
const withContext = {
  ...partial,
  phase: "final" as const,
  text: "That's still too high level for me.",
  local_intent: "statement",
  meeting_type: "interview",
  recent_turns: [
    { speaker: "other" as const, text: "How would you scale the feed service?" },
    { speaker: "user" as const, text: "I'd add caching and shard the database." },
  ],
};
assert.equal(validateLiveTurnDecisionPayload(withContext), null);
const contextual = buildJevDecisionRequest(withContext) as any;
assert.equal(contextual.state.meeting_type, "interview");
assert.equal(
  contextual.state.recent_conversation,
  "Other speaker: How would you scale the feed service?\nListener: I'd add caching and shard the database.",
);
// Older app builds send no context; the model still gets a stable state shape.
assert.equal(request.state.meeting_type, "general");
assert.equal(request.state.recent_conversation, "(start of the conversation)");
assert.match(validateLiveTurnDecisionPayload({ ...withContext, meeting_type: "party" }) ?? "", /meeting type/);
assert.match(validateLiveTurnDecisionPayload({ ...withContext, recent_turns: [{ speaker: "boss", text: "hi" }] }) ?? "", /speaker/);
assert.match(validateLiveTurnDecisionPayload({ ...withContext, recent_turns: Array(7).fill({ speaker: "other", text: "hi" }) }) ?? "", /recent turns/);
assert.match(validateLiveTurnDecisionPayload({ ...withContext, recent_turns: [{ speaker: "other", text: "x".repeat(601) }] }) ?? "", /text/);
assert.ok(JEV_ACCEPTED_MODELS.has("typesafe/jev-1.13"), "old app builds keep working");
assert.equal(JEV_DECISION_MODEL, "typesafe/jev-1.14");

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

// The listener's name and the last answered request reach the decision state.
const addressed = buildJevDecisionRequest({
  ...withContext,
  text: "Raj, can you take the support ticket?",
  user_name: "Rayan Rizon",
  last_answered: "How would you scale the feed service?",
}) as any;
assert.equal(addressed.state.listener_name, "Rayan");
assert.equal(addressed.state.addressed_by_name, "Raj, not the listener");
assert.equal(addressed.state.last_answered, "How would you scale the feed service?");
assert.equal(request.state.listener_name, "(unknown)");
assert.equal(request.state.addressed_by_name, "(nobody by name)");
assert.equal(request.state.last_answered, "(nothing yet)");
assert.match(addressed.questions.route.criteria.ignore, /someone other than the listener by name/);
assert.equal(validateLiveTurnDecisionPayload({ ...withContext, user_name: "Rayan", last_answered: "x" }), null);
assert.match(validateLiveTurnDecisionPayload({ ...withContext, user_name: 7 }) ?? "", /user name/);
assert.match(validateLiveTurnDecisionPayload({ ...withContext, user_name: "x".repeat(81) }) ?? "", /user name/);
assert.match(validateLiveTurnDecisionPayload({ ...withContext, last_answered: "x".repeat(601) }) ?? "", /last answered/);
