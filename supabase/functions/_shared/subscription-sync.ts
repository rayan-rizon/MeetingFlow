const ENTITLING = new Set(["active", "trialing", "past_due"]);

/**
 * A subscription bought with a promotion is only entitled after the Stripe
 * webhook has matched it to a promo reservation (and, for regional currencies,
 * to a local payment method). A manual sync has neither check, so it must not be
 * the first thing to grant one. A subscription the account already runs on keeps
 * syncing as usual: its renewals were admitted before.
 */
export function deferToWebhook(
  // deno-lint-ignore no-explicit-any
  stripeSubscription: any,
  recordedStripeSubscriptionId: string | null | undefined,
): boolean {
  if (!stripeSubscription?.metadata?.promo_code_id) return false;
  if (!ENTITLING.has(stripeSubscription.status)) return false;
  return recordedStripeSubscriptionId !== stripeSubscription.id;
}
