import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { fetchWithDeadline } from "../_shared/outbound-fetch.ts";
import { secretsMatch } from "../_shared/secret-compare.ts";
import { fulfillPackPayment, resolve } from "../_shared/credit-pack-purchases.ts";
import { autoChargeOutcome, chargeableCard, pauseReasonFor } from "../_shared/auto-top-up.ts";

/**
 * Buys the person's chosen Credit Boost pack on their saved card when about ten
 * minutes of credits are left. Only the database calls this: the
 * `usage_summaries` trigger posts `{ user_id }` with the worker secret.
 *
 * It is the one-tap purchase without the tap, on the same rails: the order is
 * prepared from `credit_packs` (never from a request), dispatch takes the
 * per-user purchase lock and the daily cap, the PaymentIntent carries the
 * quick-top-up metadata so the webhook and the recovery worker settle it, and
 * the idempotency key is the order. The charge is off-session; a decline or a
 * bank that needs the person pauses auto top-up rather than trying again.
 */

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const stripeSecretKey = Deno.env.get("STRIPE_SECRET_KEY")!;
const stripeApiVersion = Deno.env.get("STRIPE_API_VERSION") || "2026-02-25.clover";
const STRIPE_API_DEADLINE_MS = 20_000;
const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

async function stripeRequest(method: "GET" | "POST", path: string, params?: Record<string, string>, idempotencyKey?: string) {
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

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });
  if (!await secretsMatch(req.headers.get("x-worker-secret"), Deno.env.get("LIFECYCLE_EMAIL_WORKER_SECRET") ?? "")) {
    return new Response("Unauthorized", { status: 401 });
  }
  let userId = "";
  try { userId = String((await req.json())?.user_id ?? ""); } catch { /* handled below */ }
  if (!UUID_PATTERN.test(userId)) return Response.json({ error: "Invalid request" }, { status: 400 });

  const db = createClient(supabaseUrl, supabaseServiceKey);
  const pause = async (reason: string) => {
    const { error } = await db.rpc("pause_auto_top_up", { p_user_id: userId, p_reason: reason });
    if (error) console.error("Auto top-up pause failed:", error.message);
    console.warn(`AUTO-TOP-UP paused user=${userId} reason=${reason}`);
    return Response.json({ status: "paused", reason });
  };

  // Re-checked under the purchase lock: a burst of usage triggers buys once.
  const { data: claim, error: claimError } = await db.rpc("claim_auto_top_up", { p_user_id: userId });
  if (claimError) return Response.json({ error: "Auto top-up admission unavailable" }, { status: 503 });
  if (!claim) return Response.json({ status: "skipped" });

  let dispatchedId: string | null = null;
  try {
    const { data: sub, error: subError } = await db.from("user_subscriptions")
      .select("stripe_customer_id,stripe_subscription_id").eq("user_id", userId).maybeSingle();
    if (subError) throw new Error("Subscription lookup unavailable");
    if (!sub?.stripe_customer_id) return await pause("no_saved_card");
    const customer = await stripeGet(`/customers/${sub.stripe_customer_id}?expand[]=invoice_settings.default_payment_method`);
    if (customer?.deleted || customer?.metadata?.supabase_user_id !== userId) return await pause("no_saved_card");
    let paymentMethod = customer?.invoice_settings?.default_payment_method;
    if (!chargeableCard(paymentMethod) && sub.stripe_subscription_id) {
      const subscription = await stripeGet(`/subscriptions/${sub.stripe_subscription_id}?expand[]=default_payment_method`);
      if (subscription.customer !== sub.stripe_customer_id) return await pause("no_saved_card");
      paymentMethod = subscription.default_payment_method;
    }
    const card = chargeableCard(paymentMethod);
    if (!card || paymentMethod.customer !== sub.stripe_customer_id) return await pause("no_saved_card");

    const orderId = crypto.randomUUID();
    const { data: order, error: orderError } = await db.rpc("prepare_credit_pack_order", {
      p_user_id: userId, p_order_id: orderId, p_pack_id: claim.pack_id, p_source: "quick_top_up",
      p_expected_amount: claim.amount_cents, p_expected_credits: claim.credits,
      p_customer_id: sub.stripe_customer_id, p_payment_method_id: paymentMethod.id,
      p_card_brand: card.brand, p_card_last4: card.last4,
    });
    if (orderError || !order) {
      if (orderError?.code === "MF402") return await pause("plan_ended");
      throw new Error(`Order not prepared: ${orderError?.message ?? "unknown"}`);
    }
    const { error: markError } = await db.from("credit_pack_orders").update({ automatic: true })
      .eq("id", order.id).eq("user_id", userId);
    if (markError) throw new Error("Order not marked automatic");
    const { data: claimed, error: dispatchError } = await db.rpc("dispatch_credit_pack_order", { p_user_id: userId, p_order_id: order.id });
    if (dispatchError) throw new Error("Payment admission unavailable");
    if (!claimed) {
      // Another purchase is settling, or the daily cap is reached. Nothing charged.
      await db.from("credit_pack_orders").update({ canceled_at: new Date().toISOString() })
        .eq("id", order.id).eq("user_id", userId).is("dispatched_at", null);
      return Response.json({ status: "skipped", reason: "not_admitted" });
    }
    dispatchedId = order.id;

    const attempt = { user_id: userId, request_id: order.id };
    const response = await stripeRequest("POST", "/payment_intents", {
      amount: String(order.amount_cents), currency: "usd", customer: order.customer_id,
      payment_method: order.payment_method_id, confirm: "true", off_session: "true",
      description: `Meeting Flow credit pack (auto top-up): ${order.pack_name}`,
      "metadata[app]": "meeting-flow", "metadata[source]": "quick_top_up", "metadata[trigger]": "auto",
      "metadata[request_id]": order.id, "metadata[order_id]": order.id,
      "metadata[purchase_type]": "credit_pack", "metadata[pack_id]": order.pack_id,
      "metadata[supabase_user_id]": userId, "metadata[currency]": "USD",
    }, `quick-top-up:${userId}:${order.id}`);
    const outcome = autoChargeOutcome(response);

    if (outcome.kind === "succeeded") {
      const intent = outcome.intent as { id: string; amount_received: number; currency: string; customer: string };
      if (intent.amount_received !== order.amount_cents || intent.currency !== "usd" || intent.customer !== order.customer_id) {
        throw new Error("Payment amount mismatch");
      }
      await resolve(db, attempt, intent.id, "succeeded");
      const credits = await fulfillPackPayment(db, { userId, packId: order.pack_id, orderId: order.id,
        sessionId: intent.id, paymentIntentId: intent.id, amount: intent.amount_received, currency: "USD" });
      console.log(`AUTO-TOP-UP succeeded user=${userId} pack=${order.pack_id} credits=${credits}`);
      return Response.json({ status: "succeeded", credits });
    }
    if (outcome.kind === "processing") {
      if (outcome.intentId) await resolve(db, attempt, outcome.intentId, "pending");
      return Response.json({ status: "processing" });
    }
    // Declined, or the bank wants the person: cancel, record, and stop trying.
    if (outcome.intentId) {
      const canceled = await stripeRequest("POST", `/payment_intents/${outcome.intentId}/cancel`, {});
      const state = canceled.ok || canceled.data?.error?.payment_intent?.status === "canceled" ? "canceled" : "pending";
      await resolve(db, attempt, outcome.intentId, state);
    } else {
      await resolve(db, attempt, "", "canceled");
    }
    return await pause(pauseReasonFor(outcome)!);
  } catch (error) {
    console.error("auto-top-up failed:", error instanceof Error ? error.message : String(error));
    // A dispatched charge is settled by the recovery worker, never re-sent here.
    return Response.json({ status: dispatchedId ? "processing" : "failed" }, { status: dispatchedId ? 200 : 503 });
  }
});
