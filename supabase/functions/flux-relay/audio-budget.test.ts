import { strict as assert } from "node:assert";
import { AudioBudget } from "./audio-budget.ts";

Deno.test("PCM duration prevents accelerated frames and repeated burst allowances", () => {
  const budget = new AudioBudget(0);
  for (let i = 0; i < 4; i++) assert.equal(budget.accept(16_000, 0), true);
  assert.equal(budget.accept(2, 0), false);
  assert.equal(budget.accept(32_000, 1000), true);
  assert.equal(budget.accept(2, 1000), false);
});
Deno.test("real-time PCM, pre-roll and lease renewal remain admitted", () => {
  const budget = new AudioBudget(0);
  assert.equal(budget.accept(48_000, 0), true); // native 1.5s pre-roll
  budget.forwarded(48_000);
  for (let i = 1; i <= 100; i++) {
    assert.equal(budget.accept(32_000, i * 1000), true);
    budget.forwarded(32_000);
  }
  assert.equal(budget.audioSeconds, 101.5);
  assert.equal(budget.accept(1, 110_000), false);
  assert.equal(budget.accept(32_000 * 30, 200_000), false);
});
Deno.test("pre-roll buffered during a slow handshake is admitted when counted from request start", () => {
  const requestStart = 0;
  const leaseCreated = 4_100; // auth + free-tier + lease took 4.1s in production
  // Client captured audio the whole time and flushes ~5s at once on connect.
  const fromRequest = new AudioBudget(requestStart);
  assert.equal(fromRequest.accept(160_000, leaseCreated), true);
  // Counting from lease creation (the old behaviour) rejected the same burst.
  const fromLease = new AudioBudget(leaseCreated);
  assert.equal(fromLease.accept(160_000, leaseCreated), false);
});
