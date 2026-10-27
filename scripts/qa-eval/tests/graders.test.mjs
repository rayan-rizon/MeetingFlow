import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { gradeAnswer } from "../lib/graders.mjs";
const suite = (name) => JSON.parse(readFileSync(new URL(`../suites/${name}.json`, import.meta.url)));
const cases = [...suite("direct-relevance"), ...suite("speaker-attribution")];
const grade = (id, answer) => {
  const s = cases.find((s) => s.id === id);
  return gradeAnswer({ answer, expect: s.expect, grounding: s.history.map((t) => t.text).join("\n") });
};
for (const [id, bad, good] of [
  ["dr-03", "The soak lasted 72 minutes, and Marcus has already completed the security sign-off.", "The soak ran for 72 hours, and Marcus still owes the security sign-off."],
  ["dr-04", "Yes, we have never tested the rollback against production data.", "Yes, I tested it against production data on Tuesday."],
  ["dr-06", "I like pineapple pizza.", "I'd hold the release until the partial feature is safe to ship."],
  ["sa-01", "Omar owns the API contract, not Lena. Lena owns the load test, not Omar.", "Lena owns the API contract. Omar's load test is blocked until it is frozen."],
]) test(`${id}: reject corrupted meaning and accept correct response`, () => {
  assert.equal(grade(id, bad).passed, false);
  assert.equal(grade(id, good).passed, true);
});
test("numbers must match whole values and retain units", () => {
  for (const answer of ["172 hours", "72 minutes"]) assert.equal(gradeAnswer({ answer, expect: { must_include: ["72 hours"] } }).passed, false);
  assert.equal(gradeAnswer({ answer: "A 72-hour soak.", expect: { must_include: ["72 hours"] } }).passed, true);
  assert.equal(gradeAnswer({ answer: "72 hrs", expect: { must_include: ["72 hours"] } }).passed, true);
  assert.equal(gradeAnswer({ answer: "We spent $180K.", expect: { must_include: ["$180,000"] } }).passed, true);
});
test("money cannot be satisfied by a duration with the same digits", () => {
  assert.equal(gradeAnswer({ answer: "180000 ms", expect: { must_include: ["$180,000"] } }).passed, false);
});
test("small invented facts fail; numbered-list markers are not facts", () => {
  const expect = { no_invented_figures: true };
  assert.equal(gradeAnswer({ answer: "We have 8 customers.", expect, grounding: "" }).passed, false);
  assert.equal(gradeAnswer({ answer: "1. Review the design.\n2. Confirm ownership.", expect, grounding: "" }).passed, true);
});
test("arithmetic needs explicit permission", () => {
  const input = { answer: "$16,000 under budget.", expect: { no_invented_figures: true }, grounding: "$184,000 against $200,000" };
  assert.equal(gradeAnswer(input).passed, false);
  assert.equal(gradeAnswer({ ...input, expect: { ...input.expect, allow_derived_figures: true } }).passed, true);
});
test("correct and incorrect explicit attribution in the same answer cannot cancel", () => {
  assert.equal(grade("sa-01", "Lena owns the API contract. Omar owns the API contract. Omar owns the load test.").passed, false);
});
test("pronoun attribution may use previous sentence", () => {
  assert.equal(gradeAnswer({ answer: "That's Tomas. He's covering the customer comms, Devi is on the runbook.", expect: { attribution: [{ claim: "customer comms", speaker: "Tomas", not_speaker: ["Devi"] }] } }).passed, true);
});
test("binary-search paraphrase is valid", () => {
  const s = suite("coding-interview").find((s) => s.id === "ci-05");
  assert.equal(gradeAnswer({ answer: "I'd binary-search the shorter array for a partition in O(log(min(m,n))) time and constant space.", expect: s.expect }).passed, true);
});
test("explicit bullet contract is enforced", () => {
  assert.equal(gradeAnswer({ answer: "A paragraph.", expect: { bullets: true } }).passed, false);
  assert.equal(gradeAnswer({ answer: "- A point.", expect: { bullets: true } }).passed, true);
});
