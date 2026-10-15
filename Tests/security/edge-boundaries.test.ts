import { strict as assert } from "node:assert";
import { setClient } from "./supabase-stub.ts";

// No real credentials, provider traffic, Supabase mutation or listening server.
for (const key of ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY", "OPENROUTER_API_KEY", "STRIPE_SECRET_KEY", "STRIPE_WEBHOOK_SECRET"]) Deno.env.set(key, "test-only");
Deno.env.set("OPENAI_API_KEY", "test-only");
type Handler = (request: Request) => Promise<Response>;
const handlers: Handler[] = [];
const serve = Deno.serve;
Deno.serve = ((handler: Handler) => { handlers.push(handler); }) as typeof Deno.serve;
await import("../../supabase/functions/ai-proxy/index.ts");
await import("../../supabase/functions/quick-top-up/index.ts");
await import("../../supabase/functions/stripe-webhook/index.ts");
Deno.serve = serve;
const [ai, topup, webhook] = handlers;
const user = "11111111-1111-4111-8111-111111111111";
let calls: string[] = [];
let writes: Array<{ name: string; args: Record<string, unknown> }> = [];
let reserveAllowed = true;
let profileAllowed = true;
let provider: (request: RequestInit | undefined, url: string) => Response | Promise<Response>;
let moderationFlagged = false;

function reset() {
  calls = []; writes = []; reserveAllowed = true; profileAllowed = true;
  moderationFlagged = false;
  provider = () => { throw new Error("Unexpected provider call"); };
  setClient({
    auth: { getUser: () => Promise.resolve({ data: { user: { id: user } }, error: null }) },
    rpc: (name: string, args: Record<string, unknown>) => {
      calls.push(name); writes.push({ name, args });
      if (name === "admit_ai_request" && !profileAllowed) return Promise.resolve({ data: null, error: { code: "P0003", message: "profile limit" } });
      const data = name === "admit_ai_request" ? { allowed: true,
        plan: { allowed: true, plan_id: "pro", vision_tier: "advanced", is_verified: true, credit_limit: 1000, credits_used: 0 },
        budget: args.p_request_type === "openai_stt" || args.p_request_type === "openrouter_stt" ? null : { allowed: true, burst_remaining: 20 } }
        : name === "reserve_ai_usage" ? [{ allowed: reserveAllowed, credits_used: 1, credit_limit: 1000, plan_id: "pro" }]
        : name === "complete_ai_usage" ? { state: args.p_outcome, pending: false }
        : true;
      return Promise.resolve({ data, error: null });
    },
    from: (table: string) => ({
      upsert: () => Promise.resolve({ error: profileAllowed ? null : { code: "P0003", message: "profile limit" } }),
      insert: () => Promise.resolve({ error: null }),
      select: () => ({ eq: () => ({ maybeSingle: () => Promise.resolve({ data: { available_credits: 0 }, error: null }) }) }),
    }),
  });
  globalThis.fetch = ((url: unknown, init?: RequestInit) => {
    if (String(url).includes("/moderations")) return Promise.resolve(Response.json({ results: [{ flagged: moderationFlagged }] }));
    calls.push("provider"); return Promise.resolve(provider(init, String(url)));
  }) as typeof fetch;
}
function request(type: string, body: Record<string, unknown> = { prompt: "An ordinary question", maxOutputTokens: 20 }) {
  return new Request("https://test.invalid", { method: "POST", headers: {
    Authorization: "Bearer test-session", "x-request-type": type, "Content-Type": "application/json",
  }, body: JSON.stringify(body) });
}
const jobs: Promise<unknown>[] = [];
(globalThis as unknown as { EdgeRuntime: unknown }).EdgeRuntime = { waitUntil: (job: Promise<unknown>) => jobs.push(job) };
async function settle() { await Promise.all(jobs.splice(0)); }

Deno.test("credit refusal and profile refusal never dispatch a stream", async () => {
  reset(); reserveAllowed = false;
  assert.equal((await ai(request("openrouter_stream"))).status, 429);
  assert.equal(calls.includes("provider"), false);
  reset(); profileAllowed = false;
  assert.equal((await ai(request("openrouter_stream"))).status, 403);
  assert.equal(calls.includes("provider"), false);
  await settle();
});

Deno.test("flagged input has no paid dispatch; flagged paid vision output is still accounted", async () => {
  reset(); moderationFlagged = true;
  assert.equal((await ai(request("openrouter_stream"))).status, 400);
  assert.equal(calls.includes("provider"), false);
  reset();
  provider = () => {
    moderationFlagged = true;
    return Response.json({ choices: [{ message: { content: "Flagged provider output" } }], usage: { prompt_tokens: 100, completion_tokens: 20, cost: 0.001 } });
  };
  const response = await ai(request("openrouter_vision", { prompt: "Analyze screenshot", image_base64: "aGVsbG8=", image_mime_type: "image/png" }));
  assert.equal(response.status, 502);
  await settle();
  assert.equal(writes.some(x => x.name === "complete_ai_usage" && x.args.p_outcome === "refunded"), false);
  assert.equal(writes.find(x => x.name === "complete_ai_usage")?.args.p_tokens_in, 100);
});

let admissionAllowed = true;
let admissionError = false;
let paymentResponse: Response | Error;
let cancelConfirmed = true;
const requestId = "22222222-2222-4222-8222-222222222222";
function resetTopup() {
  reset(); admissionAllowed = true; admissionError = false; cancelConfirmed = true;
  paymentResponse = Response.json({ id: "pi_test", status: "succeeded", amount: 499 });
  setClient({
    auth: { getUser: () => Promise.resolve({ data: { user: { id: user } }, error: null }) },
    from: (table: string) => ({ select: () => ({ eq: () => ({ maybeSingle: () => Promise.resolve({ data: table === "credit_packs"
      ? { id: "boost", name: "Boost", credits: 400, price_usd_cents: 499, is_active: true }
      : { stripe_customer_id: "cus_test" }, error: null }) }) }) }),
    rpc: (name: string, args: Record<string, unknown>) => {
      calls.push(name); writes.push({ name, args });
      return Promise.resolve({ data: name === "admit_quick_top_up" ? { allowed: admissionAllowed, state: "pending", reason: "daily_limit" } : 0,
        error: name === "admit_quick_top_up" && admissionError ? { message: "unavailable" } : null });
    },
  });
  globalThis.fetch = ((url: unknown, init?: RequestInit) => {
    const path = String(url); calls.push(path);
    if (path.includes("/customers/")) return Promise.resolve(Response.json({ metadata: { supabase_user_id: user }, invoice_settings: {
      default_payment_method: { id: "pm_test", type: "card", card: { last4: "4242", brand: "visa", exp_year: 2099, exp_month: 1 } },
    } }));
    if (path.endsWith("/cancel")) return Promise.resolve(Response.json({ id: "pi_test", status: cancelConfirmed ? "canceled" : "processing" }));
    assert.ok(calls.indexOf("admit_quick_top_up") < calls.indexOf(path));
    assert.equal(new Headers(init?.headers).get("Idempotency-Key"), `quick-top-up:${user}:${requestId}`);
    assert.equal(new URLSearchParams(String(init?.body)).get("amount"), "499");
    if (paymentResponse instanceof Error) return Promise.reject(paymentResponse);
    return Promise.resolve(paymentResponse);
  }) as typeof fetch;
}
function topupRequest(mode = "charge") { return request("", { pack_id: "boost", mode, request_id: requestId }); }

Deno.test("saved-card preview and successful charge preserve the public contract", async () => {
  resetTopup();
  assert.equal((await (await topup(topupRequest("preview"))).json()).status, "ready");
  assert.equal(calls.includes("admit_quick_top_up"), false);
  resetTopup();
  assert.deepEqual(await (await topup(topupRequest())).json(), { status: "succeeded", credits: 400 });
  assert.ok(calls.includes("fulfill_credit_pack_purchase"));
  assert.equal(writes.find(x => x.name === "resolve_quick_top_up")?.args.p_state, "succeeded");
});
Deno.test("cap/refusal failure never creates a payment; unknown outcomes stay occupied", async () => {
  resetTopup(); admissionAllowed = false;
  assert.equal((await (await topup(topupRequest())).json()).reason, "daily_limit");
  assert.equal(calls.some(x => x.endsWith("/payment_intents")), false);
  resetTopup(); admissionError = true;
  assert.equal((await topup(topupRequest())).status, 503);
  assert.equal(calls.some(x => x.endsWith("/payment_intents")), false);
  resetTopup(); paymentResponse = new Error("Unknown transport outcome");
  assert.equal((await topup(topupRequest())).status, 503);
  assert.equal(calls.includes("resolve_quick_top_up"), false);
});
Deno.test("processing and 3DS stay pending until confirmed cancellation; definitive rejection releases", async () => {
  resetTopup(); paymentResponse = Response.json({ id: "pi_test", status: "processing" });
  assert.equal((await (await topup(topupRequest())).json()).status, "processing");
  assert.equal(writes.find(x => x.name === "resolve_quick_top_up")?.args.p_state, "pending");
  for (const confirmed of [false, true]) {
    resetTopup(); cancelConfirmed = confirmed;
    paymentResponse = Response.json({ id: "pi_test", status: "requires_action" });
    assert.equal((await (await topup(topupRequest())).json()).reason, "authentication_required");
    assert.equal(writes.find(x => x.name === "resolve_quick_top_up")?.args.p_state, confirmed ? "canceled" : "pending");
  }
  resetTopup(); paymentResponse = Response.json({ error: { type: "invalid_request_error", message: "Invalid payment method" } }, { status: 400 });
  assert.equal((await (await topup(topupRequest())).json()).status, "declined");
  assert.equal(writes.find(x => x.name === "resolve_quick_top_up")?.args.p_state, "canceled");
});

async function signedEvent(type: string, object: unknown) {
  const payload = JSON.stringify({ id: "evt_test", type, created: Math.floor(Date.now() / 1000), data: { object } });
  const timestamp = String(Math.floor(Date.now() / 1000));
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode("test-only"), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const mac = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(timestamp + "." + payload));
  const hex = Array.from(new Uint8Array(mac), b => b.toString(16).padStart(2, "0")).join("");
  return new Request("https://test.invalid", { method: "POST", headers: { "stripe-signature": `t=${timestamp},v1=${hex}` }, body: payload });
}
Deno.test("subscription events cannot bypass promo rejection; paid plan changes use original redemption plan", async () => {
  reset();
  let finalizeAllowed = false;
  const subscription = { id: "sub_test", customer: "cus_test", status: "active", items: { data: [{ price: { id: "price_newpro" }, current_period_start: 1, current_period_end: 100 }] },
    metadata: { promo_code_id: "promo_test", promo_reservation_id: "reservation_test" } };
  const session = { id: "cs_test", subscription: "sub_test", client_reference_id: user, payment_status: "paid",
    metadata: { ...subscription.metadata, checkout_request_id: requestId } };
  const row = (table: string) => table === "subscription_plans" ? { id: "pro" } : table === "promo_redemption_reservations" ? { plan_id: "starter" }
    : { user_id: user, stripe_subscription_id: "sub_test" };
  setClient({ from: (table: string) => {
    const query: Record<string, unknown> = {};
    for (const name of ["select", "eq", "or", "limit"]) query[name] = () => query;
    query.single = query.maybeSingle = () => Promise.resolve({ data: row(table), error: null });
    query.insert = () => Promise.resolve({ error: null });
    return query;
  }, rpc: (name: string, args: Record<string, unknown>) => {
    writes.push({ name, args });
    return Promise.resolve({ data: name === "finalize_promo_redemption" ? finalizeAllowed : true, error: null });
  } });
  globalThis.fetch = ((url: unknown) => Promise.resolve(Response.json(String(url).includes("/checkout/sessions") ? { data: [session] } : subscription))) as typeof fetch;
  assert.equal((await webhook(await signedEvent("customer.subscription.updated", subscription))).status, 500);
  assert.equal(writes.some(x => x.name === "apply_stripe_subscription_event"), false);
  finalizeAllowed = true; writes = [];
  assert.equal((await webhook(await signedEvent("customer.subscription.updated", subscription))).status, 200);
  assert.equal(writes.find(x => x.name === "finalize_promo_redemption")?.args.p_plan_id, "starter");
  assert.equal(writes.find(x => x.name === "apply_stripe_subscription_event")?.args.p_plan_id, "pro");
});
Deno.test("normal stream settles measured usage after prior admission", async () => {
  reset();
  provider = () => new Response('data: {"choices":[{"delta":{"content":"Ordinary answer."}}]}\n\ndata: {"choices":[],"usage":{"prompt_tokens":10,"completion_tokens":4,"cost":0.0001}}\n\ndata: [DONE]\n\n');
  const response = await ai(request("openrouter_stream"));
  assert.equal(response.status, 200);
  assert.match(await response.text(), /Ordinary answer/);
  await settle();
  assert.ok(calls.indexOf("reserve_ai_usage") < calls.indexOf("provider"));
  assert.ok(writes.some(x => x.name === "complete_ai_usage" && x.args.p_outcome === "settled"));
  assert.ok(calls.includes("complete_ai_usage"));
});
Deno.test("canceling after delivered text retains and records the hold", async () => {
  reset();
  provider = () => new Response(new ReadableStream({ start(controller) {
    controller.enqueue(new TextEncoder().encode('data: {"choices":[{"delta":{"content":"Delivered answer"}}]}\n\n'));
  } }));
  const response = await ai(request("openrouter_stream"));
  const reader = response.body!.getReader();
  assert.match(new TextDecoder().decode((await reader.read()).value), /Delivered answer/);
  await reader.cancel();
  await settle();
  assert.equal(writes.some(x => x.name === "complete_ai_usage" && x.args.p_outcome === "refunded"), false);
  const held = writes.find(x => x.name === "reserve_ai_usage")!.args.p_credits;
  assert.equal(writes.find(x => x.name === "complete_ai_usage")!.args.p_credits, held);
});
Deno.test("provider rejection refunds a no-value request", async () => {
  reset(); provider = () => new Response("rejected", { status: 503 });
  assert.equal((await ai(request("openrouter_stream"))).status, 503);
  assert.ok(writes.some(x => x.name === "complete_ai_usage" && x.args.p_outcome === "refunded"));
  await settle();
});
Deno.test("post-dispatch transport exceptions keep and record admitted usage", async () => {
  reset(); provider = () => { throw new Error("Indeterminate provider transport"); };
  assert.equal((await ai(request("openrouter_generate"))).status, 502);
  assert.equal(writes.some(x => x.name === "complete_ai_usage" && x.args.p_outcome === "refunded"), false);
  assert.ok(calls.includes("complete_ai_usage"));
  await settle();
});
Deno.test("warmup admission, paid accounting and readiness shape", async () => {
  reset(); reserveAllowed = false;
  assert.equal((await ai(request("openrouter_warmup", { system_instruction: "Profile" }))).status, 429);
  assert.equal(calls.includes("provider"), false);
  reset(); provider = () => Response.json({ usage: { prompt_tokens: 30, completion_tokens: 1, cost: 0.0001 } });
  const result = await ai(request("openrouter_warmup", { system_instruction: "Profile" }));
  assert.equal((await result.json()).ready, true);
  assert.ok(calls.indexOf("reserve_ai_usage") < calls.indexOf("provider"));
  assert.ok(writes.some(x => x.name === "complete_ai_usage" && x.args.p_outcome === "settled"));
  assert.ok(calls.includes("complete_ai_usage"));
  reset(); assert.equal((await ai(request("openrouter_warmup", { system_instruction: "x".repeat(60001) }))).status, 400);
  assert.equal(calls.includes("provider"), false);
  await settle();
});

Deno.test('invoice notifications isolate foreign prices and queue receipts despite applied state',async()=>{
 reset();
 let foreign=false, queueError=false;
 const subscription={id:'sub_email',customer:'cus_email',status:'active',items:{data:[{price:{id:'price_email'},current_period_start:Math.floor(Date.now()/1000),current_period_end:Math.floor(Date.now()/1000)+86400*30}]}};
 setClient({from:(table:string)=>{
  const q:Record<string,unknown>={};
  for(const name of ['select','eq','or','limit']) q[name]=()=>q;
  q.single=q.maybeSingle=()=>Promise.resolve({data:table==='subscription_plans'?(foreign?null:{id:'pro'}):{user_id:user,stripe_subscription_id:'sub_email'},error:null});
  q.insert=()=>Promise.resolve({error:null});return q;
 },rpc:(name:string,args:Record<string,unknown>)=>{
  writes.push({name,args});return Promise.resolve({data:false,error:name==='enqueue_lifecycle_email'&&queueError?{message:'queue down'}:null});
 }});
 globalThis.fetch=(()=>Promise.resolve(Response.json(subscription))) as typeof fetch;
 const invoice={id:'in_email',created:Math.floor(Date.now()/1000),subscription:'sub_email',billing_reason:'subscription_cycle',amount_paid:1299,currency:'usd'};
 assert.equal((await webhook(await signedEvent('invoice.paid',invoice))).status,200);
 const email=writes.find(x=>x.name==='enqueue_lifecycle_email');
 assert.equal(email?.args.p_kind,'subscription_renewed');assert.equal(email?.args.p_key,'invoice:in_email:paid');
 writes=[];foreign=true;
 assert.equal((await webhook(await signedEvent('invoice.paid',invoice))).status,200);
 assert.equal(writes.some(x=>x.name==='enqueue_lifecycle_email'),false);
 foreign=false;queueError=true;
 assert.equal((await webhook(await signedEvent('invoice.paid',invoice))).status,500);
});
