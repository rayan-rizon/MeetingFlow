import { strict as assert } from "node:assert";
import { setClient } from "./supabase-stub.ts";

// No real credentials, provider traffic, Supabase mutation or listening server.
for (const key of ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY", "OPENROUTER_API_KEY", "STRIPE_SECRET_KEY", "STRIPE_WEBHOOK_SECRET"]) Deno.env.set(key, "test-only");
Deno.env.set("LIFECYCLE_EMAIL_WORKER_SECRET", "test-only");
Deno.env.set("OPENAI_API_KEY", "test-only");
type Handler = (request: Request) => Promise<Response>;
const handlers: Handler[] = [];
const serve = Deno.serve;
Deno.serve = ((handler: Handler) => { handlers.push(handler); }) as typeof Deno.serve;
await import("../../supabase/functions/ai-proxy/index.ts");
await import("../../supabase/functions/quick-top-up/index.ts");
await import("../../supabase/functions/stripe-webhook/index.ts");
await import("../../supabase/functions/reconcile-credit-packs/index.ts");
Deno.serve = serve;
const [ai, topup, webhook, recoveryWorker] = handlers;
const user = "11111111-1111-4111-8111-111111111111";
// ai-proxy reads the user from the token the gateway verified; the signature is
// the gateway's concern, so the test token only needs the claims.
const sessionJwt = ["{\"alg\":\"HS256\"}", JSON.stringify({ sub: user, role: "authenticated", exp: 4_102_444_800 })]
  .map((part) => btoa(part).replace(/=+$/, "")).join(".") + ".test-signature";
let calls: string[] = [];
let writes: Array<{ name: string; args: Record<string, unknown> }> = [];
let reserveAllowed = true;
let profileAllowed = true;
let provider: (request: RequestInit | undefined, url: string) => Response | Promise<Response>;
let moderationFlagged = false;
// Delays the credit hold, so the moderation verdict lands before dispatch.
let reserveDelayMs = 0;
// Models whose credit hold is refused even when credits remain (a hold sized for
// a premium model that a nearly-empty balance cannot cover).
let reserveRefusedModels = new Set<string>();

function reset() {
  calls = []; writes = []; reserveAllowed = true; profileAllowed = true;
  moderationFlagged = false; reserveRefusedModels = new Set(); reserveDelayMs = 0;
  provider = () => { throw new Error("Unexpected provider call"); };
  setClient({
    auth: { getUser: () => Promise.resolve({ data: { user: { id: user } }, error: null }) },
    rpc: (name: string, args: Record<string, unknown>) => {
      calls.push(name); writes.push({ name, args });
      if (name === "reserve_ai_usage" && reserveDelayMs > 0) {
        return new Promise((resolve) => setTimeout(() => resolve({ data: [{ allowed: true, credits_used: 1, credit_limit: 1000, plan_id: "pro" }], error: null }), reserveDelayMs));
      }
      if (name === "admit_ai_request" && !profileAllowed) return Promise.resolve({ data: null, error: { code: "P0003", message: "profile limit" } });
      const data = name === "admit_ai_request" ? { allowed: true,
        plan: { allowed: true, plan_id: "pro", vision_tier: "advanced", is_verified: true, credit_limit: 1000, credits_used: 0 },
        budget: args.p_request_type === "openrouter_stt" ? null : { allowed: true, burst_remaining: 20 } }
        : name === "reserve_ai_usage" ? [{ allowed: reserveAllowed && !reserveRefusedModels.has(String(args.p_model)), credits_used: 1, credit_limit: 1000, plan_id: "pro" }]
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
    if (String(url).includes("/moderations")) { calls.push("moderation"); return Promise.resolve(Response.json({ results: [{ flagged: moderationFlagged }] })); }
    calls.push("provider"); return Promise.resolve(provider(init, String(url)));
  }) as typeof fetch;
}
function request(type: string, body: Record<string, unknown> = { prompt: "An ordinary question", maxOutputTokens: 20 }, model?: string) {
  return new Request("https://test.invalid", { method: "POST", headers: {
    Authorization: `Bearer ${sessionJwt}`, "x-request-type": type, "Content-Type": "application/json",
    ...(model ? { "x-model": model } : {}),
  }, body: JSON.stringify(body) });
}
const emptyStream = () => new Response("data: [DONE]\n\n", { headers: { "Content-Type": "text/event-stream" } });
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

Deno.test("live-answer screening starts before admission, the model after the credit hold", async () => {
  reset();
  provider = () => new Response("data: [DONE]\n\n", { headers: { "Content-Type": "text/event-stream" } });
  await ai(request("openrouter_stream"));
  assert.ok(calls.indexOf("moderation") >= 0 && calls.indexOf("moderation") < calls.indexOf("admit_ai_request"), calls.join(","));
  assert.ok(calls.indexOf("provider") > calls.indexOf("reserve_ai_usage"), calls.join(","));
  await settle();
});

Deno.test("a live answer's credit hold runs beside admission", async () => {
  reset(); provider = emptyStream;
  await ai(request("openrouter_stream"));
  // Both are requested before either answers: the hold no longer waits for admission.
  assert.ok(calls.indexOf("reserve_ai_usage") < calls.indexOf("admit_ai_request"), calls.join(","));
  assert.ok(calls.indexOf("dispatch_ai_usage") > calls.indexOf("admit_ai_request"), calls.join(","));
  await settle();
});

Deno.test("a background request still reserves only after admission", async () => {
  reset(); provider = emptyStream;
  const background = request("openrouter_stream");
  background.headers.set("x-request-priority", "background");
  await ai(background);
  assert.ok(calls.indexOf("reserve_ai_usage") > calls.indexOf("admit_ai_request"), calls.join(","));
  await settle();
});

Deno.test("a hold taken for a request admission refuses is refunded, never dispatched", async () => {
  reset(); profileAllowed = false;
  assert.equal((await ai(request("openrouter_stream"))).status, 403);
  await settle();
  assert.equal(calls.includes("provider"), false);
  assert.equal(calls.includes("dispatch_ai_usage"), false);
  const refund = writes.find((x) => x.name === "complete_ai_usage");
  assert.equal(refund?.args.p_outcome, "refunded");
  assert.equal(refund?.args.p_credits, 0);
});

Deno.test("a refused premium-sized hold re-reserves at the served model, never a false out-of-credits", async () => {
  reset(); provider = emptyStream;
  reserveRefusedModels = new Set(["anthropic/claude-sonnet-5.5"]);
  // The mocked plan is Pro, which is not Premium: Sonnet is served as GPT-6 Luna.
  const response = await ai(request("openrouter_stream", undefined, "anthropic/claude-sonnet-5.5"));
  assert.equal(response.status, 200);
  const holds = writes.filter((x) => x.name === "reserve_ai_usage").map((x) => x.args.p_model);
  assert.deepEqual(holds, ["anthropic/claude-sonnet-5.5", "openai/gpt-6-luna"]);
  assert.ok(calls.includes("provider"));
  await settle();
});

Deno.test("a granted premium-sized hold is returned and the served model is held and settled instead", async () => {
  reset(); provider = emptyStream;
  const response = await ai(request("openrouter_stream", undefined, "anthropic/claude-sonnet-5.5"));
  assert.equal(response.status, 200);
  await response.text();
  await settle();
  assert.deepEqual(writes.filter((x) => x.name === "reserve_ai_usage").map((x) => x.args.p_model),
    ["anthropic/claude-sonnet-5.5", "openai/gpt-6-luna"]);
  const outcomes = writes.filter((x) => x.name === "complete_ai_usage").map((x) => `${x.args.p_outcome} ${x.args.p_model}`);
  assert.equal(outcomes[0], "refunded anthropic/claude-sonnet-5.5");
  assert.equal(outcomes.length, 2);
  assert.match(outcomes[1], /^settled openai\/gpt-6-luna$/);
});

Deno.test("a flagged verdict known before the hold never dispatches", async () => {
  reset(); moderationFlagged = true; reserveDelayMs = 50;
  assert.equal((await ai(request("openrouter_stream"))).status, 400);
  await settle();
  assert.equal(calls.includes("provider"), false);
  assert.equal(calls.includes("dispatch_ai_usage"), false);
  const refund = writes.find((x) => x.name === "complete_ai_usage");
  assert.equal(refund?.args.p_outcome, "refunded");
});

Deno.test("a live answer flagged after the model started is refused, aborted and refunded", async () => {
  reset(); moderationFlagged = true;
  let cancelled = false;
  provider = () => new Response(new ReadableStream({
    start(controller) {
      controller.enqueue(new TextEncoder().encode(
        `data: ${JSON.stringify({ choices: [{ delta: { content: "Text that must never be shown." } }] })}\n\n`,
      ));
    },
    cancel() { cancelled = true; },
  }), { headers: { "Content-Type": "text/event-stream" } });
  const response = await ai(request("openrouter_stream"));
  assert.equal(response.status, 400);
  assert.equal((await response.text()).includes("never be shown"), false);
  await settle();
  assert.ok(calls.includes("provider"), "the model starts while moderation runs");
  assert.equal(cancelled, true, "the provider stream is abandoned");
  const completions = writes.filter((x) => x.name === "complete_ai_usage");
  assert.equal(completions.length, 1);
  assert.equal(completions[0].args.p_outcome, "refunded");
  assert.equal(completions[0].args.p_credits, 0);
});

Deno.test("flagged paid vision output is still accounted", async () => {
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
let grantError = false;
let legacyUnsettled = false;
let paymentResponse: Response | Error;
let cancelConfirmed = true;
const requestId = "22222222-2222-4222-8222-222222222222";
let topupOrder: Record<string, any>;
let topupAttempt: Record<string, any> | null;
let granted = false;
let canBuyPacks = true;
let catalogue = { id: "boost", name: "Boost", credits: 400, price_usd_cents: 499, is_active: true };
function paidIntent() {
  return { id: "pi_test", status: "succeeded", amount: 499, amount_received: 499, currency: "usd", customer: "cus_test",
    metadata: { app: "meeting-flow", source: "quick_top_up", supabase_user_id: user, request_id: requestId, order_id: requestId, pack_id: "boost" } };
}
function resetTopup() {
  reset(); admissionAllowed = true; admissionError = false; cancelConfirmed = true; grantError = false; granted = false;legacyUnsettled=false;canBuyPacks=true;
  catalogue = { id: "boost", name: "Boost", credits: 400, price_usd_cents: 499, is_active: true };
  topupAttempt = null;
  topupOrder = { id: requestId, user_id: user, pack_id: "boost", source: "quick_top_up", pack_name: "Boost", credits: 400, amount_cents: 499,
    customer_id: "cus_test", payment_method_id: "pm_test", created_at: new Date().toISOString(), expires_at: new Date(Date.now()+600000).toISOString(),
    dispatched_at: null, fulfilled_at: null, canceled_at: null };
  paymentResponse = Response.json(paidIntent());
  setClient({
    auth: { getUser: () => Promise.resolve({ data: { user: { id: user } }, error: null }) },
    from: (table: string) => {
      const filters: Record<string, any> = {}; let values: any;
      const q: any = {};
      q.select=q.order=q.limit=()=>q;
      q.eq=(key:string,value:any)=>{filters[key]=value;return q;};
      q.is=(key:string,value:any)=>{filters[key]=value;return q;};
      q.not=(key:string)=>{filters[`not:${key}`]=true;return q;};
      q.update=(v:any)=>{values=v;return q;};
      const result=()=>{
        if(values && table==="credit_pack_orders") Object.assign(topupOrder,values);
        const data=table==="credit_packs"?catalogue:table==="user_subscriptions"?{stripe_customer_id:"cus_test"}
          :table==="quick_top_up_attempts"?topupAttempt
          :table==="credit_pack_purchases"?(granted?{user_id:user,pack_id:"boost",credits_granted:400}:null)
          :table==="credit_pack_orders"?(filters[`not:dispatched_at`] && !topupOrder.dispatched_at?null:topupOrder):null;
        return {data,error:null};
      };
      q.single=q.maybeSingle=()=>Promise.resolve(result());
      q.then=(yes:any,no:any)=>Promise.resolve(result()).then(yes,no);
      return q;
    },
    rpc: (name: string, args: Record<string, unknown>) => {
      calls.push(name); writes.push({name,args});
      if(name==="dispatch_credit_pack_order" && admissionAllowed && !admissionError) {
        topupOrder.dispatched_at=new Date().toISOString();
        topupAttempt={user_id:user,request_id:requestId,pack_id:"boost",amount_cents:499,customer_id:"cus_test",payment_intent_id:null,created_at:new Date().toISOString()};
      }
      if(name==="resolve_quick_top_up" && topupAttempt) topupAttempt.payment_intent_id=args.p_payment_intent_id;
      if(name==="fulfill_credit_pack_order" && !grantError) {granted=true;topupOrder.fulfilled_at=new Date().toISOString();}
      return Promise.resolve({data:name==="prepare_credit_pack_order"?topupOrder:name==="dispatch_credit_pack_order"?admissionAllowed
        :name==="find_unsettled_credit_pack_attempt"?(legacyUnsettled?{request_id:requestId}:null)
        :name==="can_buy_credit_packs"?canBuyPacks:0,
        error:name==="dispatch_credit_pack_order"&&admissionError?{message:"unavailable"}:name==="fulfill_credit_pack_order"&&grantError?{message:"grant unavailable"}:null});
    },
  });
  globalThis.fetch=((url:unknown,init?:RequestInit)=>{
    const path=String(url);calls.push(path);
    if(path.includes("/customers/")) return Promise.resolve(Response.json({metadata:{supabase_user_id:user},invoice_settings:{default_payment_method:{id:"pm_test",customer:"cus_test",type:"card",card:{last4:"4242",brand:"visa",exp_year:2099,exp_month:1}}}}));
    if(path.endsWith("/cancel")) return Promise.resolve(Response.json({id:"pi_test",status:cancelConfirmed?"canceled":"processing"}));
    if(path.includes("/payment_intents?")) return Promise.resolve(Response.json({data:[],has_more:false}));
    if(path.endsWith("/payment_intents/pi_test")) return Promise.resolve(Response.json(paidIntent()));
    assert.ok(calls.indexOf("dispatch_credit_pack_order")<calls.indexOf(path));
    assert.equal(new Headers(init?.headers).get("Idempotency-Key"),`quick-top-up:${user}:${requestId}`);
    assert.equal(new URLSearchParams(String(init?.body)).get("amount"),"499");
    if(paymentResponse instanceof Error)return Promise.reject(paymentResponse);
    return Promise.resolve(paymentResponse);
  }) as typeof fetch;
}
function topupRequest(mode="charge"){return request("",{pack_id:"boost",mode,request_id:requestId,protocol_version:2});}

Deno.test("saved-card preview binds an immutable purchase and confirmed grant",async()=>{
  resetTopup(); const preview=await(await topup(topupRequest("preview"))).json();
  assert.equal(preview.status,"ready");assert.equal(preview.request_id,requestId);
  assert.equal(calls.includes("dispatch_credit_pack_order"),false);
  // A catalogue change after confirmation cannot change the quoted amount.
  catalogue.price_usd_cents=999;catalogue.credits=200;catalogue.is_active=false;
  assert.deepEqual(await(await topup(topupRequest())).json(),{status:"succeeded",credits:400,request_id:requestId});
  assert.ok(calls.includes("fulfill_credit_pack_order"));
  assert.equal(writes.find(x=>x.name==="resolve_quick_top_up")?.args.p_state,"succeeded");
});
Deno.test("a free account gets no saved-card offer and is never charged",async()=>{
  resetTopup(); canBuyPacks=false;
  const response=await topup(topupRequest("preview"));
  assert.equal(response.status,403);assert.equal((await response.json()).code,"subscription_required");
  assert.equal(calls.includes("prepare_credit_pack_order"),false);
  assert.equal(calls.some(x=>x.startsWith("https://")),false);
});
Deno.test("legacy clients use Checkout; cap and admission errors never charge",async()=>{
  resetTopup();
  assert.equal((await(await topup(request("",{pack_id:"boost",mode:"charge",request_id:requestId}))).json()).reason,"confirmation_required");
  assert.equal(calls.some(x=>x.startsWith("https://")),false);
  resetTopup();legacyUnsettled=true;
  assert.equal((await topup(request("",{pack_id:"boost",mode:"preview"}))).status,409);
  assert.equal(calls.some(x=>x.startsWith("https://")),false);
  resetTopup();admissionAllowed=false;
  assert.equal((await(await topup(topupRequest())).json()).reason,"daily_limit");
  assert.equal(calls.some(x=>x.endsWith("/payment_intents")),false);
  resetTopup();admissionError=true;
  assert.equal((await topup(topupRequest())).status,503);
  assert.equal(calls.some(x=>x.endsWith("/payment_intents")),false);
});
Deno.test("ambiguous payment and deferred grant stay processing; status never recharges",async()=>{
  resetTopup();paymentResponse=new Error("Unknown transport outcome");
  assert.equal((await(await topup(topupRequest())).json()).status,"processing");
  assert.equal(calls.includes("resolve_quick_top_up"),false);
  await topup(topupRequest("status"));
  assert.equal(calls.filter(x=>x.endsWith("/payment_intents")).length,1);
  resetTopup();grantError=true;
  assert.equal((await(await topup(topupRequest())).json()).status,"processing");
  grantError=false;
  assert.equal((await(await topup(topupRequest("status"))).json()).status,"succeeded");
  assert.equal(calls.filter(x=>x.endsWith("/payment_intents")).length,1);
});
Deno.test("processing and 3DS only offer Checkout after confirmed cancellation",async()=>{
  resetTopup();paymentResponse=Response.json({id:"pi_test",status:"processing"});
  assert.equal((await(await topup(topupRequest())).json()).status,"processing");
  for(const confirmed of [false,true]){
    resetTopup();cancelConfirmed=confirmed;paymentResponse=Response.json({id:"pi_test",status:"requires_action"});
    const result=await(await topup(topupRequest())).json();
    assert.equal(result.status,confirmed?"use_checkout":"processing");
    assert.equal(writes.find(x=>x.name==="resolve_quick_top_up")?.args.p_state,confirmed?"canceled":"pending");
  }
  resetTopup();paymentResponse=Response.json({error:{type:"invalid_request_error",message:"Invalid payment method"}},{status:400});
  assert.equal((await(await topup(topupRequest())).json()).status,"declined");
  assert.equal(writes.find(x=>x.name==="resolve_quick_top_up")?.args.p_state,"canceled");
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

Deno.test("paid pack webhooks consume the saved contract and never consult the edited catalogue", async () => {
  reset(); let failGrant = false;
  setClient({
    rpc: (name: string, args: Record<string, unknown>) => {
      writes.push({ name, args });
      return Promise.resolve({ data: true, error: failGrant && name === "fulfill_credit_pack_order" ? { message: "database unavailable" } : null });
    },
    from: (table: string) => {
      assert.notEqual(table, "credit_packs");
      const q: any = {};
      q.select = q.eq = () => q;
      q.single = () => Promise.resolve({ data: { user_id: user, pack_id: "boost", credits_granted: 660 }, error: null });
      q.insert = () => Promise.resolve({ error: null });
      return q;
    },
  });
  const session = { id: "cs_pack", client_reference_id: user, payment_intent: "pi_pack", currency: "usd", amount_total: 499, payment_status: "paid",
    metadata: { checkout_request_id: requestId, order_id: requestId, purchase_type: "credit_pack", pack_id: "boost" } };
  assert.equal((await webhook(await signedEvent("checkout.session.completed", session))).status, 200);
  assert.equal(writes.find((x) => x.name === "fulfill_credit_pack_order")?.args.p_order_id, requestId);
  writes = [];
  assert.equal((await webhook(await signedEvent("checkout.session.completed", { ...session, payment_status: "unpaid" }))).status, 200);
  assert.equal(writes.length, 0);
  failGrant = true;
  assert.equal((await webhook(await signedEvent("checkout.session.async_payment_succeeded", session))).status, 500);
});

Deno.test("won disputes and delayed created events reconcile the current outcome", async () => {
  reset();
  setClient({ rpc: (name: string, args: any) => { writes.push({ name, args }); return Promise.resolve({ error: null }); },
    from: () => ({ insert: () => Promise.resolve({ error: null }) }) });
  globalThis.fetch = ((url: unknown) => {
    if(String(url).endsWith("/charges/ch_pack")) return Promise.resolve(Response.json({amount:499,amount_refunded:0,payment_intent:"pi_pack"}));
    assert.ok(String(url).endsWith("/disputes/dp_won"));
    return Promise.resolve(Response.json({ id: "dp_won", payment_intent: "pi_pack", charge:"ch_pack", status: "won" }));
  }) as typeof fetch;
  for (const event of ["charge.dispute.closed", "charge.dispute.created", "charge.dispute.funds_reinstated"]) {
    assert.equal((await webhook(await signedEvent(event, { id: "dp_won" }))).status, 200);
  }
  assert.equal(writes.filter((x) => x.name === "update_credit_pack_dispute").length, 3);
  assert.ok(writes.every((x) => x.args.p_status === "won"));
  assert.equal(writes.some((x) => x.name === "revoke_credit_pack_purchase"), false);
});

Deno.test("credit recovery worker requires its scheduler secret before accessing jobs", async () => {
  reset();
  assert.equal((await recoveryWorker(new Request("https://test.invalid", { method: "POST" }))).status, 401);
  assert.equal(calls.length, 0);
  setClient({ rpc: (name: string) => { assert.equal(name, "claim_credit_pack_reconciliation"); return Promise.resolve({ data: [], error: null }); } });
  const result = await recoveryWorker(new Request("https://test.invalid", { method: "POST", headers: { "x-worker-secret": "test-only" } }));
  assert.equal(result.status, 200);
  assert.deepEqual(await result.json(), { recovered: 0, pending: 0, failed: 0 });
});

Deno.test("warmup accounts for the primary model it actually invokes even with another requested model", async () => {
  reset();
  provider = () => Response.json({ usage: { prompt_tokens: 30, completion_tokens: 1, cost: 0.0001 } });
  const response = await ai(request("openrouter_warmup", { system_instruction: "Profile" }, "deepseek/deepseek-v4-flash"));
  assert.equal(response.status, 200);
  assert.equal((await response.json()).model_ready, true);
  const settled = writes.find(write => write.name === "complete_ai_usage");
  assert.equal(settled?.args.p_model, "openai/gpt-6-luna");
  assert.equal(settled?.args.p_outcome, "settled");
  await settle();
});
