export type ConfirmedPurchase = {
  transaction_id: string;
  user_id: string;
  product_id: string;
  purchase_type: "subscription" | "renewal" | "credit_pack";
  amount_cents: number;
  currency: string;
  occurred_at: string;
  /** What a promo code or coupon took off an invoice. Refunds treat it as final. */
  discount_cents: number;
};

function invoiceDiscount(invoice: Record<string, any>): number {
  const amounts = Array.isArray(invoice.total_discount_amounts) ? invoice.total_discount_amounts : [];
  return amounts.reduce(
    (sum: number, entry: any) => sum + (Number.isSafeInteger(entry?.amount) && entry.amount > 0 ? entry.amount : 0),
    0,
  );
}

// Called only after ownership and fulfillment have been validated by the webhook.
// Subscriptions use invoice.paid alone; Checkout and its PaymentIntent must not
// create a second purchase for the same subscription payment.
export function confirmedPurchase(
  object: Record<string, any>,
  kind: "invoice" | "checkout" | "topup",
  userId: string,
  productId: string,
  eventCreated: number,
): ConfirmedPurchase | null {
  if (object.livemode !== true) return null;
  const paid = kind === "invoice"
    ? object.paid === true && object.status === "paid"
    : kind === "checkout"
    ? object.payment_status === "paid"
    : object.status === "succeeded";
  const amount = kind === "invoice"
    ? object.amount_paid
    : kind === "checkout"
    ? object.amount_total
    : object.amount_received;
  const transaction = kind === "checkout" ? object.payment_intent : object.id;
  const currency = String(object.currency ?? "").toUpperCase();
  if (!paid || !Number.isSafeInteger(amount) || amount <= 0) return null;
  // Meeting Flow only sells USD and grandfathered BDT, both two decimal currencies.
  if (
    !/^(USD|BDT)$/.test(currency) || typeof transaction !== "string" ||
    !/^(in|pi)_[A-Za-z0-9]+$/.test(transaction) || !userId || !productId ||
    !Number.isSafeInteger(eventCreated) || eventCreated <= 0
  ) throw new Error("Invalid confirmed purchase");
  return {
    transaction_id: transaction,
    user_id: userId,
    product_id: productId,
    purchase_type: kind === "invoice"
      ? object.billing_reason === "subscription_cycle"
        ? "renewal"
        : "subscription"
      : "credit_pack",
    amount_cents: amount,
    currency,
    occurred_at: new Date(eventCreated * 1000).toISOString(),
    discount_cents: kind === "invoice" ? invoiceDiscount(object) : 0,
  };
}
