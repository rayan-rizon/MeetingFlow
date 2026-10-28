/**
 * The Stripe half of an approved refund. The database decides *whether* a
 * payment may be refunded (`refund_eligibility`, `claim_refund`); this module
 * only turns a claimed request into Stripe calls and Stripe's answer into a
 * message an admin can act on.
 */

// deno-lint-ignore no-explicit-any
type StripeGet = (path: string) => Promise<any>;

export type RefundClaim = {
  id: string;
  transaction_id: string;
  user_id: string;
  amount_cents: number;
  currency: string;
  purchase_type: "subscription" | "renewal" | "credit_pack";
  rule: string;
  full: boolean;
};

/**
 * The payment intent behind a confirmed purchase. Credit packs are recorded by
 * their payment intent; subscription payments by their invoice, whose payment
 * has lived on the invoice payments list since `2025-03-31.basil`.
 */
export async function paymentIntentFor(stripeGet: StripeGet, transactionId: string): Promise<string> {
  if (/^pi_[A-Za-z0-9]+$/.test(transactionId)) return transactionId;
  if (!/^in_[A-Za-z0-9]+$/.test(transactionId)) throw new RefundError("unknown_transaction");
  const payments = await stripeGet(`/invoice_payments?invoice=${encodeURIComponent(transactionId)}&limit=10`);
  // deno-lint-ignore no-explicit-any
  const paid = (payments?.data ?? []).find((p: any) => p?.status === "paid" && p?.payment?.type === "payment_intent");
  const intent = paid?.payment?.payment_intent;
  const id = typeof intent === "string" ? intent : intent?.id;
  if (typeof id !== "string" || !id.startsWith("pi_")) throw new RefundError("no_payment_intent");
  return id;
}

/** Form fields for `POST /v1/refunds`. */
export function refundParams(claim: RefundClaim, paymentIntentId: string): Record<string, string> {
  return {
    payment_intent: paymentIntentId,
    amount: String(claim.amount_cents),
    reason: claim.rule === "duplicate" ? "duplicate" : "requested_by_customer",
    "metadata[app]": "meeting-flow",
    "metadata[refund_request]": claim.id,
    "metadata[user_id]": claim.user_id,
    "expand[]": "charge",
  };
}

/**
 * Keyed on the request and the amount, so a retried call (a double click, a
 * timeout, a claim retaken after a crash) replays the first refund instead of
 * issuing a second one.
 */
export function refundIdempotencyKey(claim: Pick<RefundClaim, "id" | "amount_cents">): string {
  return `mf-refund-${claim.id}-${claim.amount_cents}`;
}

/** The policy: a full refund of a subscription charge ends that subscription. */
export function shouldCancelSubscription(claim: RefundClaim): boolean {
  return claim.full && (claim.purchase_type === "subscription" || claim.purchase_type === "renewal");
}

export class RefundError extends Error {
  constructor(readonly code: string, readonly stripeMessage?: string) {
    super(code);
    this.name = "RefundError";
  }
}

const STRIPE_REFUND_MESSAGES: Record<string, string> = {
  charge_already_refunded: "Stripe says this payment is already refunded in full.",
  charge_disputed: "This payment is disputed. Respond to the dispute in Stripe instead of refunding.",
  amount_too_large: "The amount is more than is left to refund on this payment.",
  unknown_transaction: "This payment is not a Stripe invoice or payment intent.",
  no_payment_intent: "Stripe has no paid payment for this invoice.",
  balance_insufficient: "The Stripe balance cannot cover this refund right now.",
};

/**
 * Whether Stripe definitely did not refund. Timeouts, 5xx answers and a
 * concurrent use of the idempotency key leave the outcome unknown.
 */
export function isDefinitiveRefusal(error: unknown): boolean {
  return error instanceof RefundError &&
    !/^stripe_5\d\d$/.test(error.code) &&
    error.code !== "idempotency_key_in_use" &&
    error.code !== "rate_limit";
}

/** A short, admin-facing reason for a failed refund. Never echoes card data. */
export function refundFailureMessage(error: unknown): string {
  if (error instanceof RefundError) {
    return STRIPE_REFUND_MESSAGES[error.code] ??
      (error.stripeMessage ? `Stripe refused the refund: ${error.stripeMessage.slice(0, 200)}` : "Stripe refused the refund.");
  }
  // A timeout may still have refunded. Retrying is safe: the idempotency key
  // replays the same refund rather than issuing another.
  return "Stripe did not confirm the refund. Retry in two minutes; it cannot refund twice.";
}
