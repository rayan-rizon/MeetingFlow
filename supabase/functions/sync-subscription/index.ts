import { deferToWebhook } from "../_shared/subscription-sync.ts";
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { isOutboundRequestTimeout } from "../_shared/outbound-fetch.ts";
import { subscriptionPeriod } from "../_shared/stripe-subscription.ts";
import { bearerUser } from "../_shared/edge-auth.ts";
import { CORS_HEADERS, JSON_HEADERS, jsonResponder } from "../_shared/http.ts";
import { stripeCallError, stripeClient } from "../_shared/stripe-client.ts";

// ─── Environment ────────────────────────────────────────────
const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const STRIPE_API_DEADLINE_MS = 10_000;

const stripeGet = stripeClient({ deadlineMs: STRIPE_API_DEADLINE_MS, failure: stripeCallError }).get;

const STRIPE_PRICE_ID = /^price_[A-Za-z0-9]+$/;

// deno-lint-ignore no-explicit-any
async function planIdForPrice(supabase: any, priceId: string): Promise<string | null> {
  // The id is interpolated into a PostgREST filter; accept only Stripe's shape.
  if (!STRIPE_PRICE_ID.test(priceId)) return null;
  const { data: historical, error: historyError } = await supabase
    .from("subscription_plan_prices").select("plan_id").eq("stripe_price_id", priceId).maybeSingle();
  if (historyError) throw new Error(`Price history lookup failed: ${historyError.message}`);
  if (historical?.plan_id) return historical.plan_id;
  const { data, error } = await supabase
    .from("subscription_plans")
    .select("id")
    .or(
      `stripe_price_id_usd.eq.${priceId},stripe_price_id_bdt.eq.${priceId},stripe_price_id_usd_annual.eq.${priceId},stripe_price_id_bdt_annual.eq.${priceId}`,
    )
    .limit(1)
    .maybeSingle();
  if (error) throw new Error(`Plan lookup failed: ${error.message}`);
  return data?.id ?? null;
}

// ─── Main Handler ───────────────────────────────────────────
// This function is called by the app after a successful checkout to ensure
// the subscription is synchronized — even if the webhook failed.
// It acts as a self-healing mechanism that bypasses webhook timing issues.
Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: CORS_HEADERS });
  }
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405, headers: CORS_HEADERS });
  }

  // 1. Authenticate user
  const supabase = createClient(supabaseUrl, supabaseServiceKey);
  const signedIn = await bearerUser(req, supabase, jsonResponder(JSON_HEADERS));
  if (signedIn instanceof Response) return signedIn;
  const { id: userId, email } = signedIn;

  // Every call reaches Stripe, whose rate limit is shared by the whole
  // account; one looping client must not be able to starve checkout.
  const { data: waitSeconds, error: throttleError } = await supabase.rpc(
    "throttle_user_action",
    { p_user_id: userId, p_action: "sync-subscription", p_min_interval_seconds: 3 },
  );
  if (throttleError) {
    console.error("throttle_user_action failed:", throttleError.message);
  } else if (typeof waitSeconds === "number" && waitSeconds > 0) {
    return new Response(
      JSON.stringify({ error: "Please wait a moment and try again.", retry_after_seconds: waitSeconds }),
      {
        status: 429,
        headers: { ...CORS_HEADERS, "Content-Type": "application/json", "Retry-After": String(waitSeconds) },
      },
    );
  }
  console.log("sync-subscription called");

  try {
    // 2. Get the user's current subscription row from DB
    const { data: existingSub, error: subError } = await supabase
      .from("user_subscriptions")
      .select("plan_id, stripe_customer_id, stripe_subscription_id, status")
      .eq("user_id", userId)
      .maybeSingle();

    if (subError) {
      throw new Error(`DB lookup failed: ${subError.message}`);
    }

    let stripeCustomerId: string | null = existingSub?.stripe_customer_id ?? null;

    // 3. If no stripe_customer_id in DB, search Stripe by email
    if (!stripeCustomerId) {
      console.log("No stripe_customer_id found, searching Stripe by email");
      const customers = await stripeGet(`/customers?email=${encodeURIComponent(email)}&limit=5`);
      if (customers.data && customers.data.length > 0) {
        // Find the customer whose metadata matches our user
        const matched = customers.data.find(
          (c: any) => c.metadata?.supabase_user_id === userId
        );
        if (matched) {
          stripeCustomerId = matched.id;
          console.log("Found Stripe customer by verified metadata");
        }
      }
    }

    if (!stripeCustomerId) {
      // No Stripe customer exists yet — user has never initiated a checkout
      return new Response(
        JSON.stringify({
          synced: false,
          plan_id: existingSub?.plan_id ?? "free",
          message: "No Stripe customer found for this user",
        }),
        { status: 200, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } },
      );
    }

    // 4. Every Meeting Flow subscription on this customer, ended ones
    //    included (the list omits canceled ones unless asked). The Stripe
    //    account also bills another product; its subscriptions are skipped.
    const listed = await stripeGet(
      `/subscriptions?customer=${stripeCustomerId}&status=all&limit=20&expand[]=data.latest_invoice`,
    );
    const ours: { sub: any; planId: string }[] = [];
    for (const sub of listed.data ?? []) {
      const priceId = sub.items?.data?.[0]?.price?.id;
      const planId = typeof priceId === "string" ? await planIdForPrice(supabase, priceId) : null;
      if (planId) ours.push({ sub, planId });
    }

    const live = ours.find(({ sub }) => sub.status === "active") ??
      ours.find(({ sub }) => ["trialing", "past_due"].includes(sub.status));
    // No live subscription: reconcile the one the account is recorded on, so a
    // cancellation whose webhook never arrived still ends the paid plan.
    const recorded = live ?? ours.find(({ sub }) => sub.id === existingSub?.stripe_subscription_id);

    if (!recorded) {
      console.log("No Meeting Flow subscription found in Stripe");
      return new Response(
        JSON.stringify({
          synced: false,
          plan_id: existingSub?.plan_id ?? "free",
          message: "No active Stripe subscription found",
        }),
        { status: 200, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } },
      );
    }

    const stripeSub = recorded.sub;
    // The webhook validates promo reservations before granting; a manual sync must
    // not be the path that skips that.
    if (deferToWebhook(stripeSub, existingSub?.stripe_subscription_id)) {
      return new Response(
        JSON.stringify({
          synced: false,
          plan_id: existingSub?.plan_id ?? "free",
          message: "Your promotional subscription is activated as soon as Stripe confirms it. Check again in a minute.",
        }),
        { status: 200, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } },
      );
    }
    const ended = ["canceled", "incomplete_expired"].includes(stripeSub.status);
    const plan = { id: ended ? "free" : recorded.planId };

    // Use the same monotonic ledger as Stripe webhooks. A manual sync must
    // never resurrect a subscription after a newer cancellation/downgrade.
    const period = subscriptionPeriod(stripeSub);
    const eventCreated = Number(
      (ended ? stripeSub.ended_at ?? stripeSub.canceled_at : null) ??
        stripeSub.latest_invoice?.created ?? stripeSub.created ?? 0,
    );
    if (!Number.isFinite(eventCreated) || eventCreated <= 0) {
      throw new Error(`Stripe subscription ${stripeSub.id} has no trustworthy event cursor`);
    }
    const { error: applyError } = await supabase.rpc("apply_stripe_subscription_event", {
      p_event_id: `manual-sync:${stripeSub.id}:${stripeSub.status}:${eventCreated}`,
      p_event_type: "subscription.manual_sync",
      p_event_created: eventCreated,
      p_object_id: stripeSub.id,
      p_user_id: userId,
      p_plan_id: plan.id,
      p_status: stripeSub.status,
      p_stripe_customer_id: stripeCustomerId,
      p_stripe_subscription_id: stripeSub.id,
      p_current_period_start: period.current_period_start,
      p_current_period_end: period.current_period_end,
      p_cancel_at_period_end: ended ? false : stripeSub.cancel_at_period_end ?? false,
    });

    if (applyError) {
      throw new Error(`DB subscription event apply failed: ${applyError.message}`);
    }

    console.log(`sync-subscription synced to plan=${plan.id} status=${stripeSub.status}`);

    return new Response(
      JSON.stringify({
        synced: true,
        plan_id: plan.id,
        status: stripeSub.status,
        stripe_subscription_id: stripeSub.id,
        current_period_end: period.current_period_end,
      }),
      { status: 200, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } },
    );
  } catch (err) {
    const errMsg = err instanceof Error ? err.message : String(err);
    console.error("sync-subscription error:", errMsg);
    const status = isOutboundRequestTimeout(err) ? 504 : 500;
    return new Response(
      JSON.stringify({ error: "Subscription sync failed" }),
      { status, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } },
    );
  }
});
