import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  fetchWithDeadline,
  isOutboundRequestTimeout,
} from "../_shared/outbound-fetch.ts";
import {
  meetingFlowPortalConfiguration,
  type PortalPurpose,
} from "../_shared/stripe-portal.ts";
import { changePageUrl } from "../_shared/subscription-changes.ts";
import { ensureWinbackCoupon, winbackEligibility } from "../_shared/stripe-winback.ts";

// ─── Environment ────────────────────────────────────────────
const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const stripeSecretKey = Deno.env.get("STRIPE_SECRET_KEY")!;
const stripeApiVersion = Deno.env.get("STRIPE_API_VERSION") || "2026-02-25.clover";
const STRIPE_API_DEADLINE_MS = 15_000;

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

// ─── Stripe API Helper ──────────────────────────────────────
async function stripePost(
  path: string,
  params: Record<string, string>,
  idempotencyKey?: string,
): Promise<any> {
  const body = new URLSearchParams(params);
  const res = await fetchWithDeadline(`https://api.stripe.com/v1${path}`, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${stripeSecretKey}`,
      "Content-Type": "application/x-www-form-urlencoded",
      "Stripe-Version": stripeApiVersion,
      ...(idempotencyKey ? { "Idempotency-Key": idempotencyKey } : {}),
    },
    body: body.toString(),
  }, STRIPE_API_DEADLINE_MS);
  const data = await res.json();
  if (!res.ok) {
    throw new Error(
      `Stripe API error (${res.status}): ${data.error?.message || JSON.stringify(data)}`,
    );
  }
  return data;
}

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
      `Stripe API error (${res.status}): ${data.error?.message || JSON.stringify(data)}`,
    );
  }
  return data;
}

async function portalConfigurationParam(
  supabase: any,
  purpose: PortalPurpose = "manage",
): Promise<Record<string, string>> {
  const id = await meetingFlowPortalConfiguration(supabase, stripeGet, stripePost, purpose);
  return id ? { configuration: id } : {};
}

const LIVE_STATUSES = new Set(["active", "trialing", "past_due"]);

/**
 * The cancellation deep link, carrying the one-time win-back offer when the
 * subscription qualifies. A subscription already set to end opens the portal
 * on the cancel configuration instead, where it can be renewed.
 */
async function cancellationSessionParams(
  supabase: any,
  userId: string,
  subscriptionId: string,
  returnUrl: string,
): Promise<Record<string, string> | { error: string; status: number }> {
  const subscription = await stripeGet(`/subscriptions/${subscriptionId}`);
  if (!LIVE_STATUSES.has(subscription?.status)) {
    return { error: "There is no active subscription to cancel.", status: 404 };
  }
  if (subscription.schedule) return { __change_url: changePageUrl(undefined, false, true, userId) };
  const configuration = await portalConfigurationParam(supabase, "cancel");
  if (subscription.cancel_at_period_end) return configuration;

  const params: Record<string, string> = {
    ...configuration,
    "flow_data[type]": "subscription_cancel",
    "flow_data[subscription_cancel][subscription]": subscriptionId,
    "flow_data[after_completion][type]": "redirect",
    "flow_data[after_completion][redirect][return_url]": returnUrl,
  };

  if (winbackEligibility(subscription).eligible) {
    try {
      const coupon = await ensureWinbackCoupon(supabase, stripeGet, stripePost);
      const { data: offered, error } = await supabase.rpc("claim_winback_offer", {
        p_user_id: userId,
        p_subscription_id: subscriptionId,
        p_coupon_id: coupon,
      });
      if (error) throw new Error(error.message);
      if (offered === true) {
        params["flow_data[subscription_cancel][retention][type]"] = "coupon_offer";
        params["flow_data[subscription_cancel][retention][coupon_offer][coupon]"] = coupon;
      }
    } catch (err) {
      // Cancelling must never depend on the offer being available.
      console.error("Win-back offer unavailable:", String(err));
    }
  }
  return params;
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
    if (url.protocol === "meetingflow:" && url.hostname === "settings" && url.pathname === "") {
      return true;
    }
    if (
      url.protocol === "http:" &&
      (url.hostname === "localhost" || url.hostname === "127.0.0.1")
    ) {
      return true;
    }
    const configuredOrigins = [
      Deno.env.get("SITE_URL") || "",
      ...(Deno.env.get("CHECKOUT_RETURN_ORIGINS") || "").split(","),
    ].flatMap((entry) => {
      try {
        return entry.trim() ? [new URL(entry.trim()).origin] : [];
      } catch {
        return [];
      }
    });
    return url.protocol === "https:" && configuredOrigins.includes(url.origin);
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
    const { userId } = authResult;

    // 2. Parse request body
    const { return_url = "meetingflow://settings", flow } = await req.json();
    if (!isAllowedReturnUrl(return_url)) {
      return new Response(JSON.stringify({ error: "Invalid portal return URL" }), {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    // 3. Look up existing Stripe customer ID
    const supabase = createClient(supabaseUrl, supabaseServiceKey);

    // Every call reaches Stripe, whose rate limit is shared by the whole
    // account; one looping client must not be able to starve checkout.
    const { data: waitSeconds, error: throttleError } = await supabase.rpc(
      "throttle_user_action",
      { p_user_id: userId, p_action: "create-portal", p_min_interval_seconds: 3 },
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
    const { data: existingSub, error } = await supabase
      .from("user_subscriptions")
      .select("stripe_customer_id, stripe_subscription_id")
      .eq("user_id", userId)
      .limit(1)
      .single();

    if (error || !existingSub?.stripe_customer_id) {
      return new Response(
        JSON.stringify({
          error: "No active subscription found. Please subscribe first.",
        }),
        {
          status: 404,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    // 4. Create Stripe Customer Portal Session
    let sessionParams: Record<string, string>;
    if (flow === "cancel") {
      if (!existingSub.stripe_subscription_id) {
        return new Response(
          JSON.stringify({ error: "There is no active subscription to cancel." }),
          { status: 404, headers: { ...corsHeaders, "Content-Type": "application/json" } },
        );
      }
      const cancelParams = await cancellationSessionParams(
        supabase,
        userId,
        existingSub.stripe_subscription_id,
        return_url,
      );
      if ("error" in cancelParams) {
        return new Response(JSON.stringify({ error: cancelParams.error }), {
          status: Number(cancelParams.status),
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        });
      }
      if (cancelParams.__change_url) return new Response(JSON.stringify({ url: cancelParams.__change_url }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
      sessionParams = cancelParams;
    } else {
      sessionParams = await portalConfigurationParam(supabase);
    }
    const portalSession = await stripePost(
      "/billing_portal/sessions",
      {
        customer: existingSub.stripe_customer_id,
        return_url: return_url,
        ...sessionParams,
      },
    );

    // 5. Return portal URL
    return new Response(JSON.stringify({ url: portalSession.url }), {
      status: 200,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  } catch (err) {
    const errMsg = err instanceof Error ? err.message : String(err);
    console.error("Portal creation error:", errMsg);
    return new Response(
      JSON.stringify({
        error: "Portal creation failed",
      }),
      {
        status: isOutboundRequestTimeout(err) ? 504 : 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      },
    );
  }
});
