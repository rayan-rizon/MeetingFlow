import {
  type EmailDetail,
  escapeHtml,
  renderEmailDocument,
} from "./email-layout.ts";
export { escapeHtml };
export type EmailPayload = Record<string, unknown>;
const billingUrl = "https://www.meetingflowapp.com/dashboard/billing";
export function renderLifecycleEmail(kind: string, p: EmailPayload) {
  const plan = typeof p.plan === "string"
    ? (/^[a-z0-9_-]+$/i.test(p.plan)
      ? p.plan.replace(/[_-]/g, " ").replace(/\b\w/g, (c) => c.toUpperCase())
      : p.plan)
    : "current";
  const date = typeof p.period_end === "string" &&
      Number.isFinite(Date.parse(p.period_end))
    ? new Date(p.period_end).toLocaleDateString("en-US", {
      year: "numeric",
      month: "long",
      day: "numeric",
      timeZone: "UTC",
    })
    : "the end of your billing period";
  const credits = Math.max(0, Math.floor(Number(p.credits) || 0))
    .toLocaleString("en-US");
  let amount = "";
  if (
    Number.isFinite(p.amount_cents) && typeof p.currency === "string" &&
    /^[A-Z]{3}$/.test(p.currency)
  ) {
    try {
      amount = new Intl.NumberFormat("en-US", {
        style: "currency",
        currency: p.currency,
      }).format(Number(p.amount_cents) / 100);
    } catch { /* optional detail */ }
  }
  const messages: Record<string, [string, string]> = {
    subscription_started: [
      "Your Meeting Flow subscription is active",
      `Your ${plan} subscription payment${
        amount ? ` of ${amount}` : ""
      } was confirmed. Your plan is ready to use.`,
    ],
    subscription_renewed: [
      "Your Meeting Flow subscription renewed",
      `Your ${plan} subscription renewed successfully${
        amount ? ` for ${amount}` : ""
      }. Your current billing period ends on ${date}.`,
    ],
    payment_received: [
      "Your Meeting Flow payment was received",
      `Your subscription payment${
        amount ? ` of ${amount}` : ""
      } was confirmed. You can review your plan and invoices in Billing.`,
    ],
    payment_failed: [
      "Action needed: Meeting Flow payment failed",
      "We could not collect your subscription payment. Please update your payment method in Billing. Stripe may retry the payment. Paid features have a limited grace period; Billing shows your current access.",
    ],
    payment_recovered: [
      "Your Meeting Flow subscription is restored",
      "Your subscription is active again. You can continue using your paid plan.",
    ],
    plan_changed: [
      "Your Meeting Flow plan changed",
      `Your subscription is now on the ${plan} plan. Review your current allowance and billing details below.`,
    ],
    cancellation_scheduled: [
      "Your Meeting Flow cancellation is scheduled",
      `Your subscription will end on ${date}. You can continue using your current plan until then and resume renewal in Billing.`,
    ],
    cancellation_reversed: [
      "Your Meeting Flow subscription will continue",
      `Your cancellation was reversed. Your ${plan} subscription will continue to renew. Review the next billing date in Billing.`,
    ],
    subscription_ended: [
      "Your Meeting Flow subscription ended",
      "Your paid subscription has ended. Your account now uses the Free plan. You can review your account and available plans in Billing.",
    ],
    credits_purchased: [
      "Your Meeting Flow credits are ready",
      `${credits} credits were added to your account${
        amount ? ` after your ${amount} payment` : ""
      }. Credit packs do not expire.`,
    ],
    credits_reversed: [
      "Your Meeting Flow credit balance was adjusted",
      `${credits} purchased credits were reversed following a refund or payment dispute. Review your remaining balance in Billing.`,
    ],
    credits_low: [
      "Your Meeting Flow credits are running low",
      `You have about ${
        Math.max(0, Math.floor(Number(p.remaining) || 0))
      } credits remaining. Review your balance or add credits to keep using Meeting Flow.`,
    ],
    credits_exhausted: [
      "Your Meeting Flow credits are used up",
      `You have used your available credits. Your plan allowance resets on ${date}. You can review your balance, buy a credit pack, or change plans in Billing. A running meeting may have a limited overdraft allowance.`,
    ],
    renewal_upcoming: [
      "Your Meeting Flow renewal is coming up",
      `Your ${plan} subscription is scheduled to renew on ${date}. Review your plan, payment method, and invoices in Billing.`,
    ],
    subscription_ending: [
      "Your Meeting Flow subscription ends soon",
      `Your subscription is scheduled to end on ${date}. You can resume renewal in Billing if you want to continue your paid plan.`,
    ],
    trial_started: [
      "Your Meeting Flow trial is active",
      `Your ${plan} trial is ready. Review the trial end date and billing details in Billing.`,
    ],
    trial_ending: [
      "Your Meeting Flow trial ends soon",
      `Your trial ends on ${date}. Review your subscription and payment settings before the trial ends.`,
    ],
    payment_grace_ended: [
      "Your Meeting Flow payment grace period ended",
      "Your payment is still overdue and the paid-plan grace period has ended. Your account now uses Free-plan access. Update your payment method in Billing to restore your subscription.",
    ],
  };
  const message = messages[kind];
  if (!message) throw new Error("Unsupported lifecycle email kind");
  const [subject, body] = message;
  const heading = subject.replace(/^Your Meeting Flow /, "").replace(
    /^Action needed: Meeting Flow /,
    "",
  );
  const title = heading.charAt(0).toUpperCase() + heading.slice(1);
  const details: EmailDetail[] = [];
  if (
    typeof p.plan === "string" &&
    !["subscription_ended", "payment_grace_ended"].includes(kind)
  ) details.push({ label: "Plan", value: plan });
  if (amount) {
    details.push({
      label: kind === "payment_failed" ? "Amount due" : "Amount paid",
      value: amount,
    });
  }
  if (["credits_purchased", "credits_reversed"].includes(kind)) {
    details.push({
      label: kind === "credits_reversed" ? "Credits reversed" : "Credits added",
      value: credits,
    });
  }
  if (kind === "credits_low") {
    details.push({
      label: "Credits remaining",
      value: Math.max(0, Math.floor(Number(p.remaining) || 0)).toLocaleString(
        "en-US",
      ),
    });
  }
  if (
    typeof p.period_end === "string" &&
    Number.isFinite(Date.parse(p.period_end))
  ) {
    const label = ["credits_low", "credits_exhausted"].includes(kind)
      ? "Allowance resets (UTC)"
      : ["cancellation_scheduled", "subscription_ending"].includes(kind)
      ? "Access ends (UTC)"
      : kind === "renewal_upcoming"
      ? "Renewal date (UTC)"
      : kind === "trial_ending"
      ? "Trial ends (UTC)"
      : "Billing period ends (UTC)";
    details.push({ label, value: date });
  }
  const actionLabel = ["payment_failed", "payment_grace_ended"].includes(kind)
    ? "Update payment"
    : ["credits_low", "credits_exhausted"].includes(kind)
    ? "Manage credits"
    : [
        "subscription_started",
        "subscription_renewed",
        "payment_received",
        "credits_purchased",
      ].includes(kind)
    ? "View billing"
    : "Manage subscription";
  const note = ["payment_failed", "payment_grace_ended"].includes(kind)
    ? "If you have already updated your payment method, check Billing for the latest payment status."
    : "You can review your current plan, balance, and payment history securely in your account.";
  const text = `${title}\n\n${body}\n\n${
    details.map((d) => `${d.label}: ${d.value}`).join("\n")
  }\n\n${actionLabel}: ${billingUrl}\n\n${note}\n\nSupport: support@meetingflowapp.com\nSent by Meeting Flow about your account.`;
  const html = renderEmailDocument({
    icon: kind.startsWith("credits_")
      ? "wallet"
      : ["payment_failed", "payment_grace_ended"].includes(kind)
      ? "card"
      : [
          "renewal_upcoming",
          "subscription_ending",
          "trial_ending",
          "cancellation_scheduled",
        ].includes(kind)
      ? "clock"
      : [
          "subscription_started",
          "subscription_renewed",
          "payment_received",
          "payment_recovered",
        ].includes(kind)
      ? "check"
      : "card",
    title: subject,
    heading: title,
    preheader: body,
    body,
    details,
    action: { label: actionLabel, url: billingUrl },
    note,
    category: kind.startsWith("credits_")
      ? "Credit balance"
      : "Subscription update",
  });
  return { subject, text, html };
}
export function retryableEmailStatus(status: number) {
  return status === 429 || status === 409 || status >= 500;
}
