#!/usr/bin/env node
//
// Meeting Flow — model-agnostic QA harness.
//
//   node scripts/qa-eval/run.mjs --model deepseek-v4-flash
//   node scripts/qa-eval/run.mjs --model mock --suites contextual-memory
//   node scripts/qa-eval/run.mjs --model gemini-2.5-flash --judge deepseek-v4-flash
//   node scripts/qa-eval/run.mjs --model openrouter:qwen/qwen3-max --repeat 3
//
// The prompts are not written here. They are built by the `qa-prompt` binary in
// the shared Rust core, which drives the same ContextManager the app drives —
// so a QA pass grades the model on the exact bytes production sends it.
//
// Flags:
//   --model <key|provider:slug>  model under test (default: gpt-6-luna)
//   --judge <key|provider:slug>  optional LLM judge for the subjective dimensions
//   --suites <a,b|all>           suite file basenames (default: all)
//   --only <id,id>               run specific scenario ids
//   --repeat <n>                 run each scenario n times (variance check)
//   --concurrency <n>            parallel requests (default 4)
//   --out <dir>                  report directory (default scripts/qa-eval/reports)
//   --dry                        build prompts, skip the model, print the prompts
//   --no-sanitize                skip the app's output sanitizer before grading

import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

import { callModel } from "./lib/providers.mjs";
import { gradeAnswer } from "./lib/graders.mjs";
import { judgeAnswer } from "./lib/judge.mjs";
import { renderMarkdown, summarize } from "./lib/report.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const REPO = resolve(HERE, "../..");
const SUITE_DIR = join(HERE, "suites");
const QA_PROMPT_BIN = join(REPO, "shared/target/debug/qa-prompt");

// ─────────────────────────────────────────────
// Args
// ─────────────────────────────────────────────

function parseArgs(argv) {
  const args = { concurrency: 4, repeat: 1, suites: "all", out: join(HERE, "reports") };
  for (let i = 0; i < argv.length; i += 1) {
    const token = argv[i];
    if (!token.startsWith("--")) continue;
    const name = token.slice(2);
    if (name === "dry" || name === "no-sanitize") {
      args[name] = true;
      continue;
    }
    args[name] = argv[++i];
  }
  args.concurrency = Number(args.concurrency) || 4;
  args.repeat = Number(args.repeat) || 1;
  return args;
}

function resolveModel(spec, registry) {
  if (!spec) return null;
  if (registry[spec]) return { key: spec, ...registry[spec] };
  if (spec.includes(":")) {
    const [provider, ...rest] = spec.split(":");
    const model = rest.join(":");
    return { key: spec, label: `${provider}:${model}`, provider, model };
  }
  throw new Error(
    `Unknown model '${spec}'. Registered: ${Object.keys(registry)
      .filter((k) => !k.startsWith("$"))
      .join(", ")}. Or pass provider:slug, e.g. openrouter:deepseek/deepseek-v4-flash-0731.`,
  );
}

// ─────────────────────────────────────────────
// Prompt seam (Rust core)
// ─────────────────────────────────────────────

function ensureBinary() {
  if (existsSync(QA_PROMPT_BIN)) return;
  process.stderr.write("Building qa-prompt (shared Rust core)…\n");
  execFileSync("cargo", ["build", "-p", "meeting-flow-core", "--bin", "qa-prompt"], {
    cwd: join(REPO, "shared"),
    stdio: "inherit",
  });
}

function runQaPrompt(subcommand, payload) {
  const stdout = execFileSync(QA_PROMPT_BIN, [subcommand], {
    input: JSON.stringify(payload),
    maxBuffer: 64 * 1024 * 1024,
    encoding: "utf8",
  });
  return JSON.parse(stdout);
}

function loadScenarios(args) {
  const files = readdirSync(SUITE_DIR).filter((f) => f.endsWith(".json"));
  const wanted =
    args.suites === "all"
      ? files
      : args.suites.split(",").map((s) => (s.endsWith(".json") ? s : `${s}.json`));
  const missing = wanted.filter((f) => !files.includes(f));
  if (missing.length) throw new Error(`No such suite(s): ${missing.join(", ")}`);

  let scenarios = wanted.flatMap((file) =>
    JSON.parse(readFileSync(join(SUITE_DIR, file), "utf8")),
  );
  if (args.only) {
    const ids = new Set(args.only.split(","));
    scenarios = scenarios.filter((s) => ids.has(s.id));
    if (!scenarios.length) throw new Error(`--only matched no scenarios`);
  }
  return scenarios;
}

/**
 * The ground truth a grader may treat as "was actually said": everything in the
 * user prompt except the CURRENT RESPONSE MODE block, whose own numbers (word
 * and sentence targets) are instructions, not meeting facts.
 */
function groundingText(built) {
  const body = built.user.startsWith("CURRENT RESPONSE MODE:")
    ? built.user.slice(built.user.indexOf("\n\n"))
    : built.user;
  return [body, profileContext(built), ...built.history_after.map((t) => `${t.speaker}: ${t.text}`)].join("\n");
}

/**
 * The CV / job description / personal context exactly as the model received it
 * (after the core's clamping). Facts from here are legitimately grounded; the
 * rest of the system prompt is instructions whose numbers are not.
 */
const PROFILE_SECTION_MARKERS = ["\n\nROLE CONTEXT", "\n\nYOUR BACKGROUND", "\n\nADDITIONAL CONTEXT"];
function profileContext(built) {
  const starts = PROFILE_SECTION_MARKERS.map((m) => built.system.indexOf(m)).filter((i) => i >= 0);
  return starts.length ? built.system.slice(Math.min(...starts)).trim() : "";
}

// ─────────────────────────────────────────────
// Execution
// ─────────────────────────────────────────────

async function mapWithConcurrency(items, limit, worker) {
  const results = new Array(items.length);
  let cursor = 0;
  const runners = Array.from({ length: Math.min(limit, items.length) }, async () => {
    while (cursor < items.length) {
      const index = cursor++;
      results[index] = await worker(items[index], index);
    }
  });
  await Promise.all(runners);
  return results;
}

async function runOne({ built, model, args, judgeModel }) {
  const base = {
    id: built.id,
    criterion: built.criterion,
    title: built.title,
    spokenText: built.turn_classified.text,
    band: built.policy.band,
  };

  let result;
  try {
    result = await callModel({
      provider: model.provider,
      model: model.model,
      system: built.system,
      user: built.user,
      policy: built.policy,
      // Every registry key except the routing fields is passed straight to the
      // adapter, so a new model's quirk is a models.json edit, never a code one.
      options: (({ label, provider, model: _slug, notes, key, ...rest }) => rest)(model),
    });
  } catch (error) {
    return { ...base, passed: false, error: error.message, failureSummary: [error.message] };
  }

  // Grade what the user would actually see, i.e. after the app's sanitizer.
  const answer = args["no-sanitize"]
    ? result.text
    : runQaPrompt("sanitize", { texts: [result.text], scenarios: [built.scenario] }).texts[0];

  const graded = gradeAnswer({
    answer,
    expect: built.expect ?? {},
    policy: built.policy,
    grounding: groundingText(built) + "\n" + (built.expect?.grounding_extra ?? ""),
  });

  let judge = null;
  if (judgeModel) {
    judge = await judgeAnswer({
      judgeModel,
      scenario: built,
      answer,
      transcript: built.history_after.map((t) => `${t.speaker}: ${t.text}`).join("\n"),
      extra: built.judge?.expectation,
      profile: profileContext(built),
    });
    if (judge?.verdict === "fail" && built.judge?.enforce !== false) {
      graded.passed = false;
      graded.failureSummary.push(`judge: ${judge.why ?? "failed"}`);
    }
  }

  return {
    ...base,
    passed: graded.passed,
    answer,
    rawAnswer: result.text,
    wordCount: answer.trim().split(/\s+/).filter(Boolean).length,
    latencyMs: result.latencyMs,
    tokensIn: result.tokensIn,
    tokensOut: result.tokensOut,
    costUSD: result.costUSD ?? null,
    judgeCostUSD: judge?.costUSD ?? null,
    servedBy: result.servedBy ?? null,
    finishReason: result.finishReason,
    checks: graded.checks,
    failureSummary: graded.failureSummary,
    softNotes: graded.checks.filter((c) => !c.ok && c.severity === "soft").map((c) => `${c.name}: ${c.detail}`),
    judge,
  };
}

// ─────────────────────────────────────────────
// Main
// ─────────────────────────────────────────────

async function main() {
  const args = parseArgs(process.argv.slice(2));
  const registry = JSON.parse(readFileSync(join(HERE, "models.json"), "utf8"));
  const model = resolveModel(args.model ?? "gpt-6-luna", registry);
  const judgeModel = args.judge ? resolveModel(args.judge, registry) : null;

  ensureBinary();
  const scenarios = loadScenarios(args);
  const built = runQaPrompt("build", scenarios);
  process.stderr.write(
    `Built ${built.length} prompts from ${scenarios.length} scenarios via the shared core.\n`,
  );

  if (args.dry) {
    for (const b of built) {
      process.stdout.write(
        `\n${"═".repeat(72)}\n${b.id} — ${b.title}\nband=${b.policy.band} words=${b.policy.min_words}-${b.policy.max_words} tokens=${b.policy.max_output_tokens}\n${"─".repeat(72)}\n${b.user}\n`,
      );
    }
    return;
  }

  const queue = [];
  for (let pass = 0; pass < args.repeat; pass += 1) {
    for (const b of built) queue.push({ ...b, id: args.repeat > 1 ? `${b.id}#${pass + 1}` : b.id });
  }

  const startedAt = new Date().toISOString();
  process.stderr.write(`Running ${queue.length} calls against ${model.label ?? model.model}…\n`);
  let done = 0;
  const results = await mapWithConcurrency(queue, args.concurrency, async (b) => {
    const r = await runOne({ built: b, model, args, judgeModel });
    done += 1;
    process.stderr.write(
      `  [${done}/${queue.length}] ${r.passed ? "pass" : "FAIL"}  ${r.id}${r.error ? ` (${r.error})` : ""}\n`,
    );
    return r;
  });

  const summary = summarize(results);
  const runId = startedAt.replace(/[:.]/g, "-");
  const meta = {
    runId,
    startedAt,
    modelLabel: model.label ?? model.model,
    provider: model.provider,
    model: model.model,
    judgeLabel: judgeModel ? (judgeModel.label ?? judgeModel.model) : null,
    suites: args.suites,
    repeat: args.repeat,
  };

  mkdirSync(args.out, { recursive: true });
  const stem = join(args.out, `${model.key.replace(/[^\w.-]/g, "_")}-${runId}`);
  writeFileSync(`${stem}.json`, JSON.stringify({ meta, summary, results }, null, 2));
  const markdown = renderMarkdown({ meta, summary, results });
  writeFileSync(`${stem}.md`, markdown);

  process.stdout.write(`\n${markdown}\n`);
  process.stderr.write(`\nWrote ${stem}.md and ${stem}.json\n`);
  process.exitCode = summary.passed === summary.total ? 0 : 1;
}

main().catch((error) => {
  process.stderr.write(`\nqa-eval: ${error.message}\n`);
  process.exitCode = 2;
});
