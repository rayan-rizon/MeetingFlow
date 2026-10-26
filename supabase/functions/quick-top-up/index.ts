import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { fetchWithDeadline } from "../_shared/outbound-fetch.ts";
import { CREDIT_PACKS_NEED_PLAN, fulfillPackPayment, reconcileTopUp, resolve } from "../_shared/credit-pack-purchases.ts";

/**
 * One-tap credit packs, for the moment credits run low in a live meeting.
 *
 * Checkout needs a browser tab and a card form, which is the wrong interaction
 * in the middle of an interview. Subscribers already have a card on file, so
 * this charges that card directly after the app shows the exact amount and the
 * card it will use and the person confirms:
 *
 *   `{ pack_id, mode: "preview" }`             → the card and the price, or why
 *                                                 one tap is unavailable
 *   `{ pack_id, mode: "charge", request_id }`  → charges and grants the credits
 *
 * Anything one tap cannot finish — no saved card, a card that needs 3-D Secure
 * — answers `use_checkout`, and the app falls back to the normal Checkout page.
 * Every account is priced in USD (the database forces it), so the charge is too. The amount comes from `credit_packs`, never from
 * the client; `request_id` makes a double tap a single charge; and a daily cap
 * bounds what a stolen session could spend.
 */

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const stripeSecretKey = Deno.env.get("STRIPE_SECRET_KEY")!;
const stripeApiVersion = Deno.env.get("STRIPE_API_VERSION") || "2026-02-25.clover";
const STRIPE_API_DEADLINE_MS = 20_000;
const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

interface StripeResult {
  ok: boolean;
  status: number;
  // deno-lint-ignore no-explicit-any
  data: any;
}

async function stripeRequest(
  method: "GET" | "POST",
  path: string,
  params?: Record<string, string>,
  idempotencyKey?: string,
): Promise<StripeResult> {
  const res = await fetchWithDeadline(`https://api.stripe.com/v1${path}`, {
    method,
    headers: {
      Authorization: `Bearer ${stripeSecretKey}`,
      "Stripe-Version": stripeApiVersion,
      ...(params ? { "Content-Type": "application/x-www-form-urlencoded" } : {}),
      ...(idempotencyKey ? { "Idempotency-Key": idempotencyKey } : {}),
    },
    ...(params ? { body: new URLSearchParams(params).toString() } : {}),
  }, STRIPE_API_DEADLINE_MS);
  return { ok: res.ok, status: res.status, data: await res.json() };
}

async function stripeGet(path: string) {
  const result = await stripeRequest("GET", path);
  if (!result.ok) throw new Error(`Stripe GET ${path}: ${result.data?.error?.message ?? "error"}`);
  return result.data;
}

// deno-lint-ignore no-explicit-any
function cardSummary(paymentMethod: any): { brand: string; last4: string } | null {
  const card = paymentMethod?.card;
  if (paymentMethod?.type !== "card" || !card?.last4) return null;
  const now = new Date();
  const expired = card.exp_year < now.getUTCFullYear() ||
    (card.exp_year === now.getUTCFullYear() && card.exp_month < now.getUTCMonth() + 1);
  if (expired) return null;
  return { brand: String(card.brand ?? "card"), last4: String(card.last4) };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return json({ error: "Missing authorization" }, 401);
  const supabase = createClient(supabaseUrl, supabaseServiceKey);
  const { data: { user }, error: authError } = await supabase.auth.getUser(
    authHeader.replace("Bearer ", ""),
  );
  if (authError || !user) return json({ error: "Invalid or expired token" }, 401);
  const userId = user.id;

  let body: { pack_id?: unknown; mode?: unknown; request_id?: unknown; protocol_version?: unknown };
  try { body = await req.json(); } catch { return json({ error: "Invalid request" }, 400); }
  // Older apps cannot bind the preview they approved to the charge. They keep
  // a working purchase path through hosted Checkout, without an unsafe charge.
  const useCheckout = (reason: string) => json({ status: "use_checkout", reason });
  if (body.protocol_version !== 2) {
    const { data: pending, error } = await supabase.rpc("find_unsettled_credit_pack_attempt", { p_user_id: userId });
    if (error || pending) return json({ error: "Your previous payment is being checked. Wait for its result before purchasing again." }, 409);
    return useCheckout("confirmation_required");
  }
  const mode = body.mode;
  if (!["preview", "charge", "status"].includes(String(mode))) return json({ error: "Invalid purchase action" }, 400);
  const packId = typeof body.pack_id === "string" ? body.pack_id : "";
  const requestId = typeof body.request_id === "string" ? body.request_id : "";
  if (mode !== "preview" && !UUID_PATTERN.test(requestId)) return json({ error: "Missing purchase id" }, 400);
  const { data: waitSeconds, error: throttleError } = await supabase.rpc("throttle_user_action", {
    p_user_id: userId, p_action: `quick-top-up:${mode}`, p_min_interval_seconds: 2,
  });
  if (throttleError) return json({ error: "Top-up admission unavailable." }, 503);
  if (typeof waitSeconds === "number" && waitSeconds > 0) return json({ error: "Please wait a moment.", retry_after_seconds: waitSeconds }, 429);

  let dispatchedId: string | null = null;
  const cancel = async (id: string) => {
    const response = await stripeRequest("POST", `/payment_intents/${id}/cancel`, {});
    if (!response.ok) throw new Error("Payment cancellation not confirmed");
    return response.data;
  };
  const statusFor = async (order: any): Promise<Response> => {
    if (order.fulfilled_at) return json({ status: "succeeded", credits: order.credits, request_id: order.id });
    if (order.canceled_at) return useCheckout("purchase_canceled");
    const { data: attempt, error } = await supabase.from("quick_top_up_attempts").select("*")
      .eq("user_id", userId).eq("request_id", order.id).maybeSingle();
    if (error) throw new Error("Payment status unavailable");
    if (!attempt) return json({ status: "processing", request_id: order.id });
    try {
      return json({ ...await reconcileTopUp(supabase, stripeGet, cancel, attempt), request_id: order.id });
    } catch (error) {
      console.error("Top-up recovery deferred:", error instanceof Error ? error.message : String(error));
      return json({ status: "processing", request_id: order.id });
    }
  };
  try {
    if (mode === "status" || mode === "charge") {
      const { data: order, error } = await supabase.from("credit_pack_orders").select("*")
        .eq("id", requestId).eq("user_id", userId).maybeSingle();
      if (error) throw new Error("Purchase lookup unavailable");
      if (!order) {
        // An app upgraded after a legacy charge may still need to recover it.
        const { data: attempt, error: attemptError } = await supabase.from("quick_top_up_attempts").select("*").eq("user_id", userId).eq("request_id", requestId).maybeSingle();
        if (attemptError) throw new Error("Purchase lookup unavailable");
        if (!attempt) return json({ error: "Purchase not found" }, 404);
        return json({ ...await reconcileTopUp(supabase, stripeGet, cancel, attempt), request_id: requestId });
      }
      if (order.source !== "quick_top_up" || (packId && order.pack_id !== packId)) return json({ error: "Purchase not found" }, 404);
      if (order.dispatched_at || order.canceled_at || order.fulfilled_at) return await statusFor(order);
      if (mode === "status") return json({ status: "ready", request_id: order.id });
      if (new Date(order.expires_at).getTime() <= Date.now()) return useCheckout("confirmation_expired");
      const { data: claimed, error: claimError } = await supabase.rpc("dispatch_credit_pack_order", { p_user_id: userId, p_order_id: order.id });
      if (claimError) throw new Error("Payment admission unavailable");
      if (!claimed) {
        // A concurrent call may have claimed this exact order. No second POST.
        const { data: current } = await supabase.from("credit_pack_orders").select("*").eq("id", order.id).eq("user_id", userId).single();
        if (current?.dispatched_at) return await statusFor(current);
        const { data: pending, error } = await supabase.rpc("find_unsettled_credit_pack_attempt", { p_user_id: userId });
        if (error) throw new Error("Purchase recovery unavailable");
        return pending ? json({ status: "processing", request_id: pending.request_id }) : useCheckout("daily_limit");
      }
      dispatchedId = order.id;
      const attempt = { user_id: userId, request_id: order.id };
      const charge = await stripeRequest("POST", "/payment_intents", {
        amount: String(order.amount_cents), currency: "usd", customer: order.customer_id,
        payment_method: order.payment_method_id, confirm: "true",
        description: `Meeting Flow credit pack: ${order.pack_name}`,
        "metadata[app]": "meeting-flow", "metadata[source]": "quick_top_up",
        "metadata[request_id]": order.id, "metadata[order_id]": order.id,
        "metadata[purchase_type]": "credit_pack", "metadata[pack_id]": order.pack_id,
        "metadata[supabase_user_id]": userId, "metadata[currency]": "USD",
      }, `quick-top-up:${userId}:${order.id}`);
      const intent = charge.ok ? charge.data : charge.data?.error?.payment_intent;
      if (!intent) {
        if ((charge.status === 400 || charge.status === 402) && ["invalid_request_error", "card_error"].includes(charge.data?.error?.type)) {
          await resolve(supabase, attempt, "", "canceled");
          return json({ status: "declined", request_id: order.id, message: "The payment was declined. No credits were added." });
        }
        return json({ status: "processing", request_id: order.id });
      }
      if (intent.status === "succeeded") {
        if (intent.amount_received !== order.amount_cents || intent.currency !== "usd" || intent.customer !== order.customer_id) throw new Error("Payment amount mismatch");
        await resolve(supabase, attempt, intent.id, "succeeded");
        const credits = await fulfillPackPayment(supabase, { userId, packId: order.pack_id, orderId: order.id,
          sessionId: intent.id, paymentIntentId: intent.id, amount: intent.amount_received, currency: "USD" });
        return json({ status: "succeeded", credits, request_id: order.id });
      }
      if (intent.status === "processing") {
        await resolve(supabase, attempt, intent.id, "pending");
        return json({ status: "processing", request_id: order.id });
      }
      const canceled = intent.status === "canceled" ? intent : await cancel(intent.id);
      await resolve(supabase, attempt, intent.id, canceled.status === "canceled" ? "canceled" : "pending");
      return canceled.status === "canceled" ? useCheckout("authentication_required") : json({ status: "processing", request_id: order.id });
    }

    if (!packId) return json({ error: "Choose a credit pack." }, 400);
    const { data: unsettled, error: unsettledError } = await supabase.rpc("find_unsettled_credit_pack_attempt", { p_user_id: userId });
    if (unsettledError) throw new Error("Purchase recovery unavailable");
    if (unsettled) {
      try { return json({ ...await reconcileTopUp(supabase, stripeGet, cancel, unsettled), request_id: unsettled.request_id }); }
      catch { return json({ status: "processing", request_id: unsettled.request_id }); }
    }
    // Recover a previous payment before offering any new saved-card purchase.
    const { data: pending, error: pendingError } = await supabase.from("credit_pack_orders").select("*")
      .eq("user_id", userId).eq("source", "quick_top_up").not("dispatched_at", "is", null)
      .is("canceled_at", null).is("fulfilled_at", null).order("created_at").limit(1).maybeSingle();
    if (pendingError) throw new Error("Purchase recovery unavailable");
    if (pending) return await statusFor(pending);
    const { data: canBuy, error: canBuyError } = await supabase.rpc("can_buy_credit_packs", { p_user_id: userId });
    if (canBuyError) throw new Error("Credit pack eligibility unavailable");
    if (canBuy !== true) return json({ error: CREDIT_PACKS_NEED_PLAN, code: "subscription_required" }, 403);
    const [{ data: pack, error: packError }, { data: sub, error: subError }] = await Promise.all([
      supabase.from("credit_packs").select("id,name,credits,price_usd_cents,is_active").eq("id", packId).maybeSingle(),
      supabase.from("user_subscriptions").select("stripe_customer_id,stripe_subscription_id").eq("user_id", userId).maybeSingle(),
    ]);
    if (packError || subError) throw new Error("Purchase details unavailable");
    if (!pack?.is_active || !(pack.price_usd_cents > 0)) return json({ error: "This credit pack is unavailable." }, 404);
    if (!sub?.stripe_customer_id) return useCheckout("no_saved_card");
    const customer = await stripeGet(`/customers/${sub.stripe_customer_id}?expand[]=invoice_settings.default_payment_method`);
    if (customer?.deleted || customer?.metadata?.supabase_user_id !== userId) return useCheckout("no_saved_card");
    let paymentMethod = customer?.invoice_settings?.default_payment_method;
    if (!cardSummary(paymentMethod) && sub.stripe_subscription_id) {
      const subscription = await stripeGet(`/subscriptions/${sub.stripe_subscription_id}?expand[]=default_payment_method`);
      if (subscription.customer !== sub.stripe_customer_id) return useCheckout("no_saved_card");
      paymentMethod = subscription.default_payment_method;
    }
    const card = cardSummary(paymentMethod);
    if (!card || paymentMethod.customer !== sub.stripe_customer_id) return useCheckout("no_saved_card");
    const orderId = crypto.randomUUID();
    const { data: order, error: orderError } = await supabase.rpc("prepare_credit_pack_order", {
      p_user_id: userId, p_order_id: orderId, p_pack_id: pack.id, p_source: "quick_top_up",
      p_expected_amount: pack.price_usd_cents, p_expected_credits: pack.credits,
      p_customer_id: sub.stripe_customer_id, p_payment_method_id: paymentMethod.id,
      p_card_brand: card.brand, p_card_last4: card.last4,
    });
    if (orderError || !order) throw new Error("Credit pack changed. Review the offer again.");
    return json({ status: "ready", request_id: order.id, pack_id: order.pack_id,
      pack_name: order.pack_name, credits: order.credits, amount_cents: order.amount_cents, currency: "usd", card });
  } catch (err) {
    console.error("quick-top-up failed:", err instanceof Error ? err.message : String(err));
    return dispatchedId ? json({ status: "processing", request_id: dispatchedId })
      : json({ error: "Top-up is temporarily unavailable. Please try again." }, 503);
  }
});
