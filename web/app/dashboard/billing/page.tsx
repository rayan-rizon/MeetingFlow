import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { CalendarClock, CreditCard, Receipt, TriangleAlert } from "lucide-react";
import {
  Card,
  Meter,
  Panel,
  SectionHeader,
  StatusPill,
} from "@/components/ui/primitives";
import { PlanSelector, type SelectablePlan } from "@/components/app/plan-selector";
import { CreditPackSelector, type CreditPack } from "@/components/app/credit-pack-selector";
import {
  formatDate,
  getAccountSnapshot,
  subscriptionTone,
} from "@/lib/account";
import { createClient } from "@/lib/supabase/server";
import { formatMoney } from "@/lib/plans";

export const metadata: Metadata = {
  title: "Billing",
  robots: { index: false, follow: false },
};

export default async function BillingPage() {
  const snapshot = await getAccountSnapshot();
  if (!snapshot) redirect("/sign-in?next=/dashboard/billing");

  const { user, plan, plans, subscription, usage } = snapshot;

  // Currency preference is stored on the profile by the checkout flow.
  const supabase = await createClient();
  const [profileResult, packsResult, packBalanceResult] = await Promise.all([
    supabase.from("profiles").select("currency").eq("id", user.id).maybeSingle(),
    supabase.from("credit_packs")
      .select("id,name,credits,credits_bdt,price_usd_cents,price_bdt_cents")
      .eq("is_active", true)
      .order("sort_order"),
    supabase.from("credit_pack_balances")
      .select("available_credits")
      .eq("user_id", user.id)
      .maybeSingle(),
  ]);

  const currency = profileResult.data?.currency === "BDT" ? "BDT" : "USD";
  const packs = (packsResult.data ?? []) as CreditPack[];
  const packBalance = Number(packBalanceResult.data?.available_credits ?? 0);
  const isPaid = (plan?.price_usd_cents ?? 0) > 0;
  const cancelling = Boolean(subscription?.cancel_at_period_end);
  const pastDue = subscription?.status === "past_due";
  const effectiveCreditLimit = currency === "BDT"
    ? (plan?.credit_limit_bdt ?? plan?.credit_limit ?? 0)
    : (plan?.credit_limit ?? 0);
  const monthlyRemaining = effectiveCreditLimit < 0
    ? Number.POSITIVE_INFINITY
    : Math.max(0, effectiveCreditLimit - (usage?.total_credits ?? 0));
  const mixedMinutesRemaining = Number.isFinite(monthlyRemaining)
    ? Math.floor((monthlyRemaining + packBalance) / 17)
    : null;

  return (
    <div className="space-y-6">
      <SectionHeader
        eyebrow="Account"
        title="Billing"
        description="Your plan, what you have used of it this period, and how to change it."
      />

      {/* Anything that needs the user's attention comes first. */}
      {pastDue ? (
        <div className="flex items-start gap-3 rounded-xl border border-danger/25 bg-danger-dim p-4">
          <TriangleAlert className="mt-0.5 size-4 shrink-0 text-danger" />
          <div>
            <p className="text-[13px] font-semibold text-danger">
              Payment failed
            </p>
            <p className="mt-1 text-[13px] text-danger/85">
              Update your card in the Stripe portal to keep your plan active.
            </p>
          </div>
        </div>
      ) : null}

      {cancelling ? (
        <div className="flex items-start gap-3 rounded-xl border border-warn/25 bg-warn-dim p-4">
          <CalendarClock className="mt-0.5 size-4 shrink-0 text-warn" />
          <div>
            <p className="text-[13px] font-semibold text-warn">
              Subscription ends {formatDate(subscription?.current_period_end)}
            </p>
            <p className="mt-1 text-[13px] text-warn/85">
              You keep full access until then. Resubscribe any time below.
            </p>
          </div>
        </div>
      ) : null}

      <div className="grid gap-5 lg:grid-cols-[minmax(0,1fr)_320px]">
        {/* Current subscription */}
        <Panel className="p-5">
          <div className="flex flex-wrap items-start justify-between gap-4">
            <div>
              <p className="mf-eyebrow">Current plan</p>
              <h2 className="mt-2 font-display text-3xl font-bold text-ink">
                {plan?.name ?? "Free"}
              </h2>
              <p className="mt-1 text-sm text-ink-secondary">
                {plan
                  ? `${formatMoney(currency === "BDT" ? plan.price_bdt_cents : plan.price_usd_cents, currency)}${plan.price_usd_cents > 0 ? " / month" : ""}`
                  : "No charge"}
              </p>
            </div>
            <div className="flex flex-wrap items-center gap-2">
              <StatusPill tone={subscriptionTone(subscription?.status)}>
                {subscription?.status ?? "active"}
              </StatusPill>
              {isPaid ? <StatusPill tone="neutral">{currency}</StatusPill> : null}
            </div>
          </div>

          <div className="mt-6 grid gap-5 sm:grid-cols-2">
            <Meter
              label="Monthly cost-based credits"
              used={usage?.total_credits ?? 0}
              limit={effectiveCreditLimit}
            />
            <div className="rounded-xl border border-hairline-subtle bg-white/[0.02] p-4">
              <p className="mf-eyebrow">Typical assisted time left</p>
              <p className="tabular mt-2 text-2xl font-bold text-ink">
                {mixedMinutesRemaining === null ? "Flexible" : `~${mixedMinutesRemaining} min`}
              </p>
              <p className="mt-1 text-xs text-ink-tertiary">
                AI + two audio lanes + vision + reports · {packBalance.toFixed(1)} pack credits
              </p>
            </div>
          </div>

          <dl className="mt-6 grid gap-4 border-t border-hairline-subtle pt-6 sm:grid-cols-3">
            <div>
              <dt className="mf-eyebrow">Period started</dt>
              <dd className="tabular mt-1.5 text-[15px] text-ink">
                {formatDate(subscription?.current_period_start)}
              </dd>
            </div>
            <div>
              <dt className="mf-eyebrow">
                {cancelling ? "Access ends" : "Renews"}
              </dt>
              <dd className="tabular mt-1.5 text-[15px] text-ink">
                {formatDate(subscription?.current_period_end)}
              </dd>
            </div>
            <div>
              <dt className="mf-eyebrow">Audio processed</dt>
              <dd className="tabular mt-1.5 text-[15px] text-ink">
                {(usage?.total_minutes ?? 0).toFixed(1)} min
              </dd>
            </div>
          </dl>
        </Panel>

        <aside className="space-y-5">
          <Card className="p-5">
            <div className="mb-4 flex items-center gap-2.5">
              <span className="flex size-8 items-center justify-center rounded-lg border border-hairline-subtle bg-white/[0.03] text-ink-tertiary">
                <CreditCard className="size-4" />
              </span>
              <p className="text-[13px] font-semibold text-ink">
                Payment method
              </p>
            </div>
            <p className="text-[13px] leading-relaxed text-ink-tertiary">
              Cards, invoices and receipts live in the Stripe customer portal.
              We never store card details.
            </p>
          </Card>

          <Card className="p-5">
            <div className="mb-4 flex items-center gap-2.5">
              <span className="flex size-8 items-center justify-center rounded-lg border border-hairline-subtle bg-white/[0.03] text-ink-tertiary">
                <Receipt className="size-4" />
              </span>
              <p className="text-[13px] font-semibold text-ink">
                How credits are spent
              </p>
            </div>
            <ul className="space-y-2 text-[13px] text-ink-tertiary">
              <li className="flex justify-between gap-3">
                <span>Live Flux STT</span>
                <span className="tabular text-ink-secondary">7.8 / lane-min</span>
              </li>
              <li className="flex justify-between gap-3">
                <span>Nova fallback STT</span>
                <span className="tabular text-ink-secondary">~4.5 / min</span>
              </li>
              <li className="flex justify-between gap-3">
                <span>AI answers</span>
                <span className="tabular text-ink-secondary">measured tokens</span>
              </li>
              <li className="flex justify-between gap-3">
                <span>Screen understanding</span>
                <span className="tabular text-ink-secondary">5 min reserve</span>
              </li>
            </ul>
          </Card>
        </aside>
      </div>

      <section id="credit-packs" className="space-y-5 scroll-mt-24">
        <SectionHeader
          eyebrow="Add-on balance"
          title="Credit packs"
          description="For a heavy week without moving to a larger monthly plan."
        />
        <CreditPackSelector packs={packs} currency={currency} />
      </section>

      <section id="plans" className="space-y-5 scroll-mt-24">
        <SectionHeader
          eyebrow="Change plan"
          title={isPaid ? "Move to another tier" : "Upgrade"}
          description="Switching takes effect immediately; the remainder of your current period is prorated by Stripe."
        />
        <PlanSelector
          plans={plans as SelectablePlan[]}
          currentPlanId={subscription?.plan_id ?? "free"}
          currency={currency}
          hasPaidPlan={isPaid}
        />
      </section>
    </div>
  );
}
