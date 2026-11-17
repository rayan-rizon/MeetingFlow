// Jev vs general models on the live-turn "route" decision.
//
//   OPENROUTER_API_KEY=... deno run -A scripts/qa-eval/jev-compare.ts [--repeat 2] [model ...]
//
// Jev is called exactly as ai-proxy calls it (alpha decisions endpoint, real
// `buildJevDecisionRequest`). Every other model gets the SAME state and the SAME
// route/category instructions through chat completions and must answer JSON.
// Latency is wall-clock from this machine, so compare models to each other, not
// to the server-side marks in the ai-proxy logs.
import { buildJevDecisionRequest, type LiveTurnDecisionPayload } from "../../supabase/functions/ai-proxy/live-turn-decision.ts";

import { CASES, type Route } from "./jev-cases.ts";

const JEV = "typesafe/jev-1.14";
// Decisions-API models share one request/response contract, so all of them get
// the exact request ai-proxy sends to Jev. Anything else goes through chat.
const DECISION_MODELS = new Set([
  JEV,
  "perplexity/pplx-decider-flash-v1.3:free",
  "google/gemini-decision-1",
  "nace-ai/drex-max",
  "baseten/mammoth-1",
  "liquid/d1-ultra",
  "openai/gpt-6-luna-decisions",
]);
// Default run: Jev as the baseline beside the newest candidates. Pass model ids
// as arguments to run any other set.
const DEFAULT_MODELS = [JEV, "baseten/mammoth-1", "openai/gpt-6-luna-decisions"];
const isDecision = (m: string) => DECISION_MODELS.has(m) || /decid(er|ion)|typesafe\/jev/.test(m);
const inputPrice = new Map<string, number>(); // USD per input token, from OpenRouter

const key = Deno.env.get("OPENROUTER_API_KEY");
if (!key) { console.error("Set OPENROUTER_API_KEY in the environment."); Deno.exit(2); }

const args = Deno.args.slice();
let repeat = 1;
const repIdx = args.indexOf("--repeat");
if (repIdx >= 0) { repeat = Number(args[repIdx + 1]) || 1; args.splice(repIdx, 2); }
const sampleIdx = args.indexOf("--sample");
const sampleOnly = sampleIdx >= 0;
if (sampleOnly) args.splice(sampleIdx, 1);
const models = args.length ? args : DEFAULT_MODELS;

type Result = { route: string | null; ms: number; costUsd: number | null; tokensIn: number; error?: string };

async function callDecision(model: string, payload: LiveTurnDecisionPayload): Promise<Result> {
  const t0 = performance.now();
  const res = await fetch("https://openrouter.ai/api/alpha/decisions", {
    method: "POST",
    headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
    body: JSON.stringify({ ...buildJevDecisionRequest(payload), model }),
  });
  const text = await res.text();
  const ms = performance.now() - t0;
  if (!res.ok) return { route: null, ms, costUsd: null, tokensIn: 0, error: `${res.status} ${text.slice(0, 120)}` };
  try {
    const raw = JSON.parse(text);
    const tokensIn = Number(raw.usage?.input_tokens ?? raw.usage?.inputTokens ?? 0);
    return { route: raw.answers?.route?.choice ?? null, ms, costUsd: tokensIn * (inputPrice.get(model) ?? 0), tokensIn };
  } catch { return { route: null, ms, costUsd: null, tokensIn: 0, error: "unparseable" }; }
}

function chatMessages(payload: LiveTurnDecisionPayload) {
  const req = buildJevDecisionRequest(payload) as {
    state: Record<string, unknown>;
    questions: { route: { instructions: string; criteria: Record<string, string> }; category: { instructions: string; criteria: Record<string, string> } };
  };
  const crit = (o: Record<string, string>) => Object.entries(o).map(([k, v]) => `- ${k}: ${v}`).join("\n");
  const system = `${req.questions.route.instructions}\n\nroute options:\n${crit(req.questions.route.criteria)}\n\n` +
    `${req.questions.category.instructions}\n\ncategory options:\n${crit(req.questions.category.criteria)}\n\n` +
    `Reply with ONLY a JSON object: {"route":"wait|ignore|brief|answer","category":"<one category>"}. No other text.`;
  return [{ role: "system", content: system }, { role: "user", content: JSON.stringify(req.state, null, 1) }];
}

async function callChat(model: string, payload: LiveTurnDecisionPayload): Promise<Result> {
  const send = async (withReasoning: boolean) => {
    const body: Record<string, unknown> = {
      model, messages: chatMessages(payload), max_tokens: 200, temperature: 0, usage: { include: true },
    };
    if (withReasoning) body.reasoning = { effort: "minimal" };
    const t0 = performance.now();
    const res = await fetch("https://openrouter.ai/api/v1/chat/completions", {
      method: "POST", headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
      body: JSON.stringify(body),
    });
    return { res, text: await res.text(), ms: performance.now() - t0 };
  };
  let r = await send(true);
  if (r.res.status === 400) r = await send(false);
  if (!r.res.ok) return { route: null, ms: r.ms, costUsd: null, tokensIn: 0, error: `${r.res.status} ${r.text.slice(0, 120)}` };
  try {
    const raw = JSON.parse(r.text);
    const content: string = raw.choices?.[0]?.message?.content ?? "";
    const m = content.match(/\{[\s\S]*?\}/);
    const route = m ? JSON.parse(m[0]).route ?? null : null;
    return { route, ms: r.ms, costUsd: raw.usage?.cost ?? null, tokensIn: raw.usage?.prompt_tokens ?? 0 };
  } catch { return { route: null, ms: r.ms, costUsd: null, tokensIn: 0, error: "unparseable output" }; }
}

// p99 needs many samples; use --repeat 5 or more for a meaningful tail.
const pct = (xs: number[], p: number) => { const s = [...xs].sort((a, b) => a - b); return s[Math.min(s.length - 1, Math.floor(p * s.length))] ?? 0; };

async function runModel(model: string) {
  const call = (p: LiveTurnDecisionPayload) => isDecision(model) ? callDecision(model, p) : callChat(model, p);
  await call(CASES[0].payload); // warm the connection; not scored
  const rows: { id: string; group: string; expect: Route; r: Result }[] = [];
  for (let i = 0; i < repeat; i++) for (const cs of CASES) rows.push({ id: cs.id, group: cs.group, expect: cs.expect, r: await call(cs.payload) });
  const ok = rows.filter((x) => x.r.route === x.expect).length;
  const failed = rows.filter((x) => x.r.route === null);
  const ms = rows.map((x) => x.r.ms);
  const costs = rows.map((x) => x.r.costUsd).filter((x): x is number => x !== null);
  const tally = (key: (x: typeof rows[number]) => string) => {
    const out: Record<string, string> = {};
    for (const k of new Set(rows.map(key))) {
      const g = rows.filter((x) => key(x) === k);
      out[k] = `${g.filter((x) => x.r.route === x.expect).length}/${g.length}`;
    }
    return out;
  };
  const byRoute = tally((x) => x.expect);
  const byGroup = tally((x) => x.group);
  const missCount = new Map<string, string[]>();
  for (const x of rows.filter((x) => x.r.route !== x.expect)) {
    missCount.set(x.id, [...(missCount.get(x.id) ?? []), x.r.route ?? "ERR"]);
  }
  const misses = [...missCount].map(([id, got]) => `${id}→${[...new Set(got)].join("/")} (${got.length}/${repeat})`);
  // "Costly" mistakes: answering a turn that needed no answer wastes a request;
  // not answering a real question loses it.
  const missedQuestions = rows.filter((x) => x.expect === "answer" && x.r.route !== "answer").length;
  const falseAnswers = rows.filter((x) => x.expect !== "answer" && x.r.route === "answer").length;
  return {
    model, n: rows.length, accuracy: ok / rows.length, byRoute, byGroup, errors: failed.length,
    p50: pct(ms, 0.5), p90: pct(ms, 0.9), p99: pct(ms, 0.99), max: Math.max(...ms),
    costPerCall: costs.length ? costs.reduce((a, b) => a + b, 0) / costs.length : null,
    missedQuestions, falseAnswers, misses, firstError: failed[0]?.r.error,
  };
}

if (sampleOnly) {
  // Prints one raw reply per model and whether ai-proxy could use it as is.
  const { normalizeJevDecisionResponse } = await import("../../supabase/functions/ai-proxy/live-turn-decision.ts");
  for (const m of models.filter(isDecision)) {
    const res = await fetch("https://openrouter.ai/api/alpha/decisions", {
      method: "POST", headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
      body: JSON.stringify({ ...buildJevDecisionRequest(CASES[0].payload), model: m }),
    });
    const text = await res.text();
    let usable = "yes";
    try { normalizeJevDecisionResponse(JSON.parse(text), m); } catch (e) { usable = `NO (${(e as Error).message})`; }
    console.log(`${m}  HTTP ${res.status}  usable by ai-proxy: ${usable}\n${text.slice(0, 600)}\n`);
  }
  Deno.exit(0);
}
for (const m of models.filter(isDecision)) {
  const r = await fetch(`https://openrouter.ai/api/v1/models/${m}/endpoints`);
  const price = r.ok ? Number((await r.json()).data?.endpoints?.[0]?.pricing?.prompt) : NaN;
  if (Number.isFinite(price)) inputPrice.set(m, price);
}
const results = await Promise.all(models.map(runModel));
console.log(`\nJev comparison — ${CASES.length} labeled turns x ${repeat} run(s)\n`);
for (const r of results) {
  console.log(`${r.model}`);
  console.log(`  route accuracy   ${(r.accuracy * 100).toFixed(1)}%  (${Object.entries(r.byRoute).map(([k, v]) => `${k} ${v}`).join(", ")})`);
  console.log(`  missed questions ${r.missedQuestions}   false answers ${r.falseAnswers}   errors ${r.errors}${r.firstError ? ` (${r.firstError})` : ""}`);
  console.log(`  latency          p50 ${r.p50.toFixed(0)}ms  p90 ${r.p90.toFixed(0)}ms  p99 ${r.p99.toFixed(0)}ms  max ${r.max.toFixed(0)}ms`);
  console.log(`  cost per call    ${r.costPerCall === null ? "n/a" : "$" + r.costPerCall.toFixed(6)}`);
  console.log(`  by group         ${Object.entries(r.byGroup).map(([k, v]) => `${k} ${v}`).join(", ")}`);
  if (r.misses.length) console.log(`  misses (${r.misses.length})     ${r.misses.join(", ")}`);
  console.log("");
}
