import { strict as assert } from "node:assert";
import { admitAIRequest } from "./admission.ts";

const plan = { allowed: true, is_verified: true, plan_id: "pro", credit_limit: 1000, credits_used: 8, vision_tier: "advanced" };
const budget = { allowed: true, scope: "ok", burst_remaining: 6.5, shed_background: true, retry_after_seconds: 0 };
async function admission(data: unknown, type = "openrouter_stream", error: unknown = null) {
  return await admitAIRequest({ rpc: () => Promise.resolve({ data, error }) }, "verified-user", type, "interactive", null, null, null, {});
}
Deno.test("combined admission preserves plan and budget headroom", async () => {
  const result = await admission({ allowed: true, plan, budget });
  assert.ok(!(result instanceof Response));
  assert.deepEqual(result.budget, { allowed: true, scope: "ok", burstRemaining: 6.5, retryAfterSeconds: 0, shedBackground: true });
});
Deno.test("admission preserves quota, verification, feature and free eligibility refusals", async () => {
  for (const [reason, status] of [["credits", 429], ["verification", 403], ["vision", 403], ["capture_limit", 403], ["insights", 403]] as const) {
    const result = await admission({ allowed: false, plan, reason });
    assert.ok(result instanceof Response); assert.equal(result.status, status);
    if (reason === "credits") assert.equal((await result.json()).code, "credits_exhausted");
  }
  const spent = await admission({ allowed: false, plan: { ...plan, plan_id: "free" }, reason: "capture_limit", capture_limit: 5 });
  assert.ok(spent instanceof Response);
  const body = await spent.json();
  assert.equal(body.upgrade_required, true); assert.equal(body.capture_limit, 5);
  assert.match(body.error, /5 free screen captures/);
  const free = await admission({ allowed: false, plan, reason: "free", free_reason: "duplicate_email" });
  assert.ok(free instanceof Response); assert.equal((await free.json()).reason, "duplicate_email");
});
Deno.test("background shedding keeps retry headers and never requests an upgrade", async () => {
  const result = await admission({ allowed: false, plan, reason: "budget", budget: { ...budget, allowed: false, scope: "background_shed", retry_after_seconds: 3 } });
  assert.ok(result instanceof Response);
  assert.equal(result.status, 429); assert.equal(result.headers.get("Retry-After"), "3");
  assert.equal(result.headers.get("x-shed-background"), "1");
  assert.equal((await result.json()).upgrade_required, false);
});
Deno.test("STT bypasses answer budgets; missing admission and profile failures fail closed", async () => {
  assert.ok(!((await admission({ allowed: true, plan, budget: null }, "openrouter_stt")) instanceof Response));
  for (const data of [null, { allowed: true, plan, budget: null }, { allowed: true, plan: { ...plan, is_verified: false }, budget }]) {
    const result = await admission(data); assert.ok(result instanceof Response); assert.equal(result.status, 503);
  }
  const result = await admission(null, "openrouter_stream", { code: "P0003", message: "profile limit" });
  assert.ok(result instanceof Response); assert.equal(result.status, 403);
});
Deno.test("a suspended account is refused with its own code, not as an upgrade prompt", async () => {
  const result = await admission({ allowed: false, plan, reason: "suspended" });
  assert.ok(result instanceof Response); assert.equal(result.status, 403);
  const body = await result.json();
  assert.equal(body.code, "account_suspended"); assert.equal(body.upgrade_required, undefined);
});
