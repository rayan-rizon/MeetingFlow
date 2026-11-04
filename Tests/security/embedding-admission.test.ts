import { strict as assert } from "node:assert";
import { setClient } from "./supabase-stub.ts";

for (const key of ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY", "OPENROUTER_API_KEY"]) Deno.env.set(key, "test-only");
let handler: (request: Request) => Promise<Response>;
Deno.serve = ((h: typeof handler) => { handler = h; }) as typeof Deno.serve;
await import("../../supabase/functions/ai-proxy/index.ts");
const user = "11111111-1111-4111-8111-111111111111";
const jwt = [btoa('{"alg":"HS256"}'), btoa(JSON.stringify({ sub: user, role: "authenticated", exp: 4102444800 })), "verified-fixture"].join(".");
let calls: string[];
let admissionArgs: Record<string, unknown>;
function reset(reason?: string, unavailable = false) {
  calls = [];
  setClient({ rpc: async (name: string, args: Record<string, unknown>) => {
    calls.push(name);
    if (name === "admit_ai_request") {
      admissionArgs = args;
      if (unavailable) return { data: null, error: { code: "08006", message: "unavailable" } };
      return { data: { allowed: !reason, reason, free_reason: "duplicate_email",
        plan: { allowed: true, is_verified: true, plan_id: "free", credits_used: 0, credit_limit: 120 },
        budget: { allowed: reason !== "budget", scope: "burst", retry_after_seconds: 2, burst_remaining: 10 } }, error: null };
    }
    if (name === "reserve_ai_usage") return { data: [{ allowed: true, plan_id: "free", credits_used: 1, credit_limit: 120 }], error: null };
    return { data: name === "dispatch_ai_usage" ? true : { state: "settled" }, error: null };
  } });
  globalThis.fetch = (() => { calls.push("provider"); return Promise.resolve(Response.json({ data: [{ index: 0, embedding: "AACAPw==" }], usage: { prompt_tokens: 1, cost: 0.000001 } })); }) as typeof fetch;
}
function request(inputType: string) {
  return new Request("https://fixture.invalid", { method: "POST", headers: {
    authorization: `Bearer ${jwt}`, "content-type": "application/json", "x-request-type": "openrouter_embed",
    "x-model": "voyageai/voyage-4-lite", "x-device-id": "fixture-device",
  }, body: JSON.stringify({ input_type: inputType, inputs: ["question"] }) });
}

for (const inputType of ["query", "document"]) {
  for (const [reason, status] of [["suspended", 403], ["verification", 403], ["credits", 429], ["free", 403], ["budget", 429]] as const) {
    Deno.test(`${inputType} embedding refuses ${reason} before provider or credit hold`, async () => {
      reset(reason);
      assert.equal((await handler(request(inputType))).status, status);
      assert.deepEqual(calls, ["admit_ai_request"]);
    });
  }
  Deno.test(`${inputType} embedding fails closed when admission is unavailable`, async () => {
    reset(undefined, true);
    assert.equal((await handler(request(inputType))).status, 503);
    assert.deepEqual(calls, ["admit_ai_request"]);
  });
  Deno.test(`${inputType} embedding preserves billing and forwards verified identity to shared admission`, async () => {
    reset();
    assert.equal((await handler(request(inputType))).status, 200);
    assert.equal(admissionArgs.p_user_id, user);
    assert.equal(admissionArgs.p_request_type, `openrouter_embed_${inputType}`);
    assert.equal(admissionArgs.p_profile_id, null);
    assert.equal(admissionArgs.p_device_id, "fixture-device");
    assert.deepEqual(calls, inputType === "query" ? ["admit_ai_request", "provider"]
      : ["admit_ai_request", "reserve_ai_usage", "dispatch_ai_usage", "provider", "complete_ai_usage"]);
  });
}
