import { strict as assert } from "node:assert";
import { annotateResponseWithBudget } from "./response-budget.ts";

const generation = annotateResponseWithBudget(
  new Response("answer", { status: 200 }),
  { burstRemaining: 7.25, shedBackground: true },
);
assert.equal(generation.status, 200);
assert.equal(generation.headers.get("x-budget-remaining"), "7.3");
assert.equal(generation.headers.get("x-shed-background"), "1");
assert.equal(await generation.text(), "answer");

const transcription = annotateResponseWithBudget(
  new Response("transcript", { status: 200 }),
  null,
);
assert.equal(transcription.status, 200);
assert.equal(transcription.headers.get("x-budget-remaining"), null);
assert.equal(await transcription.text(), "transcript");

console.log("response budget annotation tests passed");
