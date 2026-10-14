import { strict as assert } from "node:assert";
import { AudioBudget, PRE_ROLL_ALLOWANCE_SECONDS } from "./audio-budget.ts";

const SECOND = 32_000;
const allowance = PRE_ROLL_ALLOWANCE_SECONDS;

Deno.test("PCM duration prevents accelerated frames and repeated burst allowances", () => {
  const budget = new AudioBudget(0);
  // The whole allowance is available at once...
  for (let i = 0; i < allowance * 2; i++) assert.equal(budget.accept(SECOND / 2, 0), true);
  // ...and then nothing more until wall time passes.
  assert.equal(budget.accept(2, 0), false);
  assert.equal(budget.accept(SECOND, 1000), true);
  assert.equal(budget.accept(2, 1000), false);
});

Deno.test("real-time PCM, pre-roll and lease renewal remain admitted", () => {
  const budget = new AudioBudget(0);
  assert.equal(budget.accept(48_000, 0), true); // native 1.5s pre-roll
  budget.forwarded(48_000);
  for (let i = 1; i <= 100; i++) {
    assert.equal(budget.accept(SECOND, i * 1000), true);
    budget.forwarded(SECOND);
  }
  assert.equal(budget.audioSeconds, 101.5);
  assert.equal(budget.accept(SECOND * 30, 200_000), false);
});

Deno.test("pre-roll buffered during a slow handshake is admitted when counted from request start", () => {
  const requestStart = 0;
  const leaseCreated = 4_100; // auth + free-tier + lease took 4.1s in production
  // Client captured audio the whole time and flushes ~5s at once on connect.
  const fromRequest = new AudioBudget(requestStart);
  assert.equal(fromRequest.accept(160_000, leaseCreated), true);
  // Counting from lease creation (the old behaviour) rejected the same burst.
  const fromLease = new AudioBudget(leaseCreated, 120, 2);
  assert.equal(fromLease.accept(160_000, leaseCreated), false);
});

Deno.test("a resumed lane's replay plus handshake audio is admitted", () => {
  // 1.5s ring replay + ~2s buffered while the socket handshook, arriving about
  // 0.4s after the relay started counting. The 2s allowance rejected this.
  const burst = (1.5 + 2.0) * SECOND;
  const old = new AudioBudget(0, 120, 2);
  assert.equal(old.accept(burst, 400), false);
  const budget = new AudioBudget(0);
  assert.equal(budget.accept(burst, 400), true);
  assert.ok(budget.acceptedSeconds >= 3.5);
});

Deno.test("the allowance does not let a client sustain faster than real time", () => {
  const budget = new AudioBudget(0);
  assert.equal(budget.accept(allowance * SECOND, 0), true);
  // Ten seconds later only ten more seconds can have been captured.
  assert.equal(budget.accept(10 * SECOND, 10_000), true);
  assert.equal(budget.accept(SECOND, 10_000), false);
});
