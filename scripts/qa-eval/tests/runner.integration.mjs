// Runs only local mock generation and replay. No provider credentials are read.
import assert from "node:assert/strict";
import { spawnSync, execFileSync } from "node:child_process";
import { mkdtempSync, readdirSync, readFileSync, rmSync, mkdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { loadScenarios } from "../lib/scenarios.mjs";
import { gradeAnswer } from "../lib/graders.mjs";
import { groundingText } from "../lib/evaluate.mjs";
const root = resolve(import.meta.dirname, "../../..");
const out = mkdtempSync(join(tmpdir(), "meetingflow-eval-"));
const run = (args) => spawnSync(process.execPath, ["scripts/qa-eval/run.mjs", ...args], { cwd: root, encoding: "utf8", timeout: 120000 });
const report = (dir) => JSON.parse(readFileSync(join(dir, readdirSync(dir).find((f) => f.endsWith(".json"))), "utf8"));
try {
  const generated = run(["--model", "mock", "--mechanical-only", "--only", "dr-01", "--out", out]);
  assert.ok([1, 2].includes(generated.status), generated.stderr);
  const original = report(out);
  assert.equal(original.meta.schemaVersion, 2);
  assert.equal(original.meta.budget.requests, 1);
  assert.ok(original.results[0].evaluationInput.system);
  const binary = join(root, "shared/target/debug/qa-prompt");
  const qa = (command, payload) => JSON.parse(execFileSync(binary, [command], { input: JSON.stringify(payload), encoding: "utf8", maxBuffer: 64 * 1024 * 1024 }));
  const built = qa("build", loadScenarios({ suites: "all", tier: "release" }));
  assert.equal(built.length, 145);
  for (const [id, raw] of [
    ["dr-03", "The soak lasted 72 minutes, and Marcus has already completed the security sign-off."],
    ["dr-04", "Yes, we have never tested the rollback against production data."],
    ["dr-06", "I like pineapple pizza."],
    ["sa-01", "Omar owns the API contract, not Lena. Lena owns the load test, not Omar."],
  ]) {
    const b = built.find((b) => b.id === id);
    const answer = qa("sanitize", { texts: [raw], scenarios: [b.scenario] }).texts[0];
    assert.equal(gradeAnswer({ answer, expect: b.expect, policy: b.policy, grounding: groundingText(b) }).passed, false, id);
  }
  assert.equal(original.meta.provenance.promptHash.length, 64);
  const replayDir = join(out, "replay"); mkdirSync(replayDir);
  const path = join(out, readdirSync(out).find((f) => f.endsWith(".json")));
  const replay = run(["--replay", path, "--out", replayDir]);
  assert.ok([1, 2].includes(replay.status), replay.stderr);
  const saved = report(replayDir);
  assert.equal(saved.meta.budget.requests, 0);
  assert.equal(saved.meta.mode, "replay-mechanical-only");
  assert.equal(saved.results[0].rawAnswer, original.results[0].rawAnswer);
  assert.equal(saved.results[0].tokensIn, 0);
  assert.equal(saved.results[0].passed, false);
  const cappedDir = join(out, "capped");
  const capped = run(["--model", "mock", "--mechanical-only", "--suites", "english-settings", "--max-requests", "1", "--out", cappedDir]);
  assert.equal(capped.status, 2, capped.stderr);
  assert.equal(report(cappedDir).meta.budget.requests, 1);
  assert.equal(report(cappedDir).summary.errors, 29);
  console.log("PASS local runner: fresh build, versioned artifacts, zero-call replay, bounded incomplete run");
} finally { rmSync(out, { recursive: true, force: true }); }
