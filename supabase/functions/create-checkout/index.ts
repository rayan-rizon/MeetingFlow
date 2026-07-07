import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

// ─── Environment ────────────────────────────────────────────
const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const stripeSecretKey = Deno.env.get("STRIPE_SECRET_KEY")!;
const stripeApiVersion = Deno.env.get("STRIPE_API_VERSION") || "2026-02-25.clover";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

// ─── Stripe API Helper ──────────────────────────────────────
async function stripePost(
  path: string,
  params: Record<string, string>,
): Promise<any> {
  const body = new URLSearchParams(params);
  const res = await fetch(`https://api.stripe.com/v1${path}`, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${stripeSecretKey}`,
      "Content-Type": "application/x-www-form-urlencoded",
      "Stripe-Version": stripeApiVersion,
    },
    body: body.toString(),
  });
  const data = await res.json();
  if (!res.ok) {
    throw new Error(
      `Stripe API error (${res.status}): ${data.error?.message || JSON.stringify(data)}`,
    );
  }
  return data;
}

// ─── Authenticate user via Supabase JWT ─────────────────────
async function authenticateUser(
  req: Request,
): Promise<{ userId: string; email: string } | Response> {
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) {
    return new Response(JSON.stringify({ error: "Missing authorization" }), {
      status: 401,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }

  const supabase = createClient(supabaseUrl, supabaseServiceKey);
  const token = authHeader.replace("Bearer ", "");
  const {
    data: { user },
    error,
  } = await supabase.auth.getUser(token);

  if (error || !user) {
    return new Response(
      JSON.stringify({ error: "Invalid or expired token" }),
      {
        status: 401,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      },
    );
  }

  return { userId: user.id, email: user.email || "" };
}

function isAllowedReturnUrl(value: string): boolean {
  try {
    const url = new URL(value);
    if (url.protocol === "meetingflow:") return true;
    if (url.protocol === "https:") return true;
    if (
      url.protocol === "http:" &&
      (url.hostname === "localhost" || url.hostname === "127.0.0.1")
    ) {
      return true;
    }
    return false;
  } catch {
    return false;
  }
}

// ─── Main Handler ───────────────────────────────────────────
Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405, headers: corsHeaders });
  }

  try {
    // 1. Authenticate
    const authResult = await authenticateUser(req);
    if (authResult instanceof Response) return authResult;
    const { userId, email } = authResult;

    // 2. Parse request body
    const {
      plan_id,
      currency = "USD",
      billing_interval = "monthly",
      success_url = "meetingflow://subscription/success",
      cancel_url = "meetingflow://subscription/cancel",
    } = await req.json();

    if (!plan_id) {
      return new Response(
        JSON.stringify({ error: "plan_id is required" }),
        {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    if (!isAllowedReturnUrl(success_url) || !isAllowedReturnUrl(cancel_url)) {
      return new Response(
        JSON.stringify({ error: "Invalid checkout return URL" }),
        {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    // 3. Look up the stripe price ID from subscription_plans table
    const supabase = createClient(supabaseUrl, supabaseServiceKey);
    const isAnnual = billing_interval === "annual";
    const isBDT = currency.toUpperCase() === "BDT";

    // Determine which column to read
    let priceColumn: string;
    if (isAnnual) {
      priceColumn = isBDT
        ? "stripe_price_id_bdt_annual"
        : "stripe_price_id_usd_annual";
    } else {
      priceColumn = isBDT ? "stripe_price_id_bdt" : "stripe_price_id_usd";
    }

    const { data: plan, error: planError } = await supabase
      .from("subscription_plans")
      .select(`id, name, ${priceColumn}`)
      .eq("id", plan_id)
      .eq("is_active", true)
      .single();

    if (planError || !plan) {
      return new Response(
        JSON.stringify({ error: `Plan '${plan_id}' not found` }),
        {
          status: 404,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    const stripePriceId = plan[priceColumn];
    if (!stripePriceId) {
      return new Response(
        JSON.stringify({
          error: `No Stripe price configured for plan '${plan_id}' (${currency} ${billing_interval})`,
        }),
        {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    // 4. Find or create Stripe customer for this user
    let stripeCustomerId: string | null = null;

    // Check if user already has a Stripe customer ID and active subscription
    const { data: existingSub } = await supabase
      .from("user_subscriptions")
      .select("stripe_customer_id, stripe_subscription_id, status")
      .eq("user_id", userId)
      .limit(1)
      .single();

    if (existingSub?.stripe_customer_id) {
      stripeCustomerId = existingSub.stripe_customer_id;

      // If they already have an active subscription, redirect to Customer Portal to upgrade/downgrade
      // rather than creating a duplicate subscription
      if (existingSub.stripe_subscription_id && existingSub.status === "active") {
        const portalSession = await stripePost("/billing_portal/sessions", {
          customer: stripeCustomerId!,
          return_url: cancel_url, // return to the app's cancel/settings url
        });

        return new Response(
          JSON.stringify({
            url: portalSession.url,
            session_id: portalSession.id,
          }),
          {
            status: 200,
            headers: { ...corsHeaders, "Content-Type": "application/json" },
          },
        );
      }
    } else {
      // Create a new Stripe customer
      const customer = await stripePost("/customers", {
        email,
        "metadata[supabase_user_id]": userId,
      });
      stripeCustomerId = customer.id;
      console.log("Created Stripe customer for checkout user");

      // ── KEY FIX: Pre-store stripe_customer_id so the webhook can find this user ──
      // Without this, when the webhook fires customer.subscription.created,
      // it cannot look up the user and the subscription update silently fails.
      const { error: updateError } = await supabase
        .from("user_subscriptions")
        .update({
          stripe_customer_id: stripeCustomerId,
          updated_at: new Date().toISOString(),
        })
        .eq("user_id", userId);

      if (updateError) {
        console.error("Failed to pre-store stripe_customer_id:", updateError.message);
        // Non-fatal: webhook checkout.session.completed will still work via client_reference_id
      } else {
        console.log("Pre-stored stripe_customer_id for checkout user");
      }
    }

    // 5. Create Stripe Checkout Session
    const sessionParams: Record<string, string> = {
      mode: "subscription",
      customer: stripeCustomerId!,
      client_reference_id: userId, // Always set — used as primary user lookup in webhook
      "line_items[0][price]": stripePriceId,
      "line_items[0][quantity]": "1",
      success_url: success_url,
      cancel_url: cancel_url,
    };

    // Always allow users to enter promotion codes on the checkout page
    sessionParams["allow_promotion_codes"] = "true";

    const checkoutSession = await stripePost(
      "/checkout/sessions",
      sessionParams,
    );

    // 6. Return session URL
    return new Response(
      JSON.stringify({
        url: checkoutSession.url,
        session_id: checkoutSession.id,
      }),
      {
        status: 200,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      },
    );
  } catch (err) {
    const errMsg = err instanceof Error ? err.message : String(err);
    console.error("Checkout creation error:", errMsg);
    return new Response(
      JSON.stringify({
        error: "Checkout creation failed",
      }),
      {
        status: 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      },
    );
  }
});
