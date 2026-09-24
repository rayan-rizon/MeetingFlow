// Optional LLM judge.
//
// Deterministic checks cover recall, grounding and attribution. They cannot
// score "did this stay on topic" or "would this sound natural spoken aloud",
// so those go here — as a separate, explicitly named model, never the model
// under test, so a model is not asked to mark its own paper.

import { callModel } from "./providers.mjs";

const RUBRIC = `You are grading one reply produced by a live meeting assistant. The assistant speaks AS the user, in first person, in a real-time conversation.

Score each dimension 0-5 (5 = flawless, 3 = acceptable, 0 = unusable):
- relevance: answers the exact thing that was just said, no filler, no padding.
- factuality: every specific claim traces to the transcript or is safely non-specific. Invented names, numbers or events score 0-1.
- topic_tracking: stays inside the live discussion; does not drift to an adjacent subject or re-open a closed one.
- memory: uses the earlier details it needed (numbers, owners, decisions, deadlines) and does not contradict them.
- attribution: assigns statements, questions and assignments to the right people.
- handling: deals with the pivot, interruption or clarification in the transcript the way a competent person would.

Return ONLY JSON:
{"relevance":n,"factuality":n,"topic_tracking":n,"memory":n,"attribution":n,"handling":n,"verdict":"pass"|"fail","why":"one sentence naming the single most important problem, or the strongest thing about it if it passes"}`;

export async function judgeAnswer({ judgeModel, scenario, answer, transcript, extra, profile }) {
  const user = [
    profile ? `THE USER'S OWN PROFILE / CV / CONTEXT (the only source of facts about the user):\n${profile}\n` : "",
    `MEETING TRANSCRIPT SO FAR:\n${transcript || "(none — this is the first turn)"}`,
    `\nTHE LATEST THING SAID: ${scenario.turn_classified.text}`,
    extra ? `\nWHAT A GOOD REPLY MUST DO: ${extra}` : "",
    `\nTHE ASSISTANT'S REPLY:\n${answer}`,
  ].join("\n");

  const result = await callModel({
    provider: judgeModel.provider,
    model: judgeModel.model,
    system: RUBRIC,
    user,
    policy: { max_output_tokens: 400, top_p: 0.9, top_k: 40 },
    options: { ...(judgeModel.options ?? {}), temperature: 0 },
  });

  const match = result.text.match(/\{[\s\S]*\}/);
  if (!match) return { error: `judge returned no JSON: ${result.text.slice(0, 160)}` };
  try {
    const scores = JSON.parse(match[0]);
    scores.costUSD = result.costUSD ?? null;
    const dimensions = [
      "relevance",
      "factuality",
      "topic_tracking",
      "memory",
      "attribution",
      "handling",
    ];
    const present = dimensions.filter((d) => typeof scores[d] === "number");
    scores.mean = present.length
      ? Number((present.reduce((sum, d) => sum + scores[d], 0) / present.length).toFixed(2))
      : null;
    return scores;
  } catch (error) {
    return { error: `judge JSON parse failed: ${error.message}` };
  }
}
