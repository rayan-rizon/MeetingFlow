import { subscriptionPeriod } from "./stripe-subscription.ts";

// Stripe's portal cannot defer changes between separate products. Keep the
// existing price IDs and use schedules for lower tiers / shorter commitments.
export function deferredPlanChange(
  current: any,
  target: any,
  currentCredits: number,
  targetCredits: number,
): boolean {
  return (targetCredits === -1 ? Infinity : targetCredits) <
      (currentCredits === -1 ? Infinity : currentCredits) ||
    (current.recurring?.interval === "year" &&
      target.recurring?.interval === "month") ||
    (current.recurring?.interval === target.recurring?.interval &&
      target.unit_amount < current.unit_amount);
}
export const scheduleOwner = "meeting-flow-plan-change";
export function changePageUrl(
  plan?: string,
  annual = false,
  cancel = false,
  account?: string,
): string {
  const url = new URL(
    "/billing/change",
    Deno.env.get("SITE_URL") || "https://www.meetingflowapp.com",
  );
  if (plan) {
    url.searchParams.set("plan", plan);
    url.searchParams.set("interval", annual ? "annual" : "monthly");
  }
  if (cancel) url.searchParams.set("action", "cancel");
  if (account) url.searchParams.set("account", account);
  return url.toString();
}

export function scheduleParameters(
  subscription: any,
  schedule: any,
  targetPrice: any,
): Record<string, string> {
  const period = subscriptionPeriod(subscription);
  const end = period.current_period_end
    ? Date.parse(period.current_period_end) / 1000
    : 0;
  const phase = schedule.phases?.find((p: any) =>
    p.start_date === schedule.current_phase?.start_date
  );
  if (
    !phase || end <= Date.now() / 1000 ||
    subscription.items?.data?.length !== 1 ||
    subscription.items.data[0].quantity !== 1
  ) {
    throw new Error(
      "This subscription needs support before its plan can be changed.",
    );
  }
  const params: Record<string, string> = {
    end_behavior: "release",
    proration_behavior: "none",
    "metadata[app]": scheduleOwner,
    "phases[0][start_date]": String(phase.start_date),
    "phases[0][end_date]": String(end),
    "phases[0][items][0][price]": subscription.items.data[0].price.id,
    "phases[0][items][0][quantity]": "1",
    "phases[0][proration_behavior]": "none",
    "phases[1][start_date]": String(end),
    "phases[1][items][0][price]": targetPrice.id,
    "phases[1][items][0][quantity]": "1",
    "phases[1][duration][interval]": targetPrice.recurring.interval,
    "phases[1][duration][interval_count]": "1",
    "phases[1][proration_behavior]": "none",
  };
  // Retain the current phase's payment/tax settings and existing discount IDs.
  // Referencing a discount (rather than recreating its coupon) keeps its expiry.
  const discounts = (subscription.discounts ?? phase.discounts ?? []).map((
    discount: any,
  ) =>
    typeof discount === "string" ? discount : discount.id ?? discount.discount
  );
  if (
    discounts.some((id: unknown) =>
      typeof id !== "string" || !id.startsWith("di_")
    )
  ) {
    throw new Error(
      "Contact support to preserve this subscription discount when changing plans.",
    );
  }
  for (const index of [0, 1]) {
    for (
      const field of [
        "collection_method",
        "default_payment_method",
        "default_tax_rates",
        "automatic_tax",
        "invoice_settings",
        "billing_thresholds",
        "transfer_data",
        "application_fee_percent",
        "on_behalf_of",
        "description",
        "metadata",
      ]
    ) {
      const value = phase[field];
      if (value != null) encode(params, `phases[${index}][${field}]`, value);
    }
    for (const [i, id] of discounts.entries()) {
      params[`phases[${index}][discounts][${i}][discount]`] = id;
    }
  }
  if (phase.trial_end && phase.trial_end > Date.now() / 1000) {
    params["phases[0][trial_end]"] = String(phase.trial_end);
  }
  return params;
}
function encode(params: Record<string, string>, key: string, value: any) {
  if (Array.isArray(value)) {
    value.forEach((v, i) => encode(params, `${key}[${i}]`, v));
  } else if (value && typeof value === "object") {
    if (value.id) params[key] = value.id;
    else {for (const [k, v] of Object.entries(value)) {
        if (v != null) encode(params, `${key}[${k}]`, v);
      }}
  } else params[key] = String(value);
}
