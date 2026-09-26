import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  fetchWithDeadline,
  isOutboundRequestTimeout,
} from "../_shared/outbound-fetch.ts";
import { meetingFlowPortalConfiguration } from "../_shared/stripe-portal.ts";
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
      `Stripe API error (${res.status}): ${
        data.error?.message || JSON.stringify(data)
      }`,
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
async function portalConfigurationParam(
  supabase: any,
): Promise<Record<string, string>> {
  const id = await meetingFlowPortalConfiguration(supabase, stripeGet, stripePost);
  return id ? { configuration: id } : {};
}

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
// Which price list a checkout runs against is decided here and nowhere else.
// The request body used to carry `currency`, and this function believed it —
// so any caller could ask for BDT and buy Starter for ৳499 instead of $9.99.
// Both Stripe price ids are live, so that was a real, working discount for
// anyone willing to edit a request.
//
// Nothing the caller sends is trusted now. In order of preference:
//
//   1. A country forwarded by our own web server, proven by a shared secret.
//      Vercel overwrites `x-vercel-ip-country` on every inbound request, so
//      the value the web server measured is one the browser could not forge.
//   2. `cf-ipcountry`, but only when GEO_TRUST_CF_HEADER says this function is
//      genuinely behind Cloudflare — Cloudflare replaces that header, anything
//      else forwards whatever the client typed.
//   3. The country already stored on the profile, which itself was written by
//      trusted code and is trigger-locked against the user.
//
// If none of those answer, the currency is USD. Defaulting to the higher price
// is the safe direction: the worst case is a Bangladeshi user paying the
// international rate until geo is available, not the reverse.
const LOCAL_CURRENCY: Record<string, string> = { BD: "BDT" };

const LIVE_SUBSCRIPTION_STATUSES = new Set([
  "active",
  "trialing",
  "past_due",
  "unpaid",
]);

function normalizeCountry(value: string | null | undefined): string | null {
  if (!value) return null;
  const country = value.trim().toUpperCase();
  if (!/^[A-Z]{2}$/.test(country) || country === "XX") return null;
  return country;
}

function trustedRequestCountry(req: Request): string | null {
  const forwardSecret = Deno.env.get("GEO_FORWARD_SECRET");
  const presented = req.headers.get("x-mf-geo-token");
  if (forwardSecret && presented && timingSafeEqual(forwardSecret, presented)) {
    const forwarded = normalizeCountry(req.headers.get("x-mf-geo-country"));
    if (forwarded) return forwarded;
  }

  if (Deno.env.get("GEO_TRUST_CF_HEADER") === "true") {
    const cf = normalizeCountry(req.headers.get("cf-ipcountry"));
    if (cf) return cf;
  }

  return null;
}

/** Constant-time compare so the shared secret cannot be probed byte by byte. */
function timingSafeEqual(a: string, b: string): boolean {
  const left = new TextEncoder().encode(a);
  const right = new TextEncoder().encode(b);
  if (left.length !== right.length) return false;
  let diff = 0;
  for (let i = 0; i < left.length; i++) diff |= left[i] ^ right[i];
  return diff === 0;
}

async function resolveBillingRegion(
  req: Request,
  supabase: any,
  userId: string,
): Promise<{ country: string | null; currency: "USD" | "BDT" }> {
  const measured = trustedRequestCountry(req);
  if (measured === "BD") {
    const currency = (LOCAL_CURRENCY[measured] ?? "USD") as "USD" | "BDT";
    // Write it back so the entitlement functions that read
    // `profiles.currency` (credit limits, model access) agree with what the
    // user is about to be charged in.
    const { error } = await supabase
      .from("profiles")
      .update({
        country_code: measured,
        currency,
        updated_at: new Date().toISOString(),
      })
      .eq("id", userId);
    if (error) {
      console.error("Could not persist billing region:", error.message);
    }
    return { country: measured, currency };
  }

  const { data: profile } = await supabase
    .from("profiles")
    .select("country_code,currency")
    .eq("id", userId)
    .maybeSingle();

  const stored = normalizeCountry(profile?.country_code);
  const currency = String(profile?.currency || "USD").toUpperCase() === "BDT"
    ? "BDT"
    : "USD";

  // A Bangladeshi account stays on its local price list when a VPN or travel
  // makes the current request look international. The webhook separately
  // verifies the billing-country evidence before granting a BDT purchase.
  if (currency === "BDT") return { country: stored, currency };

  // A non-Bangladesh geo signal never grants a local price and is deliberately
  // not persisted: it would erase a previously verified Bangladesh region.
  return { country: stored, currency };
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
    const region = await resolveBillingRegion(req, supabase, userId);
    const normalizedCurrency = region.currency;
    const isBDT = normalizedCurrency === "BDT";
    const isPack = typeof pack_id === "string" && pack_id.length > 0;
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
    });

    // Determine which column to read
    let priceColumn: string;
    if (isPack) {
      priceColumn = isBDT ? "stripe_price_id_bdt" : "stripe_price_id_usd";
    } else if (isAnnual) {
      priceColumn = isBDT
        ? "stripe_price_id_bdt_annual"
        : "stripe_price_id_usd_annual";
    } else {
      priceColumn = isBDT ? "stripe_price_id_bdt" : "stripe_price_id_usd";
    }

    const productTable = isPack ? "credit_packs" : "subscription_plans";
    const productId = isPack ? pack_id : plan_id;
    const selectColumns = isPack
      ? `id, name, price_usd_cents, ${priceColumn}`
      : `id, name, ${priceColumn}`;
    const { data: product, error: productError } = await supabase
      .from(productTable)
      .select(selectColumns)
      .eq("id", productId)
      .eq("is_active", true)
      .single();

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

    let stripePriceId = product[priceColumn];
    if (!stripePriceId && (isBDT || !isPack)) {
      return new Response(
        JSON.stringify({
          error: isBDT
            ? "Bangladesh checkout is prepared but will open after the local payment provider is connected."
            : `No Stripe price configured for ${
              isPack ? "credit pack" : "plan"
            } '${productId}'`,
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
    if (isPack && !isBDT) {
      stripePriceId = await ensureCreditPackPrice(
        supabase,
        product,
        stripePriceId ?? null,
      );
    }
    if (!stripePriceId) {
      throw new Error("No Stripe price is configured for this checkout intent");
    }

    if (promo) {
      let couponId = promo.stripe_coupon_id;
      if (couponId) {
        try {
          const existingCoupon = await stripeGet(`/coupons/${couponId}`);
          if (!existingCoupon.valid) couponId = null;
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
      .select("stripe_customer_id, stripe_subscription_id, status")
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
        const portalSession = await stripePost(
          "/billing_portal/sessions",
          {
            customer: stripeCustomerId!,
            return_url: cancel_url, // return to the app's cancel/settings url
            ...(await portalConfigurationParam(supabase)),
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

    // A VPN moves an IP; it does not move a payment method. Geo alone can
    // therefore only ever be a hint, so the local price is additionally gated
    // on paying with a Bangladeshi instrument. Collecting the billing address
    // is what makes the card's country available to the webhook, which is
    // where the grant is actually withheld if it does not match.
    if (isBDT) {
      sessionParams["billing_address_collection"] = "required";
    }

    if (isPack) {
      sessionParams["metadata[purchase_type]"] = "credit_pack";
      sessionParams["metadata[pack_id]"] = pack_id;
      sessionParams["metadata[supabase_user_id]"] = userId;
      sessionParams["metadata[currency]"] = normalizedCurrency;
      sessionParams["payment_intent_data[metadata][purchase_type]"] =
        "credit_pack";
      sessionParams["payment_intent_data[metadata][pack_id]"] = pack_id;
      sessionParams["payment_intent_data[metadata][supabase_user_id]"] = userId;
    } else if (promo?.stripe_coupon_id) {
      sessionParams["discounts[0][coupon]"] = promo.stripe_coupon_id;
      sessionParams["metadata[promo_code_id]"] = promo.id;
      sessionParams["metadata[promo_code]"] = normalizedPromoCode;
      sessionParams["metadata[promo_reservation_id]"] = promoReservationId!;
      sessionParams["subscription_data[metadata][promo_code_id]"] = promo.id;
    }

    // Subscription discounts are supported. Pack grants use a fixed
    // price-to-credit ratio, so accepting an unrelated promo would break the
    // margin contract and the webhook's exact-amount verification.
    if (!isPack && !promo) sessionParams["allow_promotion_codes"] = "true";

    const checkoutSession = await stripePost(
      "/checkout/sessions",
      sessionParams,
      await stripeIdempotencyKey(
        "checkout",
        userId,
        requestId,
        intentFingerprint,
      ),
    );
    await completeIntent(checkoutSession);
    // The Stripe session now owns the reservation via metadata. Keep the
    // reservation if the response path fails after Stripe accepts the
    // request; a transport error can be ambiguous and the expiry webhook (or
    // the next reservation attempt) will release it safely.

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
