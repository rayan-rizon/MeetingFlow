/**
 * The win-back offer shown in the cancellation flow: 30% off the next three
 * months. It is a Stripe coupon limited to Meeting Flow's plan products, so it
 * cannot discount the other product billed on this account, and it carries no
 * promotion code, so the only way to redeem it is the portal's offer.
 *
 * Eligibility (see `winbackEligibility`) keeps it a retention tool rather than
 * a discount anyone can collect: a paid month behind the subscription, no
 * discount already on it, and one offer per account (`claim_winback_offer`).
 */

import { meetingFlowPlanProducts } from "./stripe-portal.ts";

// deno-lint-ignore no-explicit-any
type StripeGet = (path: string) => Promise<any>;
// deno-lint-ignore no-explicit-any
type StripePost = (path: string, params: Record<string, string>, idempotencyKey?: string) => Promise<any>;

const COUPON_MARKER = "meeting-flow-winback";
const COUPON_VERSION = "1";
export const WINBACK_PERCENT_OFF = 30;
export const WINBACK_MONTHS = 3;
/** Subscribing and cancelling at once must not be the way to a discount. */
const MIN_SUBSCRIPTION_AGE_SECONDS = 25 * 24 * 60 * 60;

let cachedCouponId: string | null = null;

// deno-lint-ignore no-explicit-any
export async function ensureWinbackCoupon(
  supabase: any,
  stripeGet: StripeGet,
  stripePost: StripePost,
): Promise<string> {
  if (cachedCouponId) return cachedCouponId;

  let startingAfter = "";
  for (let page = 0; page < 5; page++) {
    const list = await stripeGet(`/coupons?limit=100${startingAfter}`);
    // deno-lint-ignore no-explicit-any
    const match = (list?.data ?? []).find((coupon: any) =>
      coupon?.valid &&
      coupon?.metadata?.app === COUPON_MARKER &&
      coupon?.metadata?.version === COUPON_VERSION
    );
    if (match?.id) {
      cachedCouponId = match.id;
      return match.id;
    }
    if (!list?.has_more || !list.data?.length) break;
    startingAfter = `&starting_after=${list.data[list.data.length - 1].id}`;
  }

  const products = [...(await meetingFlowPlanProducts(supabase, stripeGet)).keys()];
  if (products.length === 0) throw new Error("No Meeting Flow products to scope the coupon to");

  const params: Record<string, string> = {
    percent_off: String(WINBACK_PERCENT_OFF),
    duration: "repeating",
    duration_in_months: String(WINBACK_MONTHS),
    name: `Stay: ${WINBACK_PERCENT_OFF}% off for ${WINBACK_MONTHS} months`,
    "metadata[app]": COUPON_MARKER,
    "metadata[version]": COUPON_VERSION,
  };
  products.forEach((product, index) => {
    params[`applies_to[products][${index}]`] = product;
  });
  const created = await stripePost("/coupons", params, `${COUPON_MARKER}-v${COUPON_VERSION}`);
  cachedCouponId = created.id;
  return created.id;
}

/**
 * Whether this Stripe subscription may be shown the offer at all. The
 * once-per-account rule is applied afterwards, in the database.
 */
// deno-lint-ignore no-explicit-any
export function winbackEligibility(subscription: any, nowSeconds = Math.floor(Date.now() / 1000)):
  { eligible: boolean; reason?: string } {
  if (subscription?.status !== "active") return { eligible: false, reason: "not_active" };
  if (subscription?.cancel_at_period_end) return { eligible: false, reason: "already_cancelling" };
  const discounts = Array.isArray(subscription?.discounts) ? subscription.discounts : [];
  if (discounts.length > 0 || subscription?.discount) return { eligible: false, reason: "already_discounted" };
  const started = Number(subscription?.start_date ?? subscription?.created ?? 0);
  if (!started || nowSeconds - started < MIN_SUBSCRIPTION_AGE_SECONDS) {
    return { eligible: false, reason: "too_new" };
  }
  return { eligible: true };
}
