/**
 * Field access for Stripe objects that moved between API versions.
 *
 * We pin `2026-02-25.clover`. Since `2025-03-31.basil` the billing period lives
 * on each subscription *item*, not on the subscription, and an invoice names
 * its subscription under `parent.subscription_details`. Reading the old paths
 * returned `undefined`, so every subscription was stored with no period dates
 * (no renewal date shown, allowance windows falling back to the calendar
 * month) and `invoice.paid` / `invoice.payment_failed` were silently ignored.
 * Both shapes are read here so a version change in either direction is safe.
 */

function epochSeconds(value: unknown): number | null {
  return typeof value === "number" && Number.isFinite(value) && value > 0
    ? value
    : null;
}

function toIso(seconds: number | null): string | null {
  return seconds == null ? null : new Date(seconds * 1000).toISOString();
}

export interface SubscriptionPeriod {
  current_period_start: string | null;
  current_period_end: string | null;
}

// deno-lint-ignore no-explicit-any
export function subscriptionPeriod(subscription: any): SubscriptionPeriod {
  const items: unknown[] = Array.isArray(subscription?.items?.data)
    ? subscription.items.data
    : [];
  // A subscription with several items can carry several periods; the billing
  // period the customer sees is the widest one.
  // deno-lint-ignore no-explicit-any
  const starts = items.map((item: any) => epochSeconds(item?.current_period_start))
    .filter((v): v is number => v != null);
  // deno-lint-ignore no-explicit-any
  const ends = items.map((item: any) => epochSeconds(item?.current_period_end))
    .filter((v): v is number => v != null);

  const start = starts.length > 0
    ? Math.min(...starts)
    : epochSeconds(subscription?.current_period_start);
  const end = ends.length > 0
    ? Math.max(...ends)
    : epochSeconds(subscription?.current_period_end);

  return { current_period_start: toIso(start), current_period_end: toIso(end) };
}

// deno-lint-ignore no-explicit-any
export function invoiceSubscriptionId(invoice: any): string | null {
  const candidates = [
    invoice?.parent?.subscription_details?.subscription,
    invoice?.subscription,
  ];
  for (const candidate of candidates) {
    if (typeof candidate === "string" && candidate) return candidate;
    if (typeof candidate?.id === "string" && candidate.id) return candidate.id;
  }
  return null;
}
