import type { Metadata } from "next";
import { redirect } from "next/navigation";
import {
  BatteryLow,
  CalendarClock,
  Crown,
  TriangleAlert,
  Zap,
} from "lucide-react";
import {
  Deck,
  DeckHeader,
  MICRO,
  MUTED,
  Meter,
  NUM,
  PageHead,
  Rail,
  RailCell,
  compact,
  num,
  pct,
} from "@/components/console/kit";
import {
  PlanSelector,
  type SelectablePlan,
} from "@/components/app/plan-selector";
import {
  CreditPackSelector,
  type CreditPack,
} from "@/components/app/credit-pack-selector";
import { canBuyCreditPacks, formatDate, getAccountSnapshot, syncSubscriptionWithStripe } from "@/lib/account";
import { RUNWAY_TONE, creditRunway } from "@/lib/credit-runway";
import { createClient } from "@/lib/supabase/server";
import { requireSupabaseData } from "@/lib/supabase/result";
import { formatMoney } from "@/lib/plans";
import { cn } from "@/lib/utils";

export const metadata: Metadata = {
  title: "Billing",
  robots: { index: false, follow: false },
};

function getStatusBadgeConfig(status: string | null | undefined) {
  if (status === "past_due" || status === "unpaid") {
    return {
      label: status.replace("_", " "),
      dot: "bg-danger shadow-[0_0_6px_rgba(248,113,113,0.5)] [html[data-theme=light]_&]:bg-rose-600 [html[data-theme=light]_&]:shadow-none",
      badge: "border-white/[0.12] bg-danger/[0.08] text-danger shadow-[inset_0_1px_0_0_rgba(255,255,255,0.12)] backdrop-blur-md [html[data-theme=light]_&]:border-rose-600/20 [html[data-theme=light]_&]:bg-rose-500/10 [html[data-theme=light]_&]:text-rose-700 [html[data-theme=light]_&]:shadow-none",
    };
  }
  if (status === "canceled" || status === "incomplete") {
    return {
      label: status.replace("_", " "),
      dot: "bg-warn shadow-[0_0_6px_rgba(251,191,36,0.5)] [html[data-theme=light]_&]:bg-amber-600 [html[data-theme=light]_&]:shadow-none",
      badge: "border-white/[0.12] bg-warn/[0.08] text-warn shadow-[inset_0_1px_0_0_rgba(255,255,255,0.12)] backdrop-blur-md [html[data-theme=light]_&]:border-amber-600/20 [html[data-theme=light]_&]:bg-amber-500/10 [html[data-theme=light]_&]:text-amber-800 [html[data-theme=light]_&]:shadow-none",
    };
  }
  if (status === "trialing") {
    return {
      label: "trialing",
      dot: "bg-info shadow-[0_0_6px_rgba(125,211,252,0.5)] [html[data-theme=light]_&]:bg-sky-600 [html[data-theme=light]_&]:shadow-none",
      badge: "border-white/[0.12] bg-info/[0.08] text-info shadow-[inset_0_1px_0_0_rgba(255,255,255,0.12)] backdrop-blur-md [html[data-theme=light]_&]:border-sky-600/20 [html[data-theme=light]_&]:bg-sky-500/10 [html[data-theme=light]_&]:text-sky-700 [html[data-theme=light]_&]:shadow-none",
    };
  }
  return {
    label: "active",
    dot: "bg-ok shadow-[0_0_6px_rgba(52,211,153,0.5)] [html[data-theme=light]_&]:bg-emerald-600 [html[data-theme=light]_&]:shadow-none",
    badge: "border-white/[0.12] bg-ok/[0.08] text-ok shadow-[inset_0_1px_0_0_rgba(255,255,255,0.12)] backdrop-blur-md [html[data-theme=light]_&]:border-emerald-600/20 [html[data-theme=light]_&]:bg-emerald-500/10 [html[data-theme=light]_&]:text-emerald-700 [html[data-theme=light]_&]:shadow-none",
  };
}

function Figure({ label, value }: { label: string; value: string }) {
  return (
    <div className="min-w-0" title={`${label}: ${value}`}>
      <dt className={cn(MICRO, MUTED, "truncate normal-case tracking-[0.04em]")}>
        {label}
      </dt>
      <dd className={cn(NUM, "mt-1 truncate text-[13px] font-semibold text-ink sm:text-[14px]")}>
        {value}
      </dd>
    </div>
  );
}

export default async function BillingPage({
  searchParams,
}: {
  searchParams: Promise<{ plan?: string; sync?: string }>;
}) {
  // Back from Stripe checkout or the billing portal: reconcile before reading,
  // so the page never shows the plan the visitor just changed.
  const { sync } = await searchParams;
  if (sync === "checkout" || sync === "portal") {
    await syncSubscriptionWithStripe();
  }
  const snapshot = await getAccountSnapshot();
  if (!snapshot) redirect("/sign-in?next=/dashboard/billing");

  const { plan, plans, subscription, usage, currency, packCredits, credit } =
    snapshot;
  const requestedPlanId = (await searchParams).plan;
  const validRequestedPlanId = plans.some(
    (candidate) =>
      candidate.id === requestedPlanId &&
      candidate.id !== subscription?.plan_id,
  )
    ? requestedPlanId
    : undefined;

  // Currency comes from the snapshot, which resolves it from where the request
  // actually came from. This page used to read `profiles.currency` directly,
  // and that column was only ever written by checkout — so a Bangladeshi user
  // who had not bought anything yet saw dollars here while /pricing, which
  // detected region on its own, showed taka.
  const supabase = await createClient();
  const packsResult = await supabase
    .from("credit_packs")
    .select("id,name,credits,price_usd_cents")
    .eq("is_active", true)
    .order("sort_order");

  const packs = (requireSupabaseData(packsResult, "load credit packs") ??
    []) as CreditPack[];
  const packBalance = packCredits;
  const isPaid = (plan?.price_usd_cents ?? 0) > 0;
  const canBuyPacks = canBuyCreditPacks(credit, plan);
  const cancelling = Boolean(subscription?.cancel_at_period_end);
  const pastDue =
    subscription?.status === "past_due" || subscription?.status === "unpaid";
  const inPaymentGrace = credit?.in_payment_grace ?? false;
  // The server's limit already accounts for currency and payment grace.
  const effectiveCreditLimit =
    credit?.credit_limit ??
    (plan?.credit_limit ?? 0);
  const creditsRemaining =
    effectiveCreditLimit < 0
      ? Number.POSITIVE_INFINITY
      : Math.max(0, effectiveCreditLimit - (usage?.total_credits ?? 0)) +
        packBalance;
  const usedShare =
    effectiveCreditLimit > 0
      ? ((usage?.total_credits ?? 0) / effectiveCreditLimit) * 100
      : 0;
  const outOfCredits =
    credit?.is_exhausted ??
    (effectiveCreditLimit >= 0 && creditsRemaining <= 0);
  // Same rule as the apps and the gauge: meeting time left, not "% used".
  const runway = creditRunway(creditsRemaining, effectiveCreditLimit);
  const runningLow = !outOfCredits && runway !== "normal";
  // When the allowance refills: the server's window end, which is monthly
  // even on annual billing and is the calendar month on Free.
  const resetsAt = credit?.resets_at ?? subscription?.current_period_end;

  return (
    <div className="mf-stagger space-y-4">
      <PageHead
        eyebrow="Account"
        title="Billing"
        description="Your plan, what you have used of it this period, and how to change it."
      >
        {(() => {
          const statusCfg = getStatusBadgeConfig(subscription?.status);
          return (
            <span
              className={cn(
                "inline-flex h-6 items-center gap-1.5 rounded-full border px-2.5 text-[11px] font-medium shadow-[inset_0_1px_0_0_rgba(255,255,255,0.08)]",
                statusCfg.badge,
              )}
            >
              <span
                className={cn("size-1.5 shrink-0 rounded-full", statusCfg.dot)}
                aria-hidden="true"
              />
              <span className="capitalize">{statusCfg.label}</span>
            </span>
          );
        })()}
        {isPaid ? (
          <span className="inline-flex h-6 items-center gap-1.5 rounded-full border border-white/[0.14] bg-gradient-to-b from-white/[0.08] to-[#f0d59e]/[0.05] px-2.5 text-[11px] font-semibold tracking-[-0.01em] text-[#f0d59e] shadow-[inset_0_1px_0_0_rgba(255,255,255,0.18)] backdrop-blur-md [html[data-theme=light]_&]:border-amber-600/25 [html[data-theme=light]_&]:bg-amber-500/10 [html[data-theme=light]_&]:text-amber-800 [html[data-theme=light]_&]:shadow-xs">
            <Crown className="size-3 text-[#f0d59e] [html[data-theme=light]_&]:text-amber-700" aria-hidden="true" />
            <span>{plan?.name ?? "Premium"}</span>
          </span>
        ) : (
          <span className="inline-flex h-6 items-center gap-1.5 rounded-full border border-white/[0.1] bg-gradient-to-b from-white/[0.06] to-white/[0.015] px-2.5 text-[11px] font-medium tracking-[-0.01em] text-ink-secondary shadow-[inset_0_1px_0_0_rgba(255,255,255,0.1)] backdrop-blur-md [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:text-neutral-600 [html[data-theme=light]_&]:shadow-xs">
            <Zap className="size-3 text-ink-tertiary [html[data-theme=light]_&]:text-neutral-500" aria-hidden="true" />
            <span>{plan?.name ?? "Free"}</span>
          </span>
        )}
        {isPaid && currency ? (
          <span className="inline-flex h-6 items-center rounded-full border border-white/[0.1] bg-gradient-to-b from-white/[0.06] to-white/[0.015] px-2.5 text-[10.5px] font-semibold tracking-wide text-ink-tertiary shadow-[inset_0_1px_0_0_rgba(255,255,255,0.08)] backdrop-blur-md [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:text-neutral-600 [html[data-theme=light]_&]:shadow-xs">
            {currency.toUpperCase()}
          </span>
        ) : null}
      </PageHead>

      {/* Anything that needs the user's attention comes first. */}
      {pastDue ? (
        <Deck className="flex items-start gap-3 border-danger/25 bg-danger-dim p-3.5 sm:px-4 sm:py-3">
          <TriangleAlert
            aria-hidden="true"
            className="mt-0.5 size-3.5 shrink-0 text-danger"
          />
          <div>
            <p className="text-[12px] font-semibold text-danger">
              Payment failed
            </p>
            <p className="mt-0.5 text-[11px] leading-relaxed text-danger/85">
              {inPaymentGrace && credit?.grace_ends_at
                ? `Your ${plan?.name ?? "plan"} stays active until ${formatDate(credit.grace_ends_at)} while we retry the card. Update it in the Stripe portal to avoid moving to Free.`
                : "Your plan has moved to Free. Update your card in the Stripe portal to restore it."}
            </p>
          </div>
        </Deck>
      ) : null}

      {outOfCredits ? (
        <Deck className="flex items-start gap-3 border-danger/25 bg-danger-dim p-3.5 sm:px-4 sm:py-3">
          <BatteryLow
            aria-hidden="true"
            className="mt-0.5 size-3.5 shrink-0 text-danger"
          />
          <div>
            <p className="text-[12px] font-semibold text-danger">
              You&apos;re out of credits
            </p>
            <p className="mt-0.5 text-[11px] leading-relaxed text-danger/85">
              {canBuyPacks ? (
                <>
                  Add a{" "}
                  <a href="#credit-packs" className="underline underline-offset-2 hover:opacity-80 active:opacity-60">
                    Boost pack
                  </a>{" "}
                  to keep going right away, or{" "}
                  <a href="#plans" className="underline underline-offset-2 hover:opacity-80 active:opacity-60">
                    upgrade your plan
                  </a>
                </>
              ) : (
                <>
                  <a href="#plans" className="underline underline-offset-2 hover:opacity-80 active:opacity-60">
                    Choose a plan
                  </a>{" "}
                  to keep going right away
                </>
              )}
              .{resetsAt ? ` Your monthly credits refill on ${formatDate(resetsAt)}.` : ""}{" "}
              A meeting already in progress can finish on a small overdraft,
              repaid from your next pack.
            </p>
          </div>
        </Deck>
      ) : runningLow ? (
        <Deck className="flex items-start gap-3 border-warn/25 bg-warn-dim p-3.5 sm:px-4 sm:py-3">
          <BatteryLow
            aria-hidden="true"
            className="mt-0.5 size-3.5 shrink-0 text-warn"
          />
          <div>
            <p className="text-[12px] font-semibold text-warn">
              {pct(usedShare)} of this month&apos;s credits used
            </p>
            <p className="mt-0.5 text-[11px] leading-relaxed text-warn/85">
              {canBuyPacks ? (
                <>
                  A{" "}
                  <a href="#credit-packs" className="underline underline-offset-2 hover:opacity-80 active:opacity-60">
                    Boost pack
                  </a>{" "}
                  lasts 30 days and is only used once your allowance runs out.
                </>
              ) : (
                <>
                  A{" "}
                  <a href="#plans" className="underline underline-offset-2 hover:opacity-80 active:opacity-60">
                    paid plan
                  </a>{" "}
                  gives you more credits every month.
                </>
              )}
              {resetsAt ? ` Allowance refills ${formatDate(resetsAt)}.` : ""}
            </p>
          </div>
        </Deck>
      ) : null}

      {cancelling ? (
        <Deck className="flex items-start gap-3 border-warn/25 bg-warn-dim p-3.5 sm:px-4 sm:py-3">
          <CalendarClock
            aria-hidden="true"
            className="mt-0.5 size-3.5 shrink-0 text-warn"
          />
          <div>
            <p className="text-[12px] font-semibold text-warn">
              Subscription ends {formatDate(subscription?.current_period_end)}
            </p>
            <p className="mt-0.5 text-[11px] leading-relaxed text-warn/85">
              You keep full access until then. Resubscribe any time below.
            </p>
          </div>
        </Deck>
      ) : null}

      {isPaid ? (
        <a
          href="/billing/change"
          className="inline-flex min-h-[44px] items-center text-xs text-ink-secondary underline underline-offset-4 hover:text-ink active:opacity-70"
        >
          Review or undo a scheduled plan change
        </a>
      ) : null}

      <Rail className="lg:grid-cols-4">
        <RailCell
          label="Current plan"
          value={plan?.name ?? "Free"}
          sub={
            plan
              ? `${formatMoney(plan.price_usd_cents)}${plan.price_usd_cents > 0 ? " / month" : ""}`
              : "No charge"
          }
        />
        <RailCell
          label="Credits used"
          value={num(Math.round(usage?.total_credits ?? 0))}
          unit={
            effectiveCreditLimit > 0
              ? `of ${compact(effectiveCreditLimit)}`
              : undefined
          }
          tone={runway === "normal" ? undefined : RUNWAY_TONE[runway]}
          sub={
            effectiveCreditLimit > 0
              ? `${pct(usedShare)} of this period's allowance`
              : "unmetered on this plan"
          }
        />
        <RailCell
          label="Credits remaining"
          value={
            Number.isFinite(creditsRemaining)
              ? num(creditsRemaining, Number.isInteger(creditsRemaining) ? 0 : 1)
              : "Flexible"
          }
          unit={Number.isFinite(creditsRemaining) ? "credits" : undefined}
          tone={outOfCredits ? "danger" : undefined}
          sub={`monthly balance + ${num(packBalance, Number.isInteger(packBalance) ? 0 : 1)} pack credits`}
          tip="Local transcription uses no cloud transcription credits."
        />
        <RailCell
          label="Credits refill"
          value={resetsAt ? formatDate(resetsAt) : "—"}
          tone={cancelling ? "warn" : undefined}
          sub={
            cancelling && subscription?.current_period_end
              ? `plan ends ${formatDate(subscription.current_period_end)}`
              : isPaid && subscription?.current_period_end
                ? `next charge ${formatDate(subscription.current_period_end)}`
                : "monthly allowance"
          }
        />
      </Rail>

      <div className="grid grid-cols-12 gap-3 sm:gap-4">
        <Deck className="col-span-12 lg:col-span-7">
          <DeckHeader
            tone="brand"
            title="This billing period"
            note="Pack credits are used after your monthly allowance is exhausted."
          />
          <div className="space-y-4 p-3.5 sm:p-4">
            <Meter
              label="Monthly credits"
              pct={Math.min(usedShare, 100)}
              tone={RUNWAY_TONE[runway]}
              value={num(Math.round(usage?.total_credits ?? 0))}
              trailing={
                <span className={cn(NUM, "shrink-0 text-[10px]", MUTED)}>
                  {effectiveCreditLimit > 0
                    ? `of ${compact(effectiveCreditLimit)}`
                    : "unmetered"}
                </span>
              }
            />
            <dl className="grid grid-cols-3 gap-2 border-t border-hairline-subtle pt-3 sm:gap-x-6 sm:gap-y-3">
              <Figure
                label="Pack balance"
                value={`${num(packBalance, Number.isInteger(packBalance) ? 0 : 1)} credits`}
              />
              <Figure
                label="Requests"
                value={num(usage?.total_requests ?? 0)}
              />
              <Figure
                label="Audio processed"
                value={`${num(usage?.total_minutes ?? 0, 1)} min`}
              />
            </dl>
          </div>
        </Deck>

        <Deck className="col-span-12 lg:col-span-5">
          <DeckHeader
            title="Payment and pricing"
            note="Cards, invoices and receipts live in the Stripe customer portal — we never store card details."
          />
          <div className="p-3.5 sm:p-4">
            <p className={cn(MICRO, MUTED, "mb-2.5")}>
              Credit cost by capability
            </p>
            {/* Priced by capability, not by the engine behind it: which
                provider serves a lane is routing we change as we tune, and
                naming it here would read as a commitment. */}
            <dl className="mf-stagger-tight divide-y divide-hairline-subtle">
              {[
                ["Live transcription", "7.8 / lane-min"],
                ["Refined transcription", "~4.5 / min"],
                ["AI answers", "by answer length"],
                ["Screen understanding", "5 min reserve"],
              ].map(([label, price]) => (
                <div
                  key={label}
                  className="mf-row-nudge flex items-baseline justify-between gap-2 py-2 sm:gap-3"
                >
                  <dt className="text-[12px] text-ink-secondary">{label}</dt>
                  <dd className={cn(NUM, "text-[12px] text-ink")}>{price}</dd>
                </div>
              ))}
            </dl>
          </div>
        </Deck>
      </div>

      {canBuyPacks ? (
        <section id="credit-packs" className="space-y-3 scroll-mt-20 sm:scroll-mt-24">
          <PageHead
            as="h2"
            eyebrow="Add-on balance"
            title="Credit Boost"
            description="Ran out before your plan refills? A Boost covers the next meeting. For more every month, a larger plan is better value."
          />
          <CreditPackSelector packs={packs} />
        </section>
      ) : null}

      <section id="plans" className="space-y-3 scroll-mt-20 sm:scroll-mt-24">
        <PageHead
          as="h2"
          eyebrow="Change plan"
          title={isPaid ? "Move to another tier" : "Upgrade"}
          description="Upgrades take effect immediately with prorated billing. Lower plans and switches from annual to monthly billing start when your current paid period ends."
        />
        <PlanSelector
          plans={plans as SelectablePlan[]}
          currentPlanId={subscription?.plan_id ?? "free"}
          hasPaidPlan={isPaid}
          requestedPlanId={validRequestedPlanId}
          cancelling={cancelling}
        />
      </section>
    </div>
  );
}
