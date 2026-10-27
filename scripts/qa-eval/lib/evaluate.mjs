import { gradeAnswer } from "./graders.mjs";
import { judgeAnswer, modelOptions } from "./judge.mjs";

export function profileContext(built) {
  const markers = ["\n\nROLE CONTEXT", "\n\nYOUR BACKGROUND", "\n\nADDITIONAL CONTEXT"];
  const starts = markers.map((m) => built.system.indexOf(m)).filter((i) => i >= 0);
  return starts.length ? built.system.slice(Math.min(...starts)).trim() : "";
}

export function groundingText(built) {
  const body = built.user.startsWith("CURRENT RESPONSE MODE:")
    ? built.user.slice(built.user.indexOf("\n\n")) : built.user;
  return [body, profileContext(built), ...built.history_after.map((t) => `${t.speaker}: ${t.text}`),
    built.expect?.grounding_extra ?? ""].join("\n");
}

export async function evaluateOne({ built, model, judgeModel, call, sanitize, saved, mechanicalOnly = false }) {
  const base = { id: built.id, scenarioId: built.scenario.id, criterion: built.criterion,
    title: built.title, spokenText: built.turn_classified.text, band: built.policy.band,
    evaluationInput: built, attempt: 1, replayed: Boolean(saved) };
  let result;
  try {
    result = saved ?? await call({ provider: model.provider, model: model.model,
      system: built.system, user: built.user, policy: built.policy, options: modelOptions(model) });
  } catch (error) {
    return { ...base, passed: false, status: "error", error: error.message,
      costUSD: error.costUSD ?? null, failureSummary: [error.message] };
  }
  let answer;
  try { answer = sanitize(result.text, built.scenario); }
  catch (error) {
    return { ...base, passed: false, status: "error", error: `sanitizer: ${error.message}`,
      rawAnswer: result.text, costUSD: result.costUSD ?? null, tokensIn: result.tokensIn,
      tokensOut: result.tokensOut, finishReason: result.finishReason,
      failureSummary: [`sanitizer: ${error.message}`] };
  }
  const graded = gradeAnswer({ answer, expect: built.expect ?? {}, policy: built.policy, grounding: groundingText(built) });
  if (["length", "MAX_TOKENS"].includes(result.finishReason)) {
    graded.passed = false; graded.failureSummary.push("provider: output was truncated");
  }
  let judge = null;
  let evaluationError = null;
  const mechanicalPassed = graded.passed;
  // Mechanical failures already invalidate the answer. Do not spend judge tokens
  // on an answer that cannot pass, but judge every apparent mechanical pass.
  if (graded.passed && judgeModel && !mechanicalOnly) {
    try {
      judge = await judgeAnswer({ judgeModel, scenario: built, answer,
        transcript: built.history_after.map((t) => `${t.speaker}: ${t.text}`).join("\n"),
        extra: built.judge?.expectation, profile: profileContext(built), call });
      if (judge.verdict === "fail") {
        graded.passed = false; graded.failureSummary.push(`judge: ${judge.why}`);
      }
    } catch (error) {
      evaluationError = error.message;
      judge = { error: error.message, costUSD: error.costUSD ?? null,
        tokensIn: error.tokensIn ?? null, tokensOut: error.tokensOut ?? null };
      graded.failureSummary.push(`evaluation error: ${error.message}`);
    }
  }
  const semanticComplete = judge !== null && !evaluationError;
  const status = evaluationError ? "error" : !graded.passed ? "fail"
    : semanticComplete ? "pass" : "unverified";
  return { ...base, passed: status === "pass", status, mechanicalPassed,
    ...(evaluationError ? { error: evaluationError } : {}),
    answer, rawAnswer: result.text, wordCount: answer.trim().split(/\s+/).filter(Boolean).length,
    latencyMs: saved ? null : result.latencyMs, tokensIn: saved ? 0 : result.tokensIn,
    tokensOut: saved ? 0 : result.tokensOut, costUSD: saved ? 0 : result.costUSD ?? null,
    judgeCostUSD: judge?.costUSD ?? null, servedBy: result.servedBy ?? null,
    finishReason: result.finishReason, checks: graded.checks, failureSummary: graded.failureSummary,
    softNotes: graded.checks.filter((c) => !c.ok && c.severity === "soft").map((c) => `${c.name}: ${c.detail}`), judge };
}
