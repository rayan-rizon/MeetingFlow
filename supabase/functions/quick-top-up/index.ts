import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { fetchWithDeadline } from "../_shared/outbound-fetch.ts";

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

  let body: { pack_id?: unknown; mode?: unknown; request_id?: unknown };
  try {
    body = await req.json();
  } catch {
    return json({ error: "Invalid request" }, 400);
  }
  const packId = typeof body.pack_id === "string" ? body.pack_id : "";
  const mode = body.mode === "charge" ? "charge" : "preview";
  if (!packId) return json({ error: "Choose a credit pack." }, 400);

  const useCheckout = (reason: string) => json({ status: "use_checkout", reason });

  // Every call reaches Stripe, whose rate limit is shared by the whole account.
  const { data: waitSeconds, error: throttleError } = await supabase.rpc("throttle_user_action", {
    p_user_id: userId,
    p_action: `quick-top-up:${mode}`,
    p_min_interval_seconds: 2,
  });
  if (throttleError) return json({ error: "Top-up admission unavailable." }, 503);
  if (typeof waitSeconds === "number" && waitSeconds > 0) {
    return json({ error: "Please wait a moment and try again.", retry_after_seconds: waitSeconds }, 429);
  }

  try {
    const [{ data: pack }, { data: sub }] = await Promise.all([
      supabase.from("credit_packs")
        .select("id,name,credits,price_usd_cents,is_active")
        .eq("id", packId).maybeSingle(),
      supabase.from("user_subscriptions")
        .select("stripe_customer_id,stripe_subscription_id")
        .eq("user_id", userId).maybeSingle(),
    ]);
    if (!pack?.is_active || !(pack.price_usd_cents > 0)) {
      return json({ error: "This credit pack is unavailable." }, 404);
    }
    if (!sub?.stripe_customer_id) return useCheckout("no_saved_card");

    const customer = await stripeGet(
      `/customers/${sub.stripe_customer_id}?expand[]=invoice_settings.default_payment_method`,
    );
    // The customer record must be this user's: the id came from our own row,
    // and the metadata our checkout wrote confirms it.
    if (customer?.deleted || customer?.metadata?.supabase_user_id !== userId) {
      return useCheckout("no_saved_card");
    }
    let paymentMethod = customer?.invoice_settings?.default_payment_method;
    if (!cardSummary(paymentMethod) && sub.stripe_subscription_id) {
      const subscription = await stripeGet(
        `/subscriptions/${sub.stripe_subscription_id}?expand[]=default_payment_method`,
      );
      paymentMethod = subscription?.default_payment_method;
    }
    const card = cardSummary(paymentMethod);
    if (!card) return useCheckout("no_saved_card");

    if (mode === "preview") {
      return json({
        status: "ready",
        pack_id: pack.id,
        pack_name: pack.name,
        credits: pack.credits,
        amount_cents: pack.price_usd_cents,
        currency: "usd",
        card,
      });
    }

    const requestId = typeof body.request_id === "string" ? body.request_id : "";
    if (!UUID_PATTERN.test(requestId)) return json({ error: "Missing request id." }, 400);

    const { data: admission, error: admissionError } = await supabase.rpc("admit_quick_top_up", {
      p_user_id: userId, p_request_id: requestId, p_pack_id: pack.id,
      p_amount_cents: pack.price_usd_cents, p_customer_id: sub.stripe_customer_id,
      p_payment_method_id: paymentMethod.id,
    });
    if (admissionError || typeof admission?.allowed !== "boolean") {
      return json({ error: "Top-up admission unavailable." }, 503);
    }
    if (!admission.allowed) return useCheckout(admission.reason ?? "daily_limit");
    if (admission.state === "succeeded") return json({ status: "succeeded", credits: pack.credits });
    const resolveAttempt = async (state: "pending" | "succeeded" | "canceled", intentId: string) => {
      const { error } = await supabase.rpc("resolve_quick_top_up", {
        p_user_id: userId, p_request_id: requestId, p_payment_intent_id: intentId, p_state: state,
      });
      if (error) throw new Error(`Top-up outcome could not be recorded: ${error.message}`);
    };

    const charge = await stripeRequest("POST", "/payment_intents", {
      amount: String(pack.price_usd_cents),
      currency: "usd",
      customer: sub.stripe_customer_id,
      payment_method: paymentMethod.id,
      "payment_method_types[0]": "card",
      confirm: "true",
      description: `Meeting Flow credit pack: ${pack.name}`,
      "metadata[app]": "meeting-flow",
      "metadata[source]": "quick_top_up",
      "metadata[request_id]": requestId,
      "metadata[purchase_type]": "credit_pack",
      "metadata[pack_id]": pack.id,
      "metadata[supabase_user_id]": userId,
      "metadata[currency]": "USD",
    }, `quick-top-up:${userId}:${requestId}`);

    const intent = charge.ok ? charge.data : charge.data?.error?.payment_intent;
    if (!intent) {
      // Explicit request/card rejection with no intent proves no payable
      // object was created. Transport, server and idempotency errors do not.
      if ((charge.status === 400 || charge.status === 402) &&
          ["invalid_request_error", "card_error"].includes(charge.data?.error?.type)) {
        await resolveAttempt("canceled", "");
      }
      const message = charge.data?.error?.message ?? "The payment could not be completed.";
      return json({ status: "declined", message });
    }

    if (intent.status === "succeeded") {
      await resolveAttempt("succeeded", intent.id);
      const { error: fulfillError } = await supabase.rpc("fulfill_credit_pack_purchase", {
        p_user_id: userId,
        p_pack_id: pack.id,
        p_checkout_session_id: intent.id,
        p_payment_intent_id: intent.id,
        p_currency: "USD",
        p_amount_cents: intent.amount,
      });
      // The webhook (`payment_intent.succeeded`) grants it if this write did not.
      if (fulfillError) console.error("Quick top-up fulfillment deferred to webhook:", fulfillError.message);
      return json({ status: "succeeded", credits: pack.credits });
    }
    if (intent.status === "processing") {
      await resolveAttempt("pending", intent.id);
      return json({ status: "processing" });
    }

    if (intent.status === "requires_action" || intent.status === "requires_confirmation") {
      // The bank wants the cardholder present (3-D Secure). The app has no card
      // UI, so this charge is withdrawn and Checkout handles it instead.
      const canceled = await stripeRequest("POST", `/payment_intents/${intent.id}/cancel`, {});
      if (canceled.ok && canceled.data?.status === "canceled") await resolveAttempt("canceled", intent.id);
      else await resolveAttempt("pending", intent.id);
      return useCheckout("authentication_required");
    }

    // Keep ambiguous attempts occupied. Only confirmed cancellation frees a slot.
    const canceled = intent.status === "canceled" ? { ok: true, data: intent }
      : await stripeRequest("POST", `/payment_intents/${intent.id}/cancel`, {});
    await resolveAttempt(canceled.ok && canceled.data?.status === "canceled" ? "canceled" : "pending", intent.id);
    const message = intent.last_payment_error?.message ?? charge.data?.error?.message ??
      "Your card was declined.";
    return json({ status: "declined", message });
  } catch (err) {
    console.error("quick-top-up failed:", err instanceof Error ? err.message : String(err));
    return json({ error: "Top-up is temporarily unavailable. Please try again." }, 503);
  }
});
