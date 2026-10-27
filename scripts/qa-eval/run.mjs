#!/usr/bin/env node
// Versioned, budgeted English evaluations. See README for smoke/release/replay.
import { execFileSync } from "node:child_process";
import { mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { callModel } from "./lib/providers.mjs";
import { evaluateOne } from "./lib/evaluate.mjs";
import { EvaluationBudget } from "./lib/budget.mjs";
import { provenance } from "./lib/provenance.mjs";
import { renderMarkdown, summarize } from "./lib/report.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const REPO = resolve(HERE, "../..");
const BIN = join(REPO, "shared/target/debug/qa-prompt");
import { parseArgs } from "./lib/cli.mjs";
import { loadScenarios } from "./lib/scenarios.mjs";
export { parseArgs, loadScenarios };

function resolveModel(spec, registry) {
  if (registry[spec] && !spec.startsWith("$")) return { key: spec, ...registry[spec] };
  const colon = spec.indexOf(":");
  if (colon > 0 && colon < spec.length - 1) return { key: spec, provider: spec.slice(0, colon), model: spec.slice(colon + 1) };
  throw new Error(`Unknown model: ${spec}`);
}

function qa(command, payload) {
  return JSON.parse(execFileSync(BIN, [command], { input: JSON.stringify(payload), encoding: "utf8", maxBuffer: 64 * 1024 * 1024 }));
}

async function runQueue(items, concurrency, evaluate) {
  const results = new Array(items.length);
  let cursor = 0;
  await Promise.all(Array.from({ length: Math.min(concurrency, items.length) }, async () => {
    while (cursor < items.length) {
      const index = cursor++;
      results[index] = await evaluate(items[index]);
      process.stderr.write(`${results[index].status} ${results[index].id}\n`);
    }
  }));
  return results;
}

export async function main(argv = process.argv.slice(2)) {
  const args = parseArgs(argv);
  const registry = JSON.parse(readFileSync(join(HERE, "models.json"), "utf8"));
  const replay = args.replay ? JSON.parse(readFileSync(args.replay, "utf8")) : null;
  if (replay && (replay.meta?.schemaVersion !== 2 || !replay.results?.length || replay.results.some((r) => !r.evaluationInput || typeof r.rawAnswer !== "string"))) {
    throw new Error("Replay requires a complete v2 report with saved evaluation inputs/raw answers; legacy inputs cannot be assumed current");
  }
  const model = replay ? replay.meta.modelConfig : resolveModel(args.model ?? "gpt-6-luna", registry);
  const judgeModel = args.judge ? resolveModel(args.judge, registry) : null;
  if (judgeModel && judgeModel.model === model.model) throw new Error("Use a different model for the judge");
  // Cargo's incremental build is cheap and prevents silently reusing stale prompts.
  execFileSync("cargo", ["build", "--locked", "-p", "meeting-flow-core", "--bin", "qa-prompt"], { cwd: join(REPO, "shared"), stdio: "inherit" });
  const built = replay ? replay.results.map((r) => r.evaluationInput) : qa("build", loadScenarios(args));
  if (args.dry) {
    for (const b of built) process.stdout.write(`${b.id} ${b.title}\n${b.user}\n`);
    return;
  }
  const queue = replay ? built : Array.from({ length: args.repeat }, (_, pass) => built.map((b) => ({ ...b, id: args.repeat > 1 ? `${b.id}#${pass + 1}` : b.id }))).flat();
  const budget = new EvaluationBudget({ maxRequests: args["max-requests"], maxTokens: args["max-tokens"], maxCostUSD: args["max-cost-usd"] ?? null });
  const call = async (request) => {
    try { budget.reserve(request); }
    catch (error) { throw Object.assign(error, { costUSD: 0, tokensIn: 0, tokensOut: 0 }); }
    return callModel(request, { retries: 0 });
  };
  const startedAt = new Date().toISOString();
  let replayIndex = 0;
  const results = await runQueue(queue, args.concurrency, (b) => {
    const saved = replay ? replay.results[replayIndex++] : null;
    return evaluateOne({ built: b, model, judgeModel, call,
      sanitize: (text, scenario) => args["no-sanitize"] ? text : qa("sanitize", { texts: [text], scenarios: [scenario] }).texts[0],
      saved: saved ? { text: saved.rawAnswer, finishReason: saved.finishReason, servedBy: saved.servedBy } : null,
      mechanicalOnly: Boolean(args["mechanical-only"] || replay) });
  });
  const meta = { schemaVersion: 2, runId: startedAt.replace(/[:.]/g, "-"), startedAt,
    modelLabel: model.label ?? model.model, provider: model.provider, model: model.model, modelConfig: model,
    judgeLabel: judgeModel?.label ?? judgeModel?.model ?? null, judgeConfig: judgeModel,
    tier: args.tier, suites: args.suites, repeat: replay ? 0 : args.repeat,
    mode: replay ? "replay-mechanical-only" : args["mechanical-only"] ? "mechanical-only" : "quality",
    replaySource: args.replay ?? null, sourceProvenance: replay?.meta.provenance ?? null,
    provenance: provenance(REPO, built, model, judgeModel), budget: budget.snapshot() };
  const summary = summarize(results);
  mkdirSync(args.out, { recursive: true });
  const stem = join(args.out, `${model.key.replace(/[^\w.-]/g, "_")}-${meta.runId}`);
  writeFileSync(`${stem}.json`, JSON.stringify({ meta, summary, results }, null, 2));
  const markdown = renderMarkdown({ meta, summary, results });
  writeFileSync(`${stem}.md`, markdown);
  process.stdout.write(`${markdown}\n`);
  process.stderr.write(`Wrote ${stem}.json\n`);
  process.exitCode = summary.errors || summary.unverified ? 2 : summary.passed === summary.total ? 0 : 1;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) main().catch((error) => {
  process.stderr.write(`qa-eval: ${error.message}\n`); process.exitCode = 2;
});
