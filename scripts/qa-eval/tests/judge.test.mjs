import test from "node:test";
import assert from "node:assert/strict";
import { DIMENSIONS, parseJudgeResponse, judgeAnswer } from "../lib/judge.mjs";
const good = () => ({ ...Object.fromEntries(DIMENSIONS.map((d) => [d, 5])), verdict: "pass", why: "Matches the evidence." });
test("reject malformed, missing and out-of-range judging", () => {
  for (const text of ["not JSON", "{}", JSON.stringify({ ...good(), factuality: 6 }), JSON.stringify({ ...good(), settings: null }), JSON.stringify({ ...good(), verdict: "maybe" }), JSON.stringify({ ...good(), why: "" })]) {
    assert.throws(() => parseJudgeResponse(text));
  }
});
test("a low factuality score cannot be averaged into a pass", () => {
  assert.equal(parseJudgeResponse(JSON.stringify({ ...good(), factuality: 1 })).verdict, "fail");
  assert.equal(parseJudgeResponse(JSON.stringify(good())).verdict, "pass");
});
test("judge receives settings, screen evidence and registry provider options", async () => {
  await judgeAnswer({ judgeModel: { provider: "openrouter", model: "judge", apiKeyEnv: "TEST_JUDGE_KEY", minOutputTokens: 1024 },
    scenario: { turn_classified: { text: "Status?" }, system: "English", policy: {}, scenario: { profile: { tone: "formal" }, screen_context: "review pending" } },
    answer: "Pending.", transcript: "", call: async (request) => {
      assert.equal(request.options.apiKeyEnv, "TEST_JUDGE_KEY"); assert.equal(request.options.minOutputTokens, 1024);
      assert.equal(JSON.parse(request.user).screen, "review pending");
      assert.equal(JSON.parse(request.user).settings.tone, "formal");
      return { text: JSON.stringify(good()), finishReason: "stop" };
    } });
});
