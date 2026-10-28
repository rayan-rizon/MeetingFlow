import { strict as assert } from "node:assert";
import {
  isDefinitiveRefusal,
  paymentIntentFor,
  RefundError,
  refundFailureMessage,
  refundIdempotencyKey,
  refundParams,
  shouldCancelSubscription,
  type RefundClaim,
} from "./refunds.ts";

const claim: RefundClaim = {
  id: "33333333-3333-4333-8333-333333333333",
  transaction_id: "in_123",
  user_id: "11111111-1111-4111-8111-111111111111",
  amount_cents: 1500,
  currency: "USD",
  purchase_type: "subscription",
  rule: "new_subscription",
  full: true,
};

Deno.test("packs refund their own payment intent without a Stripe lookup", async () => {
  const intent = await paymentIntentFor(() => {
    throw new Error("no lookup expected");
  }, "pi_abc");
  assert.equal(intent, "pi_abc");
});

Deno.test("invoices refund the paid payment intent on their payments list", async () => {
  const paths: string[] = [];
  const intent = await paymentIntentFor((path) => {
    paths.push(path);
    return Promise.resolve({
      data: [
        { status: "canceled", payment: { type: "payment_intent", payment_intent: "pi_failed" } },
        { status: "paid", payment: { type: "payment_intent", payment_intent: { id: "pi_paid" } } },
      ],
    });
  }, "in_123");
  assert.equal(intent, "pi_paid");
  assert.deepEqual(paths, ["/invoice_payments?invoice=in_123&limit=10"]);
});

Deno.test("an invoice with no paid payment refuses instead of guessing", async () => {
  await assert.rejects(
    paymentIntentFor(() => Promise.resolve({ data: [] }), "in_123"),
    (error: unknown) => error instanceof RefundError && error.code === "no_payment_intent",
  );
  await assert.rejects(
    paymentIntentFor(() => Promise.resolve({}), "ch_123"),
    (error: unknown) => error instanceof RefundError && error.code === "unknown_transaction",
  );
});

Deno.test("refund parameters carry the amount, reason and request", () => {
  const params = refundParams(claim, "pi_paid");
  assert.equal(params.payment_intent, "pi_paid");
  assert.equal(params.amount, "1500");
  assert.equal(params.reason, "requested_by_customer");
  assert.equal(params["metadata[refund_request]"], claim.id);
  assert.equal(refundParams({ ...claim, rule: "duplicate" }, "pi_paid").reason, "duplicate");
});

Deno.test("a retry of the same refund reuses its idempotency key", () => {
  assert.equal(refundIdempotencyKey(claim), refundIdempotencyKey({ ...claim }));
  assert.notEqual(refundIdempotencyKey(claim), refundIdempotencyKey({ ...claim, amount_cents: 700 }));
});

Deno.test("only a full subscription refund cancels the subscription", () => {
  assert.equal(shouldCancelSubscription(claim), true);
  assert.equal(shouldCancelSubscription({ ...claim, purchase_type: "renewal" }), true);
  assert.equal(shouldCancelSubscription({ ...claim, full: false }), false);
  assert.equal(shouldCancelSubscription({ ...claim, purchase_type: "credit_pack" }), false);
});

Deno.test("unknown outcomes are not treated as refusals", () => {
  assert.equal(isDefinitiveRefusal(new RefundError("charge_disputed")), true);
  assert.equal(isDefinitiveRefusal(new RefundError("stripe_503")), false);
  assert.equal(isDefinitiveRefusal(new RefundError("idempotency_key_in_use")), false);
  assert.equal(isDefinitiveRefusal(new Error("timeout")), false);
});

Deno.test("failure messages are worded for the admin", () => {
  assert.match(refundFailureMessage(new RefundError("charge_disputed")), /dispute/);
  assert.match(refundFailureMessage(new RefundError("other", "Card expired")), /Card expired/);
  assert.match(refundFailureMessage(new Error("boom")), /cannot refund twice/);
});
