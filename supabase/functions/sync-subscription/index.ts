import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  fetchWithDeadline,
  isOutboundRequestTimeout,
} from "../_shared/outbound-fetch.ts";
import { subscriptionPeriod } from "../_shared/stripe-subscription.ts";

// ─── Environment ────────────────────────────────────────────
const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const stripeSecretKey = Deno.env.get("STRIPE_SECRET_KEY")!;
const stripeApiVersion = Deno.env.get("STRIPE_API_VERSION") || "2026-02-25.clover";
const STRIPE_API_DEADLINE_MS = 10_000;

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

// ─── Stripe API Helper ──────────────────────────────────────
async function stripeGet(path: string): Promise<any> {
  const res = await fetchWithDeadline(`https://api.stripe.com/v1${path}`, {
    headers: {
      Authorization: `Bearer ${stripeSecretKey}`,
      "Stripe-Version": stripeApiVersion,
    },
  }, STRIPE_API_DEADLINE_MS);
  const data = await res.json();
  if (!res.ok) {
    throw new Error(
      `Stripe GET ${path} error (${res.status}): ${data.error?.message || JSON.stringify(data)}`,
    );
  }
  return data;
}

// ─── Main Handler ───────────────────────────────────────────
// This function is called by the app after a successful checkout to ensure
// the subscription is synchronized — even if the webhook failed.
// It acts as a self-healing mechanism that bypasses webhook timing issues.
Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405, headers: corsHeaders });
  }

  // 1. Authenticate user
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) {
    return new Response(
      JSON.stringify({ error: "Missing authorization" }),
      { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  }

  const supabase = createClient(supabaseUrl, supabaseServiceKey);
  const token = authHeader.replace("Bearer ", "");
  const { data: { user }, error: authError } = await supabase.auth.getUser(token);

  if (authError || !user) {
    return new Response(
      JSON.stringify({ error: "Invalid or expired token" }),
      { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  }

  const userId = user.id;
  const email = user.email || "";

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
        headers: { ...corsHeaders, "Content-Type": "application/json", "Retry-After": String(waitSeconds) },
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
        { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    // 4. List active subscriptions for this customer from Stripe
    const subscriptions = await stripeGet(
      `/subscriptions?customer=${stripeCustomerId}&status=active&limit=5&expand[]=data.latest_invoice`,
    );
    let stripeSub = subscriptions.data?.[0] ?? null;

    if (!stripeSub) {
      // Check for trialing or past_due subscriptions
      const allSubs = await stripeGet(
        `/subscriptions?customer=${stripeCustomerId}&limit=10&expand[]=data.latest_invoice`,
      );
      stripeSub = allSubs.data?.find(
        (s: any) => ["active", "trialing", "past_due"].includes(s.status)
      ) ?? null;

      if (!stripeSub) {
        console.log("No active subscription found in Stripe");
        return new Response(
          JSON.stringify({
            synced: false,
            plan_id: existingSub?.plan_id ?? "free",
            message: "No active Stripe subscription found",
          }),
          { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
        );
      }
    }

    const priceId = stripeSub.items?.data?.[0]?.price?.id;
    if (!priceId) {
      throw new Error(`No price ID in subscription ${stripeSub.id}`);
    }

    // 5. Look up the plan in our DB
    const { data: plan, error: planError } = await supabase
      .from("subscription_plans")
      .select("id, name")
      .or(
        `stripe_price_id_usd.eq.${priceId},stripe_price_id_bdt.eq.${priceId},stripe_price_id_usd_annual.eq.${priceId},stripe_price_id_bdt_annual.eq.${priceId}`,
      )
      .limit(1)
      .single();

    if (planError || !plan) {
      throw new Error(`No plan found for Stripe price ID: ${priceId}`);
    }

    // Use the same monotonic ledger as Stripe webhooks. A manual sync must
    // never resurrect a subscription after a newer cancellation/downgrade.
    const period = subscriptionPeriod(stripeSub);
    const eventCreated = Number(stripeSub.latest_invoice?.created ?? stripeSub.created ?? 0);
    if (!Number.isFinite(eventCreated) || eventCreated <= 0) {
      throw new Error(`Stripe subscription ${stripeSub.id} has no trustworthy event cursor`);
    }
    const { error: applyError } = await supabase.rpc("apply_stripe_subscription_event", {
      p_event_id: `manual-sync:${stripeSub.id}:${eventCreated}`,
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
      p_cancel_at_period_end: stripeSub.cancel_at_period_end ?? false,
    });

    if (applyError) {
      throw new Error(`DB subscription event apply failed: ${applyError.message}`);
    }

    console.log(`sync-subscription synced to plan=${plan.id} (${plan.name})`);

    return new Response(
      JSON.stringify({
        synced: true,
        plan_id: plan.id,
        plan_name: plan.name,
        status: stripeSub.status,
        stripe_subscription_id: stripeSub.id,
        current_period_end: period.current_period_end,
      }),
      { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  } catch (err) {
    const errMsg = err instanceof Error ? err.message : String(err);
    console.error("sync-subscription error:", errMsg);
    const status = isOutboundRequestTimeout(err) ? 504 : 500;
    return new Response(
      JSON.stringify({ error: "Subscription sync failed" }),
      { status, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  }
});
