"use client";

import { useEffect, useRef, useState } from "react";
import { motion } from "framer-motion";
import { Check, ExternalLink, Loader2, Minus } from "lucide-react";
import { StatusPill } from "@/components/ui/primitives";
import {
  annualMonthlyCents,
  annualTotalCents,
  formatMoney,
  planCopy,
  type PlanCopy,
} from "@/lib/plans";
import { cn } from "@/lib/utils";

import { RecoveryNotice } from "@/components/app/recovery-notice";
import { readUserResponse, userFailure, UserRequestError, type UserFailure } from "@/lib/user-errors";

export type SelectablePlan = {
  id: string;
  name: string;
  price_usd_cents: number;
  price_usd_annual_cents?: number | null;
  credit_limit: number;
  usage_limit_minutes: number;
};

type Billing = "monthly" | "annual";

export function PlanSelector({
  plans,
  currentPlanId,
  hasPaidPlan,
  requestedPlanId,
  cancelling = false,
}: {
  plans: SelectablePlan[];
  currentPlanId: string;
  hasPaidPlan: boolean;
  requestedPlanId?: string;
  /** The subscription is already set to end; the link offers renewal instead. */
  cancelling?: boolean;
}) {
  const [billing, setBilling] = useState<Billing>("monthly");
  const [pending, setPending] = useState<string | null>(null);
  const [error, setError] = useState<UserFailure | null>(null);
  const retry = useRef<(() => void) | null>(null);
  const [promoCode, setPromoCode] = useState("");
  const checkoutRequestIds = useRef<Record<string, string>>({});

  const paid = plans
    .filter((plan) => plan.price_usd_cents > 0)
    .sort((a, b) => a.price_usd_cents - b.price_usd_cents);

  useEffect(() => {
    if (!requestedPlanId) return;
    const card = document.getElementById(`plan-${requestedPlanId}`);
    if (!card) return;

    const frame = requestAnimationFrame(() => {
      card.scrollIntoView({
        behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches
          ? "auto"
          : "smooth",
        block: "center",
      });
    });

    return () => cancelAnimationFrame(frame);
  }, [requestedPlanId]);

  async function checkout(planId: string) {
    setPending(planId);
    retry.current = () => { void checkout(planId); };
    setError(null);
    const intentKey = [planId, billing, promoCode.trim().toUpperCase()].join(":");
    const requestId = checkoutRequestIds.current[intentKey] ?? crypto.randomUUID();
    checkoutRequestIds.current[intentKey] = requestId;
    try {
      const response = await fetch("/api/billing/checkout", {
        method: "POST",
        signal: AbortSignal.timeout(20_000),
        headers: {
          "Content-Type": "application/json",
          "Idempotency-Key": requestId,
        },
        // No `currency`: the server derives it from the request's geo-IP, so
        // sending one here would be ignored. It was previously trusted, which
        // made the local price available to anyone who edited the payload.
        body: JSON.stringify({
          planId,
          billingInterval: billing,
          expectedPriceCents: billing === "annual" ? annualTotalCents(plans.find(plan => plan.id === planId)!.price_usd_cents, plans.find(plan => plan.id === planId)!.price_usd_annual_cents) : plans.find(plan => plan.id === planId)!.price_usd_cents,
          promoCode: promoCode.trim() || undefined,
        }),
      });
      const payload = await readUserResponse<{ url?: string }>(response, "checkout");
      if (typeof payload.url !== "string") throw new UserRequestError(userFailure("checkout"));
      delete checkoutRequestIds.current[intentKey];
      window.location.assign(payload.url);
    } catch (caught) {
      setError(userFailure("checkout", caught));
      setPending(null);
    }
  }

  // `cancel` opens Stripe's cancellation page, which carries the one-time
  // win-back offer; the general portal does not offer cancelling at all.
  async function openPortal(flow?: "cancel") {
    setPending(flow ?? "portal");
    retry.current = () => { void openPortal(flow); };
    setError(null);
    try {
      const response = await fetch("/api/billing/portal", {
        method: "POST",
        signal: AbortSignal.timeout(20_000),
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(flow ? { flow } : {}),
      });
      const payload = await readUserResponse<{ url?: string }>(response, "portal");
      if (typeof payload.url !== "string") throw new UserRequestError(userFailure("portal"));
      window.location.assign(payload.url);
    } catch (caught) {
      setError(userFailure("portal", caught));
      setPending(null);
    }
  }

  return (
    <div className="space-y-5">
      {/* Billing interval toggle */}
      <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
        <div
          role="radiogroup"
          aria-label="Billing interval"
          className="relative inline-flex items-center rounded-full border border-hairline bg-white/[0.03] p-1 shadow-[0_2px_12px_rgba(0,0,0,0.4)]"
        >
          {(["monthly", "annual"] as const).map((option) => {
            const isSelected = billing === option;
            return (
              <button
                key={option}
                type="button"
                role="radio"
                aria-checked={isSelected}
                onClick={() => { setBilling(option); setError(null); }}
                className={cn(
                  "relative z-10 flex items-center justify-center gap-1.5 rounded-full px-4 py-1.5 text-[13px] font-semibold capitalize transition-all duration-200 cursor-pointer select-none active:scale-[0.96]",
                  isSelected
                    ? "text-brand-fg font-bold"
                    : "text-ink-secondary hover:text-ink",
                )}
              >
                {isSelected && (
                  <motion.div
                    layoutId="planSelectorBillingPill"
                    className="absolute inset-0 rounded-full bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] shadow-btn-3d"
                    transition={{
                      type: "spring",
                      stiffness: 500,
                      damping: 35,
                      mass: 0.8,
                    }}
                  />
                )}
                <span className="relative z-10">{option}</span>
                {option === "annual" ? (
                  <span
                    className={cn(
                      "relative z-10 inline-flex items-center rounded-full px-1.5 py-0.5 font-sans text-[10px] font-bold tracking-tight transition-colors duration-200",
                      isSelected
                        ? "bg-black/20 text-white"
                        : "text-brand-300",
                    )}
                  >
                    Billed yearly
                  </span>
                ) : null}
              </button>
            );
          })}
        </div>

        {hasPaidPlan ? (
          <button
            type="button"
            onClick={() => openPortal()}
            disabled={pending !== null}
            className="inline-flex h-10 items-center gap-2 rounded-full border border-hairline bg-white/[0.04] px-4 text-[13px] font-semibold text-ink transition-colors hover:bg-white/[0.08] disabled:opacity-60"
          >
            {pending === "portal" ? (
              <Loader2 className="size-4 animate-spin" />
            ) : (
              <ExternalLink className="size-4" />
            )}
            Manage in Stripe
          </button>
        ) : null}
      </div>

      {hasPaidPlan ? (
        <div className="flex justify-end">
          <button
            type="button"
            onClick={() => openPortal("cancel")}
            disabled={pending !== null}
            className="inline-flex items-center gap-1.5 text-[12px] font-medium text-ink-secondary underline-offset-4 hover:text-ink hover:underline disabled:opacity-60"
          >
            {pending === "cancel" ? <Loader2 className="size-3.5 animate-spin" /> : null}
            {cancelling ? "Renew subscription" : "Cancel subscription"}
          </button>
        </div>
      ) : null}

      {error ? <RecoveryNotice id="billing-error" failure={error} onRetry={() => retry.current?.()} onEdit={() => document.getElementById("billing-promo")?.focus()} returnTo="/dashboard/billing" /> : null}

      {!hasPaidPlan ? (
        <div className="flex flex-col gap-2 rounded-xl border border-hairline-subtle bg-white/[0.02] p-4 sm:flex-row sm:items-center sm:justify-between">
          <div>
            <label htmlFor="billing-promo" className="text-[13px] font-semibold text-ink">
              Promo code
            </label>
            <p className="mt-0.5 text-xs text-ink-tertiary">
              New subscriptions only: enter your code here before checkout for a discount on the first payment.
            </p>
          </div>
          <input
            id="billing-promo"
            aria-invalid={error?.recovery === "edit" || undefined}
            aria-describedby={error?.recovery === "edit" ? "billing-error" : undefined}
            value={promoCode}
            onChange={(event) => { setPromoCode(event.target.value.toUpperCase()); setError(null); }}
            placeholder="Enter code"
            autoComplete="off"
            maxLength={32}
            className="h-10 w-full rounded-xl border border-hairline bg-black/20 px-3 font-sans text-[13px] uppercase text-ink outline-none transition-colors placeholder:text-ink-faint focus:border-brand-400/60 sm:w-52"
          />
        </div>
      ) : null}

      <div className="grid gap-5 lg:grid-cols-3">
        {paid.map((plan) => {
          const copy: PlanCopy | undefined = planCopy(plan.id);
          const isCurrent = plan.id === currentPlanId;
          const isRequested = plan.id === requestedPlanId;
          const priceCents =
            plan.price_usd_cents;
          const shown =
            billing === "annual" ? annualMonthlyCents(priceCents, plan.price_usd_annual_cents) : priceCents;
          const effectiveCredits = plan.credit_limit;

          return (
            <article
              key={plan.id}
              id={`plan-${plan.id}`}
              className={cn(
                "relative flex scroll-mt-24 flex-col rounded-2xl border p-5 transition-colors",
                isRequested
                  ? "border-brand-400/70 bg-brand-400/[0.08] ring-2 ring-brand-400/15"
                  : copy?.featured
                    ? "border-brand-400/35 bg-brand-400/[0.05]"
                    : "border-hairline-subtle bg-white/[0.02] hover:border-hairline",
              )}
            >
              {copy?.badge ? (
                <span className="absolute -top-3 start-6 z-10">
                  <span className="inline-flex items-center gap-1.5 rounded-full border border-brand-400/40 bg-surface-base px-3 py-1 font-sans text-[10.5px] font-bold uppercase tracking-wider text-brand-300 shadow-[0_4px_12px_rgba(0,0,0,0.8)] ring-1 ring-brand-400/20">
                    <span className="size-1.5 rounded-full bg-brand-400 animate-pulse" />
                    {copy.badge}
                  </span>
                </span>
              ) : null}

              <div className="flex items-start justify-between gap-3">
                <h2 className="font-display text-xl font-bold text-ink">
                  {plan.name}
                </h2>
                {isCurrent ? (
                  <StatusPill tone="ok">Current</StatusPill>
                ) : isRequested ? (
                  <StatusPill tone="brand">Selected</StatusPill>
                ) : null}
              </div>

              <p className="mt-2 min-h-10 text-[13px] leading-relaxed text-ink-tertiary">
                {copy?.tagline ?? "Higher limits for heavier weeks."}
              </p>

              <p className="mt-5 flex items-baseline gap-1.5">
                <span className="tabular text-4xl font-bold text-ink">
                  {formatMoney(shown)}
                </span>
                <span className="text-[13px] text-ink-tertiary">/ month</span>
              </p>
              {billing === "annual" ? (
                <p className="mt-1 text-xs text-ink-faint">
                  Billed yearly · {formatMoney(annualTotalCents(priceCents, plan.price_usd_annual_cents))} up front
                </p>
              ) : (
                <p className="mt-1 text-xs text-ink-faint">Billed monthly</p>
              )}

              <dl className="mt-5 grid grid-cols-2 gap-2 rounded-xl border border-hairline-subtle bg-white/[0.02] p-3">
                <div>
                  <dt className="text-[10px] font-semibold uppercase tracking-wider text-ink-tertiary">
                    Cost-based credits
                  </dt>
                  <dd className="tabular mt-1 text-[15px] font-bold text-ink">
                    {effectiveCredits < 0
                      ? "∞"
                      : effectiveCredits.toLocaleString()}
                  </dd>
                </div>
                <div>
                  <dt className="text-[10px] font-semibold uppercase tracking-wider text-ink-tertiary">
                    Saved profiles
                  </dt>
                  <dd className="tabular mt-1 text-[15px] font-bold text-ink">
                    {(copy?.maxProfiles ?? 1) < 0
                      ? "Unlimited"
                      : (copy?.maxProfiles ?? 1).toLocaleString()}
                  </dd>
                </div>
              </dl>

              <ul className="mt-5 flex-1 space-y-2.5">
                {(copy?.features ?? []).map((feature) => (
                  <li
                    key={feature.label}
                    className="flex items-start gap-2.5 text-[13px]"
                  >
                    {feature.included ? (
                      <Check className="mt-0.5 size-3.5 shrink-0 text-brand-400" />
                    ) : (
                      <Minus className="mt-0.5 size-3.5 shrink-0 text-ink-faint" />
                    )}
                    <span
                      className={
                        feature.included ? "text-ink-secondary" : "text-ink-faint"
                      }
                    >
                      {feature.label}
                    </span>
                  </li>
                ))}
              </ul>

              <button
                type="button"
                onClick={() => checkout(plan.id)}
                disabled={pending !== null || isCurrent}
                className={cn(
                  "mt-5 inline-flex h-11 items-center justify-center gap-2 rounded-xl text-[13px] font-bold transition-all disabled:cursor-not-allowed",
                  isCurrent
                    ? "border border-hairline bg-white/[0.03] text-ink-tertiary shadow-[inset_0_1px_0_0_rgba(255,255,255,0.02)]"
                    : copy?.featured
                      ? "bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] text-brand-fg shadow-btn-3d hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-active disabled:opacity-60 disabled:hover:translate-y-0"
                      : "border border-white/10 bg-gradient-to-b from-white/[0.08] to-white/[0.02] text-ink shadow-btn-3d-dark hover:border-white/15 hover:from-white/[0.12] hover:to-white/[0.04] hover:shadow-btn-3d-dark-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-dark-active disabled:opacity-60 disabled:hover:translate-y-0",
                )}
              >
                {pending === plan.id ? (
                  <Loader2 className="size-4 animate-spin" />
                ) : null}
                {isCurrent
                  ? "Your current plan"
                  : (copy?.cta ?? `Choose ${plan.name}`)}
              </button>
            </article>
          );
        })}
      </div>

      <p className="text-xs text-ink-faint">
        Credits cover live transcription, AI answers, vision, retries, and
        reports. Time is an estimate based on typical overall usage, not an STT-only limit.
        {" Payments and invoices are handled by Stripe; we never see your card details."}
      </p>
    </div>
  );
}
