import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { fetchWithDeadline } from "../_shared/outbound-fetch.ts";
import {
  invoiceSubscriptionId,
  subscriptionIdForPaymentIntent,
  subscriptionPeriod,
} from "../_shared/stripe-subscription.ts";
import {
  stripeEventCursor,
  type StripeEventCursor,
} from "./subscription-event-ordering.ts";
import { confirmedPurchase, type ConfirmedPurchase } from "./purchase.ts";
import { fulfillPackPayment, PURCHASE_UUID } from "../_shared/credit-pack-purchases.ts";

async function recordPurchase(db: ReturnType<typeof createClient<any>>, purchase: ConfirmedPurchase | null) {
  if (!purchase) return;
  const { error } = await db.rpc("record_confirmed_purchase", { p_purchase: purchase });
  if (error) throw new Error(`Purchase record failed: ${error.message}`);
}

// ─── Environment ────────────────────────────────────────────
const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const stripeSecretKey = Deno.env.get("STRIPE_SECRET_KEY")!;
const stripeWebhookSecret = Deno.env.get("STRIPE_WEBHOOK_SECRET")!;
const stripeApiVersion = Deno.env.get("STRIPE_API_VERSION") || "2026-02-25.clover";
const STRIPE_API_DEADLINE_MS = 10_000;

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

async function stripeDelete(path: string, idempotencyKey: string): Promise<any> {
  const res = await fetchWithDeadline(`https://api.stripe.com/v1${path}`, {
    method: "DELETE",
    headers: {
      Authorization: `Bearer ${stripeSecretKey}`,
      "Stripe-Version": stripeApiVersion,
      "Idempotency-Key": idempotencyKey,
    },
  }, STRIPE_API_DEADLINE_MS);
  const data = await res.json();
  if (!res.ok) {
    throw new Error(
      `Stripe DELETE ${path} error (${res.status}): ${data.error?.message || JSON.stringify(data)}`,
    );
  }
  return data;
}

// ─── Stripe Signature Verification ─────────────────────────
// Tolerance window (seconds) for replay protection — matches Stripe's own SDK default.
const STRIPE_SIGNATURE_TOLERANCE_SECONDS = 300;

// Constant-time string comparison to avoid leaking the expected signature via
// early-exit timing on `===`.
function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

async function verifyStripeSignature(
  payload: string,
  signature: string,
  secret: string,
): Promise<boolean> {
  try {
    const parts = signature.split(",");
    const tPart = parts.find((p) => p.startsWith("t="));
    const v1Signatures = parts
      .filter((part) => part.startsWith("v1="))
      .map((part) => part.slice(3))
      .filter(Boolean);
    if (!tPart || v1Signatures.length === 0) return false;

    const timestamp = tPart.slice(2);

    // Replay protection: reject events whose timestamp is outside the tolerance
    // window. Without this, a captured-but-valid webhook could be re-sent later
    // (e.g. replaying an old subscription.created after a cancellation).
    const eventTs = parseInt(timestamp, 10);
    if (!Number.isFinite(eventTs)) return false;
    const nowTs = Math.floor(Date.now() / 1000);
    if (Math.abs(nowTs - eventTs) > STRIPE_SIGNATURE_TOLERANCE_SECONDS) {
      console.error(
        `Stripe signature timestamp outside tolerance: event=${eventTs} now=${nowTs}`,
      );
      return false;
    }

    const signedPayload = `${timestamp}.${payload}`;
    const key = await crypto.subtle.importKey(
      "raw",
      new TextEncoder().encode(secret),
      { name: "HMAC", hash: "SHA-256" },
      false,
      ["sign"],
    );
    const sig = await crypto.subtle.sign(
      "HMAC",
      key,
      new TextEncoder().encode(signedPayload),
    );
    const computed = Array.from(new Uint8Array(sig))
      .map((b) => b.toString(16).padStart(2, "0"))
      .join("");

    // Stripe can include more than one v1 signature while a signing secret is
    // being rotated. A delivery is authentic when it matches any valid v1
    // signature, not only the first value in the header.
    return v1Signatures.some((expectedSig) => timingSafeEqual(computed, expectedSig));
  } catch {
    return false;
  }
}

// ─── Atomic, monotonic DB update ────────────────────────────
async function upsertSubscription(
  supabase: ReturnType<typeof createClient<any>>,
  userId: string,
  event: StripeEventCursor,
  data: {
    plan_id: string;
    status: string;
    stripe_customer_id: string;
    stripe_subscription_id: string;
    current_period_start: string | null;
    current_period_end: string | null;
    cancel_at_period_end: boolean;
  },
): Promise<void> {
  console.log(`Applying subscription plan=${data.plan_id} status=${data.status}`);
  const { data: applied, error } = await supabase.rpc("apply_stripe_subscription_event", {
    p_event_id: event.id,
    p_event_type: event.type,
    p_event_created: event.created,
    p_object_id: data.stripe_subscription_id,
    p_user_id: userId,
    p_plan_id: data.plan_id,
    p_status: data.status,
    p_stripe_customer_id: data.stripe_customer_id,
    p_stripe_subscription_id: data.stripe_subscription_id,
    p_current_period_start: data.current_period_start,
    p_current_period_end: data.current_period_end,
    p_cancel_at_period_end: data.cancel_at_period_end,
  });
  if (error) {
    throw new Error(`Atomic subscription update failed: ${error.message}`);
  }
  console.log(applied
    ? `Subscription updated by ${event.id}`
    : `Duplicate or stale subscription event ignored: ${event.id}`);
}

// ─── Plan Lookup by Stripe Price ID ─────────────────────────
//
// This Stripe account is shared with another product, and a webhook endpoint
// receives every event of its subscribed types for the whole account. A price
// that is not one of ours is therefore normal traffic, not an error: returning
// `null` lets the caller acknowledge it. Throwing used to 500 every foreign
// event, so Stripe retried each for three days and counted the endpoint as
// failing — and a foreign subscription could have been attributed to one of
// our users through the email fallback.
const STRIPE_PRICE_ID = /^price_[A-Za-z0-9]+$/;

async function getPlanIdByPriceId(
  supabase: ReturnType<typeof createClient<any>>,
  priceId: string,
): Promise<string | null> {
  // The id is interpolated into a PostgREST filter; accept only Stripe's shape.
  if (!STRIPE_PRICE_ID.test(priceId)) return null;
  const { data: historical, error: historyError } = await supabase
    .from("subscription_plan_prices").select("plan_id").eq("stripe_price_id", priceId).maybeSingle();
  if (historyError) throw new Error(`Price history lookup failed: ${historyError.message}`);
  if (historical?.plan_id) return historical.plan_id;
  // BDT price ids stay in this lookup although BDT pricing was retired
  // (2026-09-27): an existing BDT subscription is grandfathered, and its
  // renewals must keep resolving to its plan.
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

/** Only sessions our own create-checkout opened carry this marker. */
// deno-lint-ignore no-explicit-any
function isOurCheckoutSession(session: any): boolean {
  return typeof session?.metadata?.checkout_request_id === "string" &&
    session.metadata.checkout_request_id.length > 0;
}

// ─── User Lookup: multi-strategy ────────────────────────────
// Strategy priority:
// 1. stripe_subscription_id (most specific, existing renewals/updates)
// 2. stripe_customer_id (new subscription for returning customer)
// 3. Stripe customer metadata.supabase_user_id (new customer, just-created)
async function findUserId(
  supabase: ReturnType<typeof createClient<any>>,
  opts: {
    stripeSubscriptionId?: string;
    stripeCustomerId?: string;
  },
): Promise<string | null> {
  const { stripeSubscriptionId, stripeCustomerId } = opts;

  // 1. By stripe_subscription_id
  if (stripeSubscriptionId) {
    const { data } = await supabase
      .from("user_subscriptions")
      .select("user_id")
      .eq("stripe_subscription_id", stripeSubscriptionId)
      .limit(1)
      .single();
    if (data?.user_id) {
      console.log("Found user via stripe_subscription_id");
      return data.user_id;
    }
  }

  // 2. By stripe_customer_id in user_subscriptions
  if (stripeCustomerId) {
    const { data } = await supabase
      .from("user_subscriptions")
      .select("user_id")
      .eq("stripe_customer_id", stripeCustomerId)
      .limit(1)
      .single();
    if (data?.user_id) {
      console.log("Found user via stripe_customer_id in DB");
      return data.user_id;
    }
  }

  // 3. Stripe customer metadata.supabase_user_id
  if (stripeCustomerId) {
    try {
      const customer = await stripeGet(`/customers/${stripeCustomerId}`);
      if (customer.metadata?.supabase_user_id) {
        console.log("Found user via Stripe customer metadata");
        return customer.metadata.supabase_user_id;
      }
    } catch (err) {
      console.warn("Could not fetch Stripe customer:", err);
    }
  }

  // No email fallback: ownership comes only from identifiers our checkout
  // wrote. An email match would let a subscription bought under someone
  // else's email — or in the other product on this account — land on a
  // Meeting Flow user.
  return null;
}

/**
 * Reject a local-currency purchase that was not paid for with a local
 * instrument.
 *
 * Geo-IP decides which price someone is *shown*, and a VPN defeats geo-IP by
 * design — that is the whole point of one. What a VPN cannot change is where
 * the card or wallet behind the payment was issued, so that is what the
 * discount is actually conditioned on. USD is the international price and needs
 * no such check; only the cheaper regional currencies do.
 *
 * Throwing here marks the webhook failed, which leaves the subscription
 * ungranted and the event visible in the Stripe dashboard for a refund
 * decision. That is deliberate: silently granting and reconciling later means
 * the cheap plan works in the meantime.
 */
const CURRENCY_HOME_COUNTRY: Record<string, string> = { BDT: "BD" };

async function assertPaymentCountryMatchesCurrency(session: any): Promise<void> {
  const currency = String(
    session.metadata?.region_currency || session.currency || "",
  ).toUpperCase();
  const required = CURRENCY_HOME_COUNTRY[currency];
  if (!required) return;

  const country = await paymentCountryFor(session);
  if (!country) {
    throw new Error(
      `${currency} checkout ${session.id} has no payment country to verify`,
    );
  }
  if (country !== required) {
    throw new Error(
      `${currency} pricing requires a ${required} payment method; got ${country}`,
    );
  }
}

/** Card issuing country first, billing address second — both come from Stripe. */
async function paymentCountryFor(session: any): Promise<string | null> {
  const address = session.customer_details?.address?.country;

  try {
    if (typeof session.payment_intent === "string") {
      const intent = await stripeGet(
        `/payment_intents/${session.payment_intent}?expand[]=latest_charge`,
      );
      const card = intent.latest_charge?.payment_method_details?.card;
      if (card?.country) return String(card.country).toUpperCase();
    } else if (typeof session.subscription === "string") {
      const sub = await stripeGet(
        `/subscriptions/${session.subscription}?expand[]=default_payment_method`,
      );
      const card = sub.default_payment_method?.card;
      if (card?.country) return String(card.country).toUpperCase();
    }
  } catch (err) {
    console.warn("Could not read payment method country:", String(err));
  }

  return address ? String(address).toUpperCase() : null;
}

// ─── Event Handlers ─────────────────────────────────────────

async function handleCheckoutCompleted(
  supabase: ReturnType<typeof createClient<any>>,
  session: any,
  event: StripeEventCursor,
): Promise<void> {
  if (!isOurCheckoutSession(session)) {
    console.log(`Ignoring checkout session not opened by Meeting Flow: ${event.id}`);
    return;
  }
  if (session.metadata?.purchase_type === "credit_pack") {
    const userId = session.client_reference_id;
    const packId = session.metadata?.pack_id;
    const currency = String(session.currency || session.metadata?.currency || "").toUpperCase();
    // Packs are sold in USD only since BDT pricing was retired (2026-09-27).
    if (!userId || !packId || currency !== "USD") {
      throw new Error("credit pack checkout is missing trusted metadata");
    }
    if (session.payment_status === "unpaid") {
      // Delayed payment methods (bank debits) complete the session before the
      // money arrives; `checkout.session.async_payment_succeeded` grants it.
      console.log(`Credit pack awaiting async payment: ${session.id}`);
      return;
    }
    if (session.payment_status !== "paid" && session.payment_status !== "no_payment_required") {
      throw new Error(`credit pack checkout is not paid: ${session.payment_status}`);
    }
    await assertPaymentCountryMatchesCurrency(session);

    const orderId = session.metadata?.order_id;
    if (orderId !== undefined && (!PURCHASE_UUID.test(orderId) || orderId !== session.metadata.checkout_request_id)) throw new Error("Invalid purchase contract");
    await fulfillPackPayment(supabase, { userId, packId, orderId, sessionId: session.id,
      paymentIntentId: session.payment_intent, currency, amount: session.amount_total });
    console.log(`Credit pack fulfilled: ${packId}`);
    await recordPurchase(supabase, confirmedPurchase(session, "checkout", userId, packId, event.created));
    return;
  }

  const userId = session.client_reference_id;
  const customerId = session.customer;
  const subscriptionId = session.subscription;

  if (!userId || !subscriptionId) {
    throw new Error("checkout.session.completed missing required fields");
  }

  console.log("Processing checkout.session.completed");

  await assertPaymentCountryMatchesCurrency(session);

  // Fetch subscription details from Stripe
  const stripeSub = await stripeGet(`/subscriptions/${subscriptionId}`);
  const priceId = stripeSub.items?.data?.[0]?.price?.id;
  if (!priceId) {
    throw new Error(`No price ID found in subscription ${subscriptionId}`);
  }

  const planId = await getPlanIdByPriceId(supabase, priceId);
  if (!planId) {
    // Our own checkout produced a price we do not know: a real misconfiguration.
    throw new Error(`No plan found for Stripe price ID: ${priceId}`);
  }

  await authorizeCheckoutPromo(supabase, session, userId, planId);

  await upsertSubscription(supabase, userId, event, {
    plan_id: planId,
    status: stripeSub.status,
    stripe_customer_id: customerId,
    stripe_subscription_id: subscriptionId,
    ...subscriptionPeriod(stripeSub),
    cancel_at_period_end: stripeSub.cancel_at_period_end ?? false,
  });


}

/** Every entitlement path validates the reservation before granting the plan. */
async function authorizeCheckoutPromo(
  supabase: ReturnType<typeof createClient<any>>, session: any, userId: string, planId: string,
): Promise<void> {
  const promoCodeId = session.metadata?.promo_code_id;
  if (!promoCodeId) return;
  if (!isOurCheckoutSession(session) || session.client_reference_id !== userId ||
      (session.payment_status !== "paid" && session.payment_status !== "no_payment_required")) {
    throw new Error("Promo checkout is not a trusted paid session");
  }
  // Redemption is bound to the purchased plan. Later portal changes may have
  // changed the subscription's current plan without changing this Checkout.
  let redemptionPlanId = planId;
  if (session.metadata?.promo_reservation_id) {
    const { data: reservation, error: lookupError } = await supabase.from("promo_redemption_reservations")
      .select("plan_id").eq("id", session.metadata.promo_reservation_id).eq("user_id", userId).maybeSingle();
    if (lookupError || !reservation?.plan_id) throw new Error("Promo reservation lookup failed");
    redemptionPlanId = reservation.plan_id;
  }
  const { data: finalized, error } = await supabase.rpc("finalize_promo_redemption", {
    p_user_id: userId, p_promo_code_id: promoCodeId, p_plan_id: redemptionPlanId,
    p_reservation_id: session.metadata?.promo_reservation_id || null,
    p_checkout_session_id: session.id,
  });
  if (error || finalized !== true) throw new Error(`Promo session requires reconciliation: ${error?.message ?? "reservation rejected"}`);
}

async function authorizeSubscriptionPromo(
  supabase: ReturnType<typeof createClient<any>>, subscription: any, userId: string, planId: string,
): Promise<void> {
  if (!subscription.metadata?.promo_code_id || !ENTITLING_STATUSES.has(subscription.status)) return;
  const { data: existing, error } = await supabase.from("user_subscriptions")
    .select("stripe_subscription_id").eq("user_id", userId).maybeSingle();
  if (error) throw new Error(`Promo subscription lookup failed: ${error.message}`);
  // Existing legacy subscriptions were admitted before reservation binding.
  // Preserve their renewals; newly created subscriptions must prove redemption.
  if (!subscription.metadata?.promo_reservation_id && existing?.stripe_subscription_id === subscription.id) return;
  const sessions = await stripeGet(`/checkout/sessions?subscription=${encodeURIComponent(subscription.id)}&limit=1`);
  const session = sessions.data?.[0];
  if (!session || session.subscription !== subscription.id ||
      session.metadata?.promo_code_id !== subscription.metadata.promo_code_id ||
      (subscription.metadata?.promo_reservation_id && session.metadata?.promo_reservation_id !== subscription.metadata.promo_reservation_id)) {
    throw new Error("Promo subscription has no matching checkout");
  }
  await authorizeCheckoutPromo(supabase, session, userId, planId);
}

async function releaseCheckoutPromoReservation(
  supabase: ReturnType<typeof createClient<any>>,
  session: any,
): Promise<void> {
  const reservationId = session.metadata?.promo_reservation_id;
  if (!reservationId) return;

  const { error } = await supabase.rpc("release_promo_redemption_reservation", {
    p_reservation_id: reservationId,
  });
  if (error) {
    throw new Error(`Promo reservation release failed: ${error.message}`);
  }
  console.log("Promo redemption reservation released");
}

const ENTITLING_STATUSES = new Set(["active", "trialing", "past_due"]);

/**
 * True when a subscription that no longer entitles anything is not the one the
 * account runs on. A user can end up with two subscriptions — two checkout
 * tabs paid, or a first attempt left `incomplete` before a second succeeded —
 * and the dead one's final event (`canceled`, `incomplete_expired`) must not
 * overwrite the row of the one they are still paying for.
 */
async function isSupersededSubscription(
  supabase: ReturnType<typeof createClient<any>>,
  userId: string,
  subscriptionId: string,
  status: string,
): Promise<boolean> {
  if (ENTITLING_STATUSES.has(status)) return false;
  const { data, error } = await supabase
    .from("user_subscriptions")
    .select("stripe_subscription_id")
    .eq("user_id", userId)
    .maybeSingle();
  if (error) throw new Error(`Subscription lookup failed: ${error.message}`);
  const current = data?.stripe_subscription_id;
  return typeof current === "string" && current.length > 0 && current !== subscriptionId;
}

async function handleSubscriptionCreatedOrUpdated(
  supabase: ReturnType<typeof createClient<any>>,
  subscription: any,
  event: StripeEventCursor,
): Promise<void> {
  const subscriptionId = subscription.id;
  const customerId = subscription.customer;
  const priceId = subscription.items?.data?.[0]?.price?.id;

  if (!priceId) {
    throw new Error(`No price ID in subscription ${subscriptionId}`);
  }

  const planId = await getPlanIdByPriceId(supabase, priceId);
  if (!planId) {
    console.log(`Ignoring subscription on a price outside Meeting Flow: ${event.id}`);
    return;
  }

  const userId = await findUserId(supabase, {
    stripeSubscriptionId: subscriptionId,
    stripeCustomerId: customerId,
  });

  if (!userId) {
    // For customer.subscription.created, this is expected when create-checkout hasn't stored
    // the stripe_customer_id yet but will be handled by checkout.session.completed.
    // Log a warning instead of throwing so we don't cause a failed webhook retry storm.
    console.warn(
      "No user found for subscription update. " +
      "This is normal if checkout.session.completed handles it. Event will not be retried."
    );
    return;
  }

  if (await isSupersededSubscription(supabase, userId, subscriptionId, subscription.status)) {
    console.log(`Ignoring ${subscription.status} state of a superseded subscription: ${event.id}`);
    return;
  }

  await authorizeSubscriptionPromo(supabase, subscription, userId, planId);

  await upsertSubscription(supabase, userId, event, {
    plan_id: planId,
    status: subscription.status,
    stripe_customer_id: customerId,
    stripe_subscription_id: subscriptionId,
    ...subscriptionPeriod(subscription),
    cancel_at_period_end: subscription.cancel_at_period_end ?? false,
  });

  await recordWinbackRedemption(supabase, subscription);
}

/**
 * A subscription that now carries the win-back coupon was saved by the offer;
 * the admin page counts it. Discounts arrive as ids, so they are expanded only
 * when there are any.
 */
async function recordWinbackRedemption(
  supabase: ReturnType<typeof createClient<any>>,
  subscription: any,
): Promise<void> {
  if (!Array.isArray(subscription?.discounts) || subscription.discounts.length === 0) return;
  try {
    const expanded = await stripeGet(`/subscriptions/${subscription.id}?expand[]=discounts`);
    const couponIds = (expanded?.discounts ?? [])
      .map((d: any) => d?.source?.coupon?.id ?? d?.source?.coupon ?? d?.coupon?.id)
      .filter((id: unknown): id is string => typeof id === "string");
    if (couponIds.length === 0) return;
    const { error } = await supabase.rpc("mark_winback_redeemed", {
      p_subscription_id: subscription.id,
      p_coupon_ids: couponIds,
    });
    if (error) console.warn("Win-back redemption not recorded:", error.message);
  } catch (err) {
    // Reporting only; the subscription itself is already applied.
    console.warn("Win-back redemption check failed:", String(err));
  }
}

/**
 * Backup grant for one-tap top-ups (`quick-top-up`), which fulfil in the
 * request itself. Only payment intents that function created qualify —
 * Checkout's own intents carry the same `purchase_type` and are granted from
 * `checkout.session.completed`, keyed by the session, so they must not be
 * granted again here.
 */
async function handleQuickTopUpSucceeded(
  supabase: ReturnType<typeof createClient<any>>,
  intent: any,
  event: StripeEventCursor,
): Promise<void> {
  const meta = intent?.metadata ?? {};
  if (meta.app !== "meeting-flow" || meta.source !== "quick_top_up") return;
  const userId = meta.supabase_user_id;
  const packId = meta.pack_id;
  if (!userId || !packId) throw new Error("quick top-up intent is missing its metadata");

  if (String(intent.currency).toLowerCase() !== "usd" || intent.amount_received !== intent.amount) {
    throw new Error(`quick top-up amount mismatch for ${packId}`);
  }

  if (typeof meta.request_id === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(meta.request_id)) {
    const { error: admissionError } = await supabase.rpc("resolve_quick_top_up", {
      p_user_id: userId, p_request_id: meta.request_id, p_payment_intent_id: intent.id, p_state: "succeeded",
    });
    if (admissionError) throw new Error(`Top-up admission reconciliation failed: ${admissionError.message}`);
  }
  if (meta.order_id !== undefined && (!PURCHASE_UUID.test(meta.order_id) || meta.order_id !== meta.request_id)) throw new Error("Invalid purchase contract");
  await fulfillPackPayment(supabase, { userId, packId, orderId: meta.order_id,
    sessionId: intent.id, paymentIntentId: intent.id, currency: "USD", amount: intent.amount_received });
  await recordPurchase(supabase, confirmedPurchase(intent, "topup", userId, packId, event.created));
}

async function handleSubscriptionDeleted(
  supabase: ReturnType<typeof createClient<any>>,
  subscription: any,
  event: StripeEventCursor,
): Promise<void> {
  const subscriptionId = subscription.id;
  const customerId = subscription.customer;

  // Same account-sharing rule as creation: a foreign cancellation must never
  // downgrade one of our users who happens to share a customer or an email.
  const priceId = subscription.items?.data?.[0]?.price?.id;
  if (!priceId || !(await getPlanIdByPriceId(supabase, priceId))) {
    console.log(`Ignoring deleted subscription outside Meeting Flow: ${event.id}`);
    return;
  }

  const userId = await findUserId(supabase, {
    stripeSubscriptionId: subscriptionId,
    stripeCustomerId: customerId,
  });

  if (!userId) {
    console.warn("No user found for deleted subscription");
    return;
  }

  if (await isSupersededSubscription(supabase, userId, subscriptionId, "canceled")) {
    console.log(`Ignoring deletion of a superseded subscription: ${event.id}`);
    return;
  }

  await upsertSubscription(supabase, userId, event, {
    plan_id: "free",
    status: "canceled",
    stripe_customer_id: customerId,
    stripe_subscription_id: subscriptionId,
    ...subscriptionPeriod(subscription),
    cancel_at_period_end: false,
  });
}

// Queue invoice notices separately from subscription-state ordering. An invoice
// can be valid even when its subscription event was already applied.
async function queueInvoiceEmail(supabase: ReturnType<typeof createClient<any>>, invoice: any, paid: boolean): Promise<void> {
  const subscriptionId = invoiceSubscriptionId(invoice);
  if (!subscriptionId) return;
  const subscription = await stripeGet(`/subscriptions/${subscriptionId}`);
  const priceId = subscription.items?.data?.[0]?.price?.id;
  const planId = priceId ? await getPlanIdByPriceId(supabase, priceId) : null;
  if (!planId) return; // Stripe account is shared with another product.
  const userId = await findUserId(supabase, {stripeSubscriptionId: subscriptionId, stripeCustomerId: subscription.customer});
  if (!userId) throw new Error("Invoice email ownership could not be resolved");
  if (await isSupersededSubscription(supabase, userId, subscriptionId, "canceled")) return;
  // Do not send historical backfill receipts, or obsolete failure warnings.
  if (Number(invoice.created) < Date.now()/1000 - 3*86400) return;
  if (!paid && (subscription.status !== "past_due" || invoice.paid)) return;
  const kind = !paid ? "payment_failed" : invoice.billing_reason === "subscription_create" ? "subscription_started"
    : invoice.billing_reason === "subscription_cycle" ? "subscription_renewed" : "payment_received";
  const {error} = await supabase.rpc("enqueue_lifecycle_email", {
    p_user_id: userId, p_key: `invoice:${invoice.id}:${paid ? "paid" : "failed"}`, p_kind: kind,
    p_payload: {plan:planId,amount_cents:paid ? invoice.amount_paid : invoice.amount_due,
      currency:String(invoice.currency).toUpperCase(),period_end:subscriptionPeriod(subscription).current_period_end},
  });
  if (error) throw new Error(`Invoice email queue failed: ${error.message}`);
}

async function handlePaymentFailed(
  supabase: ReturnType<typeof createClient<any>>,
  invoice: any,
  event: StripeEventCursor,
): Promise<void> {
  const subscriptionId = invoiceSubscriptionId(invoice);
  if (!subscriptionId) return; // One-time payment, not a subscription

  // The invoice snapshot can be older than the subscription. Fetch Stripe's
  // current authoritative state, then let the event cursor serialize the write.
  const subscription = await stripeGet(`/subscriptions/${subscriptionId}`);
  await handleSubscriptionCreatedOrUpdated(supabase, subscription, event);
}

async function handleInvoicePaid(
  supabase: ReturnType<typeof createClient<any>>,
  invoice: any,
  event: StripeEventCursor,
): Promise<void> {
  const subscriptionId = invoiceSubscriptionId(invoice);

  if (!subscriptionId) return;

  const subscription = await stripeGet(`/subscriptions/${subscriptionId}`);
  await handleSubscriptionCreatedOrUpdated(supabase, subscription, event);
  const priceId = subscription.items?.data?.[0]?.price?.id;
  const planId = priceId ? await getPlanIdByPriceId(supabase, priceId) : null;
  if (!planId) return; // Shared Stripe account: never report another product.
  const userId = await findUserId(supabase, { stripeSubscriptionId: subscriptionId, stripeCustomerId: subscription.customer });
  if (!userId) throw new Error("Purchase ownership could not be resolved");
  // Read the paid invoice's line price when available, rather than a later plan change.
  const invoicePrice = invoice.lines?.data?.[0]?.pricing?.price_details?.price ?? invoice.lines?.data?.[0]?.price?.id;
  const purchasedPlan = invoicePrice ? await getPlanIdByPriceId(supabase, invoicePrice) : planId;
  await recordPurchase(supabase, confirmedPurchase(invoice, "invoice", userId, purchasedPlan ?? planId, invoice.status_transitions?.paid_at ?? event.created));
}

/**
 * A refund or dispute on a credit pack takes its credits back. Only charges
 * whose payment intent fulfilled one of our packs match anything; charges of
 * subscriptions and of the other product on this account fall through.
 */
async function handlePackReversal(
  supabase: ReturnType<typeof createClient<any>>,
  paymentIntentId: unknown,
  refundedShare: number,
): Promise<void> {
  if (typeof paymentIntentId !== "string" || !paymentIntentId) return;
  const { data: revoked, error } = await supabase.rpc("revoke_credit_pack_purchase", {
    p_payment_intent_id: paymentIntentId,
    p_refunded_share: refundedShare,
  });
  if (error) throw new Error(`credit pack revocation failed: ${error.message}`);
  if (typeof revoked === "number" && revoked > 0) {
    console.log(`Revoked ${revoked} credit pack credits`);
  }
}

/**
 * Keeps the refunded amount on our record of the payment, wherever the refund
 * was made, so the refund queue never offers money that already went back.
 * Packs are recorded by payment intent; subscription payments by invoice,
 * found through the invoice payments list. Charges of the other product on
 * this Stripe account match neither and are ignored.
 */
async function recordPurchaseRefund(
  supabase: ReturnType<typeof createClient<any>>,
  paymentIntentId: unknown,
  refundedCents: number,
): Promise<void> {
  if (typeof paymentIntentId !== "string" || !paymentIntentId || refundedCents <= 0) return;
  const record = async (transactionId: string) => {
    const { data, error } = await supabase.rpc("record_purchase_refund", {
      p_transaction_id: transactionId,
      p_charge_refunded_cents: refundedCents,
    });
    if (error) throw new Error(`Refund record failed: ${error.message}`);
    return data === true;
  };
  if (await record(paymentIntentId)) return;
  const payments = await stripeGet(
    `/invoice_payments?payment[type]=payment_intent&payment[payment_intent]=${encodeURIComponent(paymentIntentId)}&limit=1`,
  );
  const invoice = payments?.data?.[0]?.invoice;
  const invoiceId = typeof invoice === "string" ? invoice : invoice?.id;
  if (typeof invoiceId === "string" && invoiceId) await record(invoiceId);
}

/**
 * A disputed subscription payment ends the subscription at once: the customer
 * has asked their bank for the money back, so the period it paid for is not
 * owed, and letting it renew would only invite a second dispute. Stripe then
 * sends `customer.subscription.deleted`, which moves the account to Free.
 * Only Meeting Flow subscriptions are touched; the other product on this
 * account keeps its own dispute handling.
 */
async function cancelDisputedSubscription(
  supabase: ReturnType<typeof createClient<any>>,
  paymentIntentId: unknown,
  disputeId: string,
): Promise<void> {
  if (typeof paymentIntentId !== "string" || !paymentIntentId) return;
  const subscriptionId = await subscriptionIdForPaymentIntent(stripeGet, paymentIntentId);
  if (!subscriptionId) return;

  const subscription = await stripeGet(`/subscriptions/${subscriptionId}`);
  const priceId = subscription.items?.data?.[0]?.price?.id;
  if (!priceId || !(await getPlanIdByPriceId(supabase, priceId))) {
    console.log(`Ignoring dispute on a subscription outside Meeting Flow: ${disputeId}`);
    return;
  }
  if (["canceled", "incomplete_expired"].includes(subscription.status)) return;

  await stripeDelete(
    `/subscriptions/${subscriptionId}?invoice_now=false&prorate=false`,
    `dispute-cancel-${disputeId}`,
  );
  console.log(`Canceled subscription after dispute ${disputeId}`);
}

// ─── Main Handler ───────────────────────────────────────────
Deno.serve(async (req: Request) => {
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }

  const signature = req.headers.get("stripe-signature");
  if (!signature) {
    console.error("Missing stripe-signature header");
    return new Response("Missing stripe-signature", { status: 400 });
  }

  if (!stripeWebhookSecret) {
    // Do not accept an unauthenticated webhook if deployment secrets drift.
    // The detail stays in server logs; callers receive no configuration data.
    console.error("STRIPE_WEBHOOK_SECRET is not configured");
    return new Response("Webhook configuration error", { status: 503 });
  }

  let payload: string;
  try {
    payload = await req.text();
  } catch {
    return new Response("Failed to read request body", { status: 400 });
  }

  // Verify signature
  const isValid = await verifyStripeSignature(payload, signature, stripeWebhookSecret);
  if (!isValid) {
    console.error("Invalid Stripe signature");
    return new Response("Invalid signature", { status: 400 });
  }

  let event: any;
  try {
    event = JSON.parse(payload);
  } catch {
    return new Response("Invalid JSON payload", { status: 400 });
  }

  const supabase = createClient(supabaseUrl, supabaseServiceKey);
  const eventType = event.type;
  const startedAt = Date.now();

  console.log(`Processing Stripe event: ${eventType}`);

  try {
    const cursor = stripeEventCursor(event);
    switch (eventType) {
      case "checkout.session.completed":
      case "checkout.session.async_payment_succeeded":
        await handleCheckoutCompleted(supabase, event.data.object, cursor);
        break;

      case "checkout.session.expired":
      case "checkout.session.async_payment_failed":
        await releaseCheckoutPromoReservation(supabase, event.data.object);
        break;

      case "customer.subscription.created":
      case "customer.subscription.updated": {
        // Snapshot events can arrive out of order. Read Stripe's current object
        // so a delayed snapshot cannot reintroduce an already-replaced plan or
        // status before the database cursor serializes the write.
        const latest = await stripeGet(`/subscriptions/${event.data.object.id}`);
        await handleSubscriptionCreatedOrUpdated(supabase, latest, cursor);
        break;
      }

      case "customer.subscription.deleted":
        await handleSubscriptionDeleted(supabase, event.data.object, cursor);
        break;

      case "invoice.payment_failed":
        await handlePaymentFailed(supabase, event.data.object, cursor);
        await queueInvoiceEmail(supabase, event.data.object, false);
        break;

      case "invoice.paid":
        await handleInvoicePaid(supabase, event.data.object, cursor);
        await queueInvoiceEmail(supabase, event.data.object, true);
        break;

      case "payment_intent.succeeded":
        await handleQuickTopUpSucceeded(supabase, event.data.object, cursor);
        break;

      case "payment_intent.canceled": {
        const intent = event.data.object;
        const meta = intent?.metadata ?? {};
        if (meta.app === "meeting-flow" && meta.source === "quick_top_up" &&
            typeof meta.request_id === "string" && meta.supabase_user_id) {
          const { error } = await supabase.rpc("resolve_quick_top_up", {
            p_user_id: meta.supabase_user_id, p_request_id: meta.request_id,
            p_payment_intent_id: intent.id, p_state: "canceled",
          });
          if (error) throw new Error(`Top-up cancellation reconciliation failed: ${error.message}`);
        }
        break;
      }

      case "charge.refunded": {
        const charge = event.data.object;
        const amount = Number(charge.amount) || 0;
        const share = amount > 0 ? (Number(charge.amount_refunded) || 0) / amount : 0;
        await handlePackReversal(supabase, charge.payment_intent, share);
        await recordPurchaseRefund(supabase, charge.payment_intent, Number(charge.amount_refunded) || 0);
        break;
      }

      case "charge.dispute.created":
      case "charge.dispute.updated":
      case "charge.dispute.closed":
      case "charge.dispute.funds_reinstated": {
        // Read the current outcome; an old created event must never reopen a
        // won dispute, and a won dispute must not undo a genuine refund.
        const dispute = await stripeGet(`/disputes/${event.data.object.id}`);
        const charge = await stripeGet(`/charges/${dispute.charge}`);
        if (!(charge.amount > 0) || !Number.isSafeInteger(charge.amount_refunded) || charge.payment_intent !== dispute.payment_intent) {
          throw new Error("Dispute refund reconciliation unavailable");
        }
        const { error } = await supabase.rpc("update_credit_pack_dispute", {
          p_payment_intent_id: dispute.payment_intent, p_dispute_id: dispute.id,
          p_status: dispute.status, p_event_created: event.created,
          p_actual_refund_share: charge.amount_refunded / charge.amount,
        });
        if (error) throw new Error(`Dispute reconciliation failed: ${error.message}`);
        if (eventType === "charge.dispute.created" && !["won", "warning_closed"].includes(dispute.status)) {
          await cancelDisputedSubscription(supabase, dispute.payment_intent, dispute.id);
        }
        break;
      }

      default:
        // Silently acknowledge events we don't care about
        console.log(`Unhandled event type: ${eventType}`);
        break;
    }

    await supabase.from("provider_health_events").insert({
      component: "stripe-webhook",
      provider: "Stripe",
      model: eventType,
      status: "ok",
      latency_ms: Date.now() - startedAt,
    });

    // Return 200 on success
    return new Response(JSON.stringify({ received: true, event: eventType }), {
      status: 200,
      headers: { "Content-Type": "application/json" },
    });
  } catch (err) {
    // ── KEY FIX: Return 500 on processing errors ──
    // This causes Stripe to retry the webhook (up to 3 days).
    // Previously we always returned 200, silently losing failed events.
    const errMsg = err instanceof Error ? err.message : String(err);
    try {
      await supabase.from("provider_health_events").insert({
        component: "stripe-webhook",
        provider: "Stripe",
        model: eventType,
        status: "error",
        latency_ms: Date.now() - startedAt,
        error_code: err instanceof Error ? err.name : "WEBHOOK_ERROR",
      });
    } catch {
      // Telemetry failure must never mask the webhook error Stripe should retry.
    }
    console.error(`Failed to process ${eventType}:`, errMsg);
    return new Response(
      JSON.stringify({ error: "Webhook processing failed", event: eventType }),
      {
        status: 500,
        headers: { "Content-Type": "application/json" },
      },
    );
  }
});
