import { assert, assertEquals } from "jsr:@std/assert";
import {
  buildJevDecisionRequest,
  DECISION_ATTEMPTS,
  DECISION_FALLBACK_MODEL,
  DECISION_PRIMARY_MODEL,
  decideWithFallback,
  JEV_DECISION_MODEL,
  type DecisionSend,
  type LiveTurnDecisionPayload,
} from "./live-turn-decision.ts";
import { calculateReservationCredits, creditsForTokens } from "./credit-pricing.ts";

const turn: LiveTurnDecisionPayload = {
  text: "How would you scale the database?",
  phase: "final",
  local_intent: "question",
  local_category: "technical",
};

const good = (route = "answer") => ({
  ok: true,
  status: 200,
  text: JSON.stringify({
    answers: { route: { type: "choice", choice: route, confidence: 0.9 }, category: { type: "choice", choice: "technical", confidence: 0.8 } },
    usage: { input_tokens: 700 },
  }),
});
const failed = (status: number) => ({ ok: false, status, text: JSON.stringify({ error: { message: "busy" } }) });

function recorder(...replies: Array<ReturnType<typeof good> | Error>) {
  const calls: { model: unknown; deadlineMs: number }[] = [];
  const send: DecisionSend = (request, deadlineMs) => {
    calls.push({ model: request.model, deadlineMs });
    const reply = replies[calls.length - 1];
    if (reply instanceof Error) return Promise.reject(reply);
    return Promise.resolve(reply);
  };
  return { send, calls };
}

Deno.test("Mammoth decides first and Jev is the backup", () => {
  assertEquals(DECISION_PRIMARY_MODEL, "baseten/mammoth-1");
  assertEquals(DECISION_FALLBACK_MODEL, JEV_DECISION_MODEL);
  assertEquals(DECISION_ATTEMPTS.map((a) => a.model), [DECISION_PRIMARY_MODEL, DECISION_FALLBACK_MODEL]);
});

Deno.test("a healthy primary answers alone, with the same request Jev gets", async () => {
  const { send, calls } = recorder(good("wait"));
  const out = await decideWithFallback(turn, send);
  assert(out.ok);
  assertEquals(out.model, DECISION_PRIMARY_MODEL);
  assertEquals(out.normalized.body.route, "wait");
  assertEquals(calls.map((c) => c.model), [DECISION_PRIMARY_MODEL]);
});

Deno.test("a busy primary (429) falls back to Jev", async () => {
  const { send, calls } = recorder(failed(429), good());
  const out = await decideWithFallback(turn, send);
  assert(out.ok);
  assertEquals(out.model, JEV_DECISION_MODEL);
  assertEquals(calls.map((c) => c.model), [DECISION_PRIMARY_MODEL, JEV_DECISION_MODEL]);
});

Deno.test("a primary that times out falls back to Jev", async () => {
  const { send } = recorder(new DOMException("deadline", "TimeoutError"), good());
  const out = await decideWithFallback(turn, send);
  assert(out.ok);
  assertEquals(out.model, JEV_DECISION_MODEL);
});

Deno.test("a primary reply the app cannot use falls back to Jev", async () => {
  const noConfidence = { ok: true, status: 200, text: JSON.stringify({ answers: { route: { type: "choice", choice: "answer" }, category: { type: "choice", choice: "technical" } } }) };
  const { send } = recorder(noConfidence, good());
  const out = await decideWithFallback(turn, send);
  assert(out.ok);
  assertEquals(out.model, JEV_DECISION_MODEL);
});

Deno.test("when both fail the last provider status is returned, never thrown", async () => {
  const { send } = recorder(failed(429), failed(503));
  const out = await decideWithFallback(turn, send);
  assert(!out.ok);
  assertEquals(out.status, 503);
});

Deno.test("both attempts together fit inside the app's 4.5s warm wait", () => {
  const total = DECISION_ATTEMPTS.reduce((sum, a) => sum + a.deadlineMs, 0);
  assert(total <= 4_300, `attempts take ${total}ms`);
  // The primary's measured worst case was 2.4s; it must not be cut off earlier.
  assert(DECISION_ATTEMPTS[0].deadlineMs >= 2_400);
});

Deno.test("the request names the model it is sent to", () => {
  assertEquals(buildJevDecisionRequest(turn).model, JEV_DECISION_MODEL);
  assertEquals(buildJevDecisionRequest(turn, DECISION_PRIMARY_MODEL).model, DECISION_PRIMARY_MODEL);
});

Deno.test("Mammoth is priced at its own $0.10/M and holds at least what Jev would", () => {
  assertEquals(creditsForTokens(DECISION_PRIMARY_MODEL, 1_000_000, 0) > creditsForTokens(JEV_DECISION_MODEL, 1_000_000, 0), true);
  const held = calculateReservationCredits("openrouter_decision", DECISION_PRIMARY_MODEL, null, turn);
  assert(held >= calculateReservationCredits("openrouter_decision", JEV_DECISION_MODEL, null, turn));
});
