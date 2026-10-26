import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  fetchWithDeadline,
  isOutboundRequestTimeout,
} from "../_shared/outbound-fetch.ts";
import { changePageUrl, deferredPlanChange } from "../_shared/subscription-changes.ts";
import { meetingFlowPortalConfiguration } from "../_shared/stripe-portal.ts";
import { CREDIT_PACKS_NEED_PLAN } from "../_shared/credit-pack-purchases.ts";
import {
  checkoutIntentFingerprint,
  resolveCheckoutRequestId,
  stripeIdempotencyKey,
} from "./security.ts";

// ─── Environment ────────────────────────────────────────────
const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const stripeSecretKey = Deno.env.get("STRIPE_SECRET_KEY")!;
const stripeApiVersion = Deno.env.get("STRIPE_API_VERSION") ||
  "2026-02-25.clover";
const STRIPE_API_DEADLINE_MS = 15_000;

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

// ─── Stripe API Helper ──────────────────────────────────────
class StripeRequestError extends Error {
  constructor(message: string, readonly definitivelyRejected: boolean) { super(message); }
}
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
    throw new StripeRequestError(
      `Stripe API error (${res.status}): ${
        data.error?.message || JSON.stringify(data)
      }`, res.status === 400 && data.error?.type === "invalid_request_error",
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
      `Stripe API error (${res.status}): ${
        data.error?.message || JSON.stringify(data)
      }`,
    );
  }
  return data;
}

async function ensureCreditPackPrice(
  supabase: any,
  pack: { id: string; name: string; price_usd_cents: number },
  existingPriceID: string | null,
): Promise<string> {
  let productID: string;
  if (existingPriceID) {
    const existingPrice = await stripeGet(`/prices/${existingPriceID}`);
    if (
      existingPrice.unit_amount === pack.price_usd_cents && existingPrice.active
    ) {
      return existingPrice.id;
    }
    if (typeof existingPrice.product !== "string" || !existingPrice.product) {
      throw new Error("Existing credit pack price has no Stripe product");
    }
    productID = existingPrice.product;
  } else {
    const product = await stripePost("/products", {
      name: `Meeting Flow ${pack.name} Credit Pack`,
      "metadata[purchase_type]": "credit_pack",
      "metadata[pack_id]": pack.id,
    }, `meeting-flow-pack-product-${pack.id}-v1`);
    productID = product.id;
  }

  // Stripe prices are immutable. A changed database amount must create a new
  // price under the existing product, then atomically become checkout's source
  // of truth; reusing the old id would charge the stale amount.
  const price = await stripePost("/prices", {
    product: productID,
    currency: "usd",
    unit_amount: String(pack.price_usd_cents),
    "metadata[purchase_type]": "credit_pack",
    "metadata[pack_id]": pack.id,
  }, `meeting-flow-pack-price-${pack.id}-${pack.price_usd_cents}-v1`);
  const { error } = await supabase
    .from("credit_packs")
    .update({
      stripe_price_id_usd: price.id,
      updated_at: new Date().toISOString(),
    })
    .eq("id", pack.id);
  if (error) {
    throw new Error(`Could not store credit pack price: ${error.message}`);
  }
  return price.id;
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

// ─── Billing region ─────────────────────────────────────────
//
// Every checkout is global and priced in USD. Bangladesh (BDT) pricing and the
// geo-IP plumbing that selected it were removed on 2026-09-27; the only BDT
// subscription left is grandfathered on its existing Stripe price, which the
// webhook still maps to its plan.

const LIVE_SUBSCRIPTION_STATUSES = new Set([
  "active",
  "trialing",
  "past_due",
  "unpaid",
]);

async function resolveBillingRegion(
  supabase: any,
  userId: string,
): Promise<{ country: string | null; currency: "USD" }> {
  const { data: profile } = await supabase
    .from("profiles")
    .select("country_code")
    .eq("id", userId)
    .maybeSingle();
  const country = typeof profile?.country_code === "string"
    ? profile.country_code.trim().toUpperCase() || null
    : null;
  return { country, currency: "USD" };
}

function configuredCheckoutOrigins(): Set<string> {
  const configured = [
    Deno.env.get("SITE_URL") || "",
    ...(Deno.env.get("CHECKOUT_RETURN_ORIGINS") || "").split(","),
  ];

  return new Set(
    configured
      .map((value) => value.trim())
      .filter(Boolean)
      .flatMap((value) => {
        try {
          return [new URL(value).origin];
        } catch {
          return [];
        }
      }),
  );
}

function isAllowedReturnUrl(value: string): boolean {
  try {
    const url = new URL(value);
    if (
      url.protocol === "meetingflow:" &&
      url.hostname === "subscription" &&
      (url.pathname === "/success" || url.pathname === "/cancel")
    ) {
      return true;
    }
    if (
      url.protocol === "http:" &&
      (url.hostname === "localhost" || url.hostname === "127.0.0.1")
    ) {
      return true;
    }
    return url.protocol === "https:" &&
      configuredCheckoutOrigins().has(url.origin);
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
    return new Response("Method not allowed", {
      status: 405,
      headers: corsHeaders,
    });
  }

  try {
    // 1. Authenticate
    const authResult = await authenticateUser(req);
    if (authResult instanceof Response) return authResult;
    const { userId, email } = authResult;

    // 2. Parse request body
    // `currency` is intentionally absent: it is resolved server-side below,
    // and a client-supplied value is ignored even if one is sent.
    const {
      plan_id,
      pack_id,
      billing_interval = "monthly",
      promo_code,
      request_id,
      expected_price_usd_cents,
      success_url = "meetingflow://subscription/success",
      cancel_url = "meetingflow://subscription/cancel",
    } = await req.json();

    if ((!plan_id && !pack_id) || (plan_id && pack_id)) {
      return new Response(
        JSON.stringify({ error: "Provide exactly one plan_id or pack_id" }),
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
    let promoReservationId: string | null = null;
    const isAnnual = billing_interval === "annual";
    const region = await resolveBillingRegion(supabase, userId);
    const normalizedCurrency = region.currency;
    const isPack = typeof pack_id === "string" && pack_id.length > 0;
    if (isPack) {
      // Boost packs top up a paid plan; they are not a cheaper way around one.
      const { data: canBuy, error: canBuyError } = await supabase.rpc("can_buy_credit_packs", { p_user_id: userId });
      if (canBuyError) throw new Error("Could not check credit pack eligibility");
      if (canBuy !== true) {
        return new Response(
          JSON.stringify({ error: CREDIT_PACKS_NEED_PLAN, code: "subscription_required" }),
          { status: 403, headers: { ...corsHeaders, "Content-Type": "application/json" } },
        );
      }
    }
    const normalizedPromoCode = typeof promo_code === "string"
      ? promo_code.trim().toUpperCase()
      : "";
    const intentMaterial = JSON.stringify({
      userId,
      plan_id: plan_id ?? null,
      pack_id: pack_id ?? null,
      billing_interval,
      promo_code: normalizedPromoCode,
      success_url,
      cancel_url,
      currency: normalizedCurrency,
      ...(expected_price_usd_cents === undefined ? {} : { expected_price_usd_cents }),
    });
    const requestId = await resolveCheckoutRequestId(
      request_id,
      intentMaterial,
    );
    const intentFingerprint = await checkoutIntentFingerprint({
      userId,
      plan_id: plan_id ?? null,
      pack_id: pack_id ?? null,
      billing_interval,
      promo_code: normalizedPromoCode,
      success_url,
      cancel_url,
      currency: normalizedCurrency,
      ...(expected_price_usd_cents === undefined ? {} : { expected_price_usd_cents }),
    });

    // Determine which column to read
    let priceColumn: string;
    if (isPack) {
      priceColumn = "stripe_price_id_usd";
    } else if (isAnnual) {
      priceColumn = "stripe_price_id_usd_annual";
    } else {
      priceColumn = "stripe_price_id_usd";
    }

    const productTable = isPack ? "credit_packs" : "subscription_plans";
    const productId = isPack ? pack_id : plan_id;
    const selectColumns = isPack
      ? `id, name, credits, price_usd_cents, ${priceColumn}`
      : `id, name, price_usd_cents, price_usd_annual_cents, ${priceColumn}`;
    const { data: productData, error: productError } = await supabase
      .from(productTable)
      .select(selectColumns)
      .eq("id", productId)
      .eq("is_active", true)
      .single();
    // The catalog projection depends on the server-selected product table.
    const product = productData as unknown as { id: string; name: string; credits?: number; price_usd_cents: number;
      price_usd_annual_cents?: number; stripe_price_id_usd?: string | null; stripe_price_id_usd_annual?: string | null } | null;

    if (productError || !product) {
      return new Response(
        JSON.stringify({
          error: `${isPack ? "Credit pack" : "Plan"} '${productId}' not found`,
        }),
        {
          status: 404,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    const publishedAmount = isAnnual && !isPack ? product.price_usd_annual_cents : product.price_usd_cents;
    if (expected_price_usd_cents !== undefined &&
        (!Number.isSafeInteger(expected_price_usd_cents) || expected_price_usd_cents !== publishedAmount)) {
      return new Response(JSON.stringify({ error: "This price changed. Reload Billing before continuing." }), { status: 409, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }

    let stripePriceId = product[priceColumn as "stripe_price_id_usd" | "stripe_price_id_usd_annual"];
    if (!stripePriceId && !isPack) {
      return new Response(
        JSON.stringify({
          error: `No Stripe price configured for plan '${productId}'`,
        }),
        {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    let promo: {
      id: string;
      stripe_coupon_id: string | null;
      discount_percent: number | null;
    } | null = null;

    if (normalizedPromoCode) {
      if (isPack) {
        return new Response(
          JSON.stringify({
            error: "Promo codes apply to subscriptions, not credit packs.",
          }),
          {
            status: 400,
            headers: { ...corsHeaders, "Content-Type": "application/json" },
          },
        );
      }

      const { data: candidate, error: promoError } = await supabase
        .from("promo_codes")
        .select(
          "id,discount_percent,valid_from,valid_until,max_redemptions,current_redemptions,applicable_plans,stripe_coupon_id,is_active",
        )
        .eq("code", normalizedPromoCode)
        .eq("is_active", true)
        .maybeSingle();

      if (promoError || !candidate) {
        return new Response(JSON.stringify({ error: "Invalid promo code." }), {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        });
      }

      const now = Date.now();
      const invalidReason =
        candidate.valid_from && new Date(candidate.valid_from).getTime() > now
          ? "Promo code is not active yet."
          : candidate.valid_until &&
              new Date(candidate.valid_until).getTime() < now
          ? "Promo code has expired."
          : candidate.max_redemptions != null &&
              Number(candidate.current_redemptions || 0) >=
                Number(candidate.max_redemptions)
          ? "Promo code has been fully redeemed."
          : Array.isArray(candidate.applicable_plans) &&
              candidate.applicable_plans.length > 0 &&
              !candidate.applicable_plans.includes(plan_id)
          ? "Promo code does not apply to this plan."
          : Number(candidate.discount_percent || 0) < 1 ||
              Number(candidate.discount_percent || 0) > 100
          ? "Promo code has no valid discount."
          : null;

      if (invalidReason) {
        return new Response(JSON.stringify({ error: invalidReason }), {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        });
      }

      const { data: priorRedemption } = await supabase
        .from("promo_redemptions")
        .select("id")
        .eq("user_id", userId)
        .eq("promo_code_id", candidate.id)
        .maybeSingle();
      if (priorRedemption) {
        return new Response(
          JSON.stringify({ error: "You have already used this code." }),
          {
            status: 400,
            headers: { ...corsHeaders, "Content-Type": "application/json" },
          },
        );
      }

      promo = {
        id: candidate.id,
        stripe_coupon_id: candidate.stripe_coupon_id as string | null,
        discount_percent: candidate.discount_percent,
      };
    }

    const { data: admissionRows, error: admissionError } = await supabase.rpc(
      "claim_checkout_intent",
      {
        p_user_id: userId,
        p_request_id: requestId,
        p_intent_fingerprint: intentFingerprint,
      },
    );
    if (admissionError) {
      console.error("Checkout admission failed:", admissionError.message);
      return new Response(
        JSON.stringify({
          error: "Checkout admission is temporarily unavailable.",
        }),
        {
          status: 503,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }
    const admission = admissionRows?.[0];
    if (admission?.replay && admission.checkout_url) {
      return new Response(
        JSON.stringify({
          url: admission.checkout_url,
          session_id: admission.stripe_session_id,
        }),
        {
          status: 200,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }
    if (!admission?.allowed) {
      const isRateLimited = admission?.reason === "rate_limited";
      return new Response(
        JSON.stringify({
          error: isRateLimited
            ? "Too many checkout attempts. Please wait before trying again."
            : "Another checkout is already being prepared. Please try again shortly.",
          retry_after_seconds: admission?.retry_after_seconds ?? 30,
        }),
        {
          status: isRateLimited ? 429 : 409,
          headers: {
            ...corsHeaders,
            "Content-Type": "application/json",
            "Retry-After": String(admission?.retry_after_seconds ?? 30),
          },
        },
      );
    }
    if (typeof admission.promo_reservation_id === "string") {
      promoReservationId = admission.promo_reservation_id;
    }

    // No Stripe API call occurs before durable per-user admission above.
    if (isPack) {
      const { data: order, error: orderError } = await supabase.rpc("prepare_credit_pack_order", {
        p_user_id: userId, p_order_id: requestId, p_pack_id: product.id, p_source: "checkout",
        p_expected_amount: product.price_usd_cents, p_expected_credits: product.credits,
      });
      if (orderError || !order) throw new Error("Could not preserve the credit pack purchase contract");
      // Retries retain the original offer even when the catalogue was edited.
      product.name = order.pack_name;
      product.price_usd_cents = order.amount_cents;
      stripePriceId = await ensureCreditPackPrice(
        supabase,
        product,
        stripePriceId ?? null,
      );
    }
    if (!stripePriceId) {
      throw new Error("No Stripe price is configured for this checkout intent");
    }

    if (!isPack) {
      const price = await stripeGet(`/prices/${stripePriceId}`);
      const expectedAmount = isAnnual ? product.price_usd_annual_cents : product.price_usd_cents;
      if (!price.active || price.currency !== "usd" || price.unit_amount !== expectedAmount ||
          price.recurring?.interval !== (isAnnual ? "year" : "month") || price.recurring?.interval_count !== 1) {
        throw new Error("Stripe price does not match the published catalogue");
      }
    }

    if (promo) {
      let couponId = promo.stripe_coupon_id;
      if (couponId) {
        try {
          const existingCoupon = await stripeGet(`/coupons/${couponId}`);
          if (!existingCoupon.valid || existingCoupon.percent_off !== promo.discount_percent || existingCoupon.duration !== "once") couponId = null;
        } catch {
          couponId = null;
        }
      }
      if (!couponId) {
        const coupon = await stripePost(
          "/coupons",
          {
            percent_off: String(promo.discount_percent),
            duration: "once",
            name: `Meeting Flow ${normalizedPromoCode}`,
            "metadata[promo_code_id]": promo.id,
            "metadata[admin_code]": normalizedPromoCode,
          },
          `meeting-flow-promo-${promo.id}-${promo.discount_percent}-v1`,
        );
        couponId = coupon.id;
        const { error: couponStoreError } = await supabase
          .from("promo_codes")
          .update({ stripe_coupon_id: couponId })
          .eq("id", promo.id);
        if (couponStoreError) {
          throw new Error(
            `Could not store Stripe coupon: ${couponStoreError.message}`,
          );
        }
      }
      promo.stripe_coupon_id = couponId;
    }

    const completeIntent = async (session: { id: string; url: string }) => {
      const { data, error } = await supabase.rpc("complete_checkout_intent", {
        p_user_id: userId,
        p_request_id: requestId,
        p_intent_fingerprint: intentFingerprint,
        p_stripe_session_id: session.id,
        p_checkout_url: session.url,
      });
      if (error || data !== true) {
        throw new Error(
          `Could not store checkout result: ${
            error?.message ?? "intent not found"
          }`,
        );
      }
    };

    // 4. Find or create Stripe customer for this user
    let stripeCustomerId: string | null = null;

    // Check if user already has a Stripe customer ID and active subscription
    const { data: existingSub, error: subscriptionLookupError } = await supabase
      .from("user_subscriptions")
      .select("stripe_customer_id, stripe_subscription_id, status, plan_id")
      .eq("user_id", userId)
      .limit(1)
      .single();
    if (subscriptionLookupError || !existingSub) {
      throw new Error(
        `Subscription record unavailable: ${
          subscriptionLookupError?.message ?? "not found"
        }`,
      );
    }

    if (existingSub?.stripe_customer_id) {
      // Test accounts can retain a customer from a previous Stripe mode or
      // account. Validate it against the currently configured secret instead
      // of letting every future checkout fail with "No such customer".
      try {
        const customer = await stripeGet(
          `/customers/${existingSub.stripe_customer_id}`,
        );
        if (!customer.deleted) stripeCustomerId = customer.id;
      } catch {
        console.warn(
          "Stored Stripe customer is unavailable; creating a replacement",
        );
      }
    }

    if (stripeCustomerId) {
      // If they already have a live subscription, redirect to Customer Portal to upgrade/downgrade
      // rather than creating a duplicate subscription. `past_due` and `unpaid`
      // count: that customer needs to fix a card, and a fresh checkout would
      // bill them twice once the old invoice's retry succeeds.
      if (
        !isPack && existingSub.stripe_subscription_id &&
        LIVE_SUBSCRIPTION_STATUSES.has(existingSub.status)
      ) {
        if (promo) return new Response(JSON.stringify({ error: "Promo codes apply to new subscriptions only. Manage your existing subscription without a promo code." }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
        const currentSubscription = await stripeGet(`/subscriptions/${existingSub.stripe_subscription_id}`);
        const currentItem = currentSubscription.items?.data?.[0];
        const { data: currentIdentity } = await supabase.from("subscription_plan_prices").select("plan_id").eq("stripe_price_id", currentItem?.price?.id).maybeSingle();
        const { data: currentPlan } = await supabase.from("subscription_plans").select("credit_limit").eq("id", currentIdentity?.plan_id).single();
        const { data: targetPlan } = await supabase.from("subscription_plans").select("credit_limit").eq("id", plan_id).single();
        const targetPrice = await stripeGet(`/prices/${stripePriceId}`);
        if (!currentItem || !currentPlan || !targetPlan || currentSubscription.items.data.length !== 1) throw new Error("Subscription could not be identified");
        if (currentSubscription.schedule || currentSubscription.cancel_at_period_end || deferredPlanChange(currentItem.price, targetPrice, currentPlan.credit_limit, targetPlan.credit_limit)) {
          // All clients use the same authenticated confirmation page. The
          // current paid tier stays in place until Stripe changes its price.
          const result = { id: `change_${requestId}`, url: changePageUrl(plan_id, isAnnual, false, userId) };
          await completeIntent(result);
          return new Response(JSON.stringify({ url: result.url, session_id: result.id }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
        }
        const upgradeConfig = await meetingFlowPortalConfiguration(supabase, stripeGet, stripePost, "upgrade", stripePriceId!);
        if (!upgradeConfig) throw new Error("Plan change portal unavailable");
        const portalSession = await stripePost(
          "/billing_portal/sessions",
          {
            customer: stripeCustomerId!,
            return_url: cancel_url, // return to the app's cancel/settings url
            configuration: upgradeConfig,
            "flow_data[type]": "subscription_update_confirm",
            "flow_data[subscription_update_confirm][subscription]": currentSubscription.id,
            "flow_data[subscription_update_confirm][items][0][id]": currentItem.id,
            "flow_data[subscription_update_confirm][items][0][price]": stripePriceId!,
            "flow_data[subscription_update_confirm][items][0][quantity]": "1",
          },
          await stripeIdempotencyKey(
            "portal",
            userId,
            requestId,
            intentFingerprint,
          ),
        );
        await completeIntent(portalSession);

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
      const customer = await stripePost(
        "/customers",
        {
          email,
          "metadata[supabase_user_id]": userId,
          "metadata[checkout_request_id]": requestId,
        },
        await stripeIdempotencyKey(
          "customer",
          userId,
          requestId,
          intentFingerprint,
        ),
      );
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
        throw new Error(
          `Failed to pre-store stripe_customer_id: ${updateError.message}`,
        );
      } else {
        console.log("Pre-stored stripe_customer_id for checkout user");
      }
    }

    // Reserve the promo slot immediately before creating the Stripe session.
    // The earlier catalog reads are only advisory and can race with another
    // checkout; the RPC locks the promo row and counts live reservations.
    if (!isPack && promo && !promoReservationId) {
      const { data: reservationId, error: reservationError } = await supabase
        .rpc(
          "reserve_promo_redemption",
          {
            p_user_id: userId,
            p_promo_code_id: promo.id,
            p_plan_id: plan_id,
          },
        );
      if (reservationError) {
        console.error("Promo reservation failed:", reservationError.message);
        return new Response(
          JSON.stringify({
            error: "Promo redemption is temporarily unavailable.",
          }),
          {
            status: 503,
            headers: { ...corsHeaders, "Content-Type": "application/json" },
          },
        );
      }
      if (typeof reservationId !== "string" || reservationId.length === 0) {
        return new Response(
          JSON.stringify({ error: "Promo code is no longer available." }),
          {
            status: 409,
            headers: { ...corsHeaders, "Content-Type": "application/json" },
          },
        );
      }
      promoReservationId = reservationId;
      const { data: storedReservation, error: reservationStoreError } =
        await supabase.rpc(
          "set_checkout_intent_promo_reservation",
          {
            p_user_id: userId,
            p_request_id: requestId,
            p_intent_fingerprint: intentFingerprint,
            p_promo_reservation_id: promoReservationId,
          },
        );
      if (reservationStoreError || storedReservation !== true) {
        // No session creation has been attempted yet.
        await supabase.rpc("release_promo_redemption_reservation", { p_reservation_id: promoReservationId });
        throw new Error(
          `Could not bind promo reservation to checkout intent: ${
            reservationStoreError?.message ?? "intent not found"
          }`,
        );
      }
    }

    // 5. Create Stripe Checkout Session
    const sessionParams: Record<string, string> = {
      mode: isPack ? "payment" : "subscription",
      customer: stripeCustomerId!,
      client_reference_id: userId, // Always set — used as primary user lookup in webhook
      "line_items[0][price]": stripePriceId,
      "line_items[0][quantity]": "1",
      success_url: success_url,
      cancel_url: cancel_url,
      // Stamped on every session so the webhook can check the payment against
      // the region this checkout was priced for.
      "metadata[region_country]": region.country ?? "",
      "metadata[region_currency]": normalizedCurrency,
      "metadata[checkout_request_id]": requestId,
    };

    if (isPack) {
      sessionParams["metadata[order_id]"] = requestId;
      sessionParams["metadata[purchase_type]"] = "credit_pack";
      sessionParams["metadata[pack_id]"] = pack_id;
      sessionParams["metadata[supabase_user_id]"] = userId;
      sessionParams["metadata[currency]"] = normalizedCurrency;
      sessionParams["payment_intent_data[metadata][purchase_type]"] =
        "credit_pack";
      sessionParams["payment_intent_data[metadata][pack_id]"] = pack_id;
      sessionParams["payment_intent_data[metadata][order_id]"] = requestId;
      sessionParams["payment_intent_data[metadata][supabase_user_id]"] = userId;
    } else if (promo?.stripe_coupon_id) {
      sessionParams["discounts[0][coupon]"] = promo.stripe_coupon_id;
      sessionParams["metadata[promo_code_id]"] = promo.id;
      sessionParams["metadata[promo_code]"] = normalizedPromoCode;
      sessionParams["metadata[promo_reservation_id]"] = promoReservationId!;
      sessionParams["subscription_data[metadata][promo_code_id]"] = promo.id;
      sessionParams["subscription_data[metadata][promo_reservation_id]"] = promoReservationId!;
      // Stripe's expiry event, not a local timer, releases this reservation.
    }

    // Subscription discounts are supported. Pack grants use a fixed
    // price-to-credit ratio, so accepting an unrelated promo would break the
    // margin contract and the webhook's exact-amount verification.
    // Admin codes are validated here before checkout; Stripe-hosted code entry
    // would bypass per-account eligibility and reservation limits.

    let checkoutSession;
    try { checkoutSession = await stripePost(
      "/checkout/sessions",
      sessionParams,
      await stripeIdempotencyKey(
        "checkout",
        userId,
        requestId,
        intentFingerprint,
      ),
    ); } catch (error) {
      if (promoReservationId && error instanceof StripeRequestError && error.definitivelyRejected) {
        const { error: releaseError } = await supabase.rpc("release_uncreated_checkout_promo", {
          p_user_id: userId, p_request_id: requestId, p_intent_fingerprint: intentFingerprint,
        });
        if (releaseError) console.error("Uncreated promo reconciliation failed:", releaseError.message);
      }
      throw error;
    }
    await completeIntent(checkoutSession);
    // The Stripe session now owns the reservation via metadata. Keep the
    // reservation if the response path fails after Stripe accepts the
    // request; a transport error can be ambiguous. Only confirmed provider
    // expiry/failure or reconciliation may release a payable reservation.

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
        status: isOutboundRequestTimeout(err) ? 504 : 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      },
    );
  }
});
