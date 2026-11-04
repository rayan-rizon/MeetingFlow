import test from "node:test";
import assert from "node:assert/strict";
import { parseArgs, loadScenarios } from "../run.mjs";
import { SETTINGS, settingsMatrix, pairKeys, englishSettingsScenarios } from "../lib/english-settings.mjs";
test("pairwise settings matrix covers every pair including both toggles", () => {
  const matrix = settingsMatrix(); const pairs = new Set(matrix.flatMap(pairKeys));
  const entries = Object.entries(SETTINGS);
  for (const [a, xs] of entries) for (const [b, ys] of entries.slice(entries.findIndex(([key]) => key === a) + 1)) {
    for (const x of xs) for (const y of ys) assert.ok(pairs.has(JSON.stringify([a, x, b, y])));
  }
  assert.ok(matrix.length <= 40); assert.deepEqual(matrix, settingsMatrix());
});
test("English settings comparisons keep facts and question constant", () => {
  const ss = englishSettingsScenarios();
  assert.equal(new Set(ss.map((s) => s.profile.resume_text)).size, 1);
  assert.equal(new Set(ss.map((s) => s.profile.extra_context)).size, 1);
  assert.equal(new Set(ss.map((s) => s.turn.text)).size, 1);
  assert.ok(ss.every((s) => s.profile.interview_language === "en"));
});
test("smoke covers each current meeting mode; full release includes every suite", () => {
  const smoke = loadScenarios(parseArgs(["--dry"]));
  assert.ok(smoke.length <= 20);
  for (const type of SETTINGS.meeting_type) assert.ok(smoke.some((s) => s.profile.meeting_type === type));
  const release = loadScenarios(parseArgs(["--dry", "--tier", "release"]));
  const ids = new Set(release.map((s) => s.id));
  for (const id of [...smoke.map((s) => s.id), "pf-e01", "ae-01", "ae-02", "ae-07", "ae-09", "ae-10", "ae-12"]) {
    assert.ok(ids.has(id), `Full release omitted ${id}`);
  }
  assert.equal(ids.size, release.length, "Each scenario must be selected once");
});
test("reject silently misspelled IDs, unsafe counts and unjudged/partial releases", () => {
  for (const argv of [["--repeat", "0"], ["--concurrency", "-1"], ["--max-tokens", "NaN"], ["--unknown"], [], ["--tier", "release", "--mechanical-only"], ["--tier", "release", "--judge", "other", "--only", "dr-01"], ["--replay", "x", "--judge", "other"]]) assert.throws(() => parseArgs(argv));
  assert.throws(() => loadScenarios(parseArgs(["--dry", "--only", "dr-01,typo"])));
});

test("settings comparisons place shared facts in an active field in every meeting mode", () => {
  for (const scenario of englishSettingsScenarios()) {
    assert.match(scenario.profile.extra_context, /900 milliseconds to 120 milliseconds/);
  }
});
