import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { fetchWithDeadline } from "../_shared/outbound-fetch.ts";
import { invoiceSubscriptionId } from "../_shared/stripe-subscription.ts";
import {
  isDefinitiveRefusal,
  paymentIntentFor,
  RefundError,
  refundFailureMessage,
  refundIdempotencyKey,
  refundParams,
  shouldCancelSubscription,
  type RefundClaim,
} from "../_shared/refunds.ts";

/**
 * Refunds one payment for an admin. The admin panel's "Refund" button lands
 * here; the eligibility check has already run in the database and is shown to
 * the admin, who chooses the amount. Order of operations:
 *
 *   1. `claim_refund` locks the request (no double refunds, no refund of a
 *      closed request, amount within what is left).
 *   2. Stripe refunds the payment intent, idempotently.
 *   3. A full refund of a subscription charge cancels that subscription, as
 *      the published policy says. Stripe's `customer.subscription.deleted`
 *      then moves the account to Free through the webhook.
 *   4. `complete_refund` records the outcome.
 *
 * Credit pack refunds need no step 3: the webhook's `charge.refunded` already
 * takes the pack's credits back.
 */

const headers = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Content-Type": "application/json",
  "Cache-Control": "no-store",
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers });
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const TRANSACTION = /^(in|pi)_[A-Za-z0-9]+$/;
const STRIPE_DEADLINE_MS = 15_000;

async function stripe(path: string, init?: { method?: "POST" | "DELETE"; params?: Record<string, string>; key?: string }) {
  const response = await fetchWithDeadline(`https://api.stripe.com/v1${path}`, {
    method: init?.method ?? "GET",
    headers: {
      Authorization: `Bearer ${Deno.env.get("STRIPE_SECRET_KEY")!}`,
      "Stripe-Version": Deno.env.get("STRIPE_API_VERSION") || "2026-02-25.clover",
      ...(init?.params ? { "Content-Type": "application/x-www-form-urlencoded" } : {}),
      ...(init?.key ? { "Idempotency-Key": init.key } : {}),
    },
    ...(init?.params ? { body: new URLSearchParams(init.params) } : {}),
  }, STRIPE_DEADLINE_MS);
  const result = await response.json();
  if (!response.ok) throw new RefundError(result?.error?.code ?? `stripe_${response.status}`, result?.error?.message);
  return result;
}
const stripeGet = (path: string) => stripe(path);

/** Database refusals from `claim_refund`, worded for the admin. */
const CLAIM_MESSAGES: Record<string, [number, string]> = {
  refund_in_progress: [409, "Another refund of this payment is running. Refresh in a minute."],
  request_closed: [409, "This request was already refunded or declined. Refresh the queue."],
  invalid_amount: [400, "The amount must be more than zero and no more than what is left to refund."],
  account_deleted: [409, "The account was deleted. Refund from the Stripe dashboard if it is owed."],
  request_not_found: [404, "This request no longer exists. Refresh the queue."],
  purchase_not_found: [404, "No confirmed payment has this transaction id."],
  forbidden: [403, "Admin access required."],
};

async function cancelSubscriptionFor(transactionId: string, requestId: string): Promise<boolean> {
  if (!transactionId.startsWith("in_")) return false;
  const invoice = await stripeGet(`/invoices/${transactionId}`);
  const subscriptionId = invoiceSubscriptionId(invoice);
  if (!subscriptionId) return false;
  const subscription = await stripeGet(`/subscriptions/${subscriptionId}`);
  if (["canceled", "incomplete_expired"].includes(subscription.status)) return true;
  await stripe(`/subscriptions/${subscriptionId}?invoice_now=false&prorate=false`, {
    method: "DELETE",
    key: `mf-refund-cancel-${requestId}`,
  });
  return true;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authorization = req.headers.get("Authorization");
  if (!authorization) return json({ error: "Unauthorized" }, 401);
  const caller = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: authorization } },
  });
  const { data: { user }, error: authError } = await caller.auth.getUser();
  if (authError || !user) return json({ error: "Unauthorized" }, 401);
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data: role, error: roleError } = await admin.from("user_roles").select("role").eq("user_id", user.id).maybeSingle();
  if (roleError || role?.role !== "admin") return json({ error: "Admin access required." }, 403);

  let body: { request_id?: unknown; transaction_id?: unknown; amount_cents?: unknown; note?: unknown };
  try {
    body = await req.json();
  } catch {
    return json({ error: "Invalid request." }, 400);
  }
  const requestId = typeof body.request_id === "string" && UUID.test(body.request_id) ? body.request_id : null;
  const transactionId = typeof body.transaction_id === "string" && TRANSACTION.test(body.transaction_id) ? body.transaction_id : null;
  const amount = body.amount_cents;
  if ((!requestId && !transactionId) || !Number.isSafeInteger(amount) || (amount as number) <= 0) {
    return json({ error: "Pick a request and an amount." }, 400);
  }
  const note = typeof body.note === "string" ? body.note.slice(0, 1000) : null;

  const { data: claimed, error: claimError } = await admin.rpc("claim_refund", {
    p_admin: user.id,
    p_request: requestId,
    p_transaction_id: requestId ? null : transactionId,
    p_amount_cents: amount,
    p_note: note,
  });
  if (claimError) {
    const known = CLAIM_MESSAGES[claimError.message];
    if (!known) console.error("Refund claim failed", claimError.code, claimError.message);
    return json({ error: known?.[1] ?? "The refund could not be started. Refresh and try again." }, known?.[0] ?? 500);
  }
  const claim = claimed as RefundClaim;

  let refund: { id: string; charge?: { amount_refunded?: number } };
  try {
    const paymentIntent = await paymentIntentFor(stripeGet, claim.transaction_id);
    refund = await stripe("/refunds", {
      method: "POST",
      params: refundParams(claim, paymentIntent),
      key: refundIdempotencyKey(claim),
    });
  } catch (error) {
    const message = refundFailureMessage(error);
    console.error("Stripe refund failed", claim.id, error instanceof RefundError ? error.code : error);
    if (!isDefinitiveRefusal(error)) {
      // A timeout or a Stripe outage may still have refunded. The request
      // stays `processing`, so the retry is pinned to this amount and replays
      // the same idempotent refund.
      return json({ error: message }, 502);
    }
    const { error: recordError } = await admin.rpc("complete_refund", {
      p_request: claim.id, p_ok: false, p_error: message,
    });
    if (recordError) console.error("Recording the failed refund failed", claim.id, recordError.message);
    return json({ error: message }, 502);
  }

  // The money is back with the customer from here on. A failed cancellation
  // must not report the refund as failed, so it only adds a warning.
  let canceled = false;
  let warning: string | null = null;
  if (shouldCancelSubscription(claim)) {
    try {
      canceled = await cancelSubscriptionFor(claim.transaction_id, claim.id);
    } catch (error) {
      console.error("Subscription cancellation after refund failed", claim.id, error instanceof RefundError ? error.code : error);
      warning = "Refunded, but the subscription could not be cancelled. Cancel it in Stripe.";
    }
  }

  const chargeRefunded = refund.charge?.amount_refunded;
  const { error: completeError } = await admin.rpc("complete_refund", {
    p_request: claim.id,
    p_ok: true,
    p_stripe_refund_id: refund.id,
    p_charge_refunded_cents: Number.isSafeInteger(chargeRefunded) ? chargeRefunded : null,
    p_subscription_canceled: canceled,
  });
  if (completeError) {
    // Stripe has refunded; the webhook will still record the amount. The
    // request stays `processing` and can be retaken safely after two minutes.
    console.error("Recording the refund failed", claim.id, completeError.message);
    return json({ refunded: true, refund_id: refund.id, warning: "Refunded in Stripe, but the queue did not update. Refresh in two minutes." });
  }
  return json({ refunded: true, refund_id: refund.id, subscription_canceled: canceled, warning });
});
