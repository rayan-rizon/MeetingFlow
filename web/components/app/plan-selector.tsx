"use client";

import { useEffect, useRef, useState } from "react";
import { motion } from "framer-motion";
import { Check, ExternalLink, Loader2, Minus, TicketPercent, X } from "lucide-react";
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
          className="relative inline-flex items-center rounded-full border border-hairline bg-surface-overlay p-1 shadow-panel"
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
                  "relative z-10 flex min-w-[104px] items-center justify-center rounded-full px-5 py-2 text-sm font-semibold transition-colors duration-200 ease-[cubic-bezier(0.23,1,0.32,1)] cursor-pointer select-none active:scale-[0.98]",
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
                <span className="relative z-10">{option === "annual" ? "Annual" : "Monthly"}</span>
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
        <div className="flex flex-col gap-4 rounded-2xl border border-hairline bg-surface-overlay p-4 shadow-panel sm:flex-row sm:items-center sm:justify-between">
          <div className="flex items-start gap-3">
            <span
              aria-hidden="true"
              className="grid size-9 shrink-0 place-items-center rounded-xl border border-hairline bg-white/[0.04]"
            >
              <TicketPercent className="size-4 text-ink-secondary" />
            </span>
            <div>
              <label htmlFor="billing-promo" className="text-[13.5px] font-semibold text-ink">
                Have a promo code?
              </label>
              <p className="mt-0.5 text-xs text-ink-tertiary">
                It takes money off the first payment of a new subscription.
              </p>
            </div>
          </div>

          <div className="w-full sm:w-64">
            <div className="relative">
              <input
                id="billing-promo"
                aria-invalid={error?.recovery === "edit" || undefined}
                aria-describedby={
                  error?.recovery === "edit"
                    ? "billing-error"
                    : promoCode.trim()
                      ? "billing-promo-status"
                      : undefined
                }
                value={promoCode}
                onChange={(event) => { setPromoCode(event.target.value.toUpperCase()); setError(null); }}
                placeholder="Enter code"
                autoComplete="off"
                spellCheck={false}
                maxLength={32}
                className={cn(
                  "h-10 w-full rounded-xl border bg-black/30 ps-3 pe-9 font-sans text-[13px] font-semibold uppercase tracking-wide text-ink outline-none transition-[border-color,box-shadow] duration-150 placeholder:font-normal placeholder:normal-case placeholder:tracking-normal placeholder:text-ink-faint focus:border-brand-400/60 focus:ring-2 focus:ring-brand-400/15",
                  error?.recovery === "edit"
                    ? "border-danger/60"
                    : promoCode.trim()
                      ? "border-brand-400/40"
                      : "border-hairline-strong",
                )}
              />
              {promoCode ? (
                <button
                  type="button"
                  onClick={() => { setPromoCode(""); setError(null); document.getElementById("billing-promo")?.focus(); }}
                  aria-label="Clear promo code"
                  className="absolute inset-y-0 end-1 my-auto grid size-8 cursor-pointer place-items-center rounded-lg text-ink-faint transition-colors hover:text-ink"
                >
                  <X className="size-3.5" aria-hidden="true" />
                </button>
              ) : null}
            </div>
            {/* Stripe checks the code at checkout; this only confirms it will
                be sent, so it never claims a discount it cannot verify. */}
            {promoCode.trim() && error?.recovery !== "edit" ? (
              <p id="billing-promo-status" className="mt-1.5 flex items-center gap-1.5 text-[12px] text-ink-tertiary">
                <Check className="size-3.5 text-brand-300" aria-hidden="true" />
                Applied when you choose a plan below
              </p>
            ) : null}
          </div>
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
          const annualTotal = annualTotalCents(priceCents, plan.price_usd_annual_cents);
          const annualSavingsPercent = priceCents > 0
            ? Math.round(((priceCents * 12 - annualTotal) / (priceCents * 12)) * 100)
            : 0;
          const effectiveCredits = plan.credit_limit;

          return (
            <article
              key={plan.id}
              id={`plan-${plan.id}`}
              className={cn(
                // The panel surface, so the cards stand off the page; the
                // featured plan adds a warm border and wash, nothing louder.
                "relative isolate flex scroll-mt-24 flex-col rounded-2xl border bg-surface-overlay p-5 shadow-panel transition-colors",
                isRequested
                  ? "border-brand-400/70 ring-2 ring-brand-400/15"
                  : copy?.featured
                    ? "border-brand-400/35"
                    : "border-hairline hover:border-hairline-strong",
              )}
            >
              {copy?.featured || isRequested ? (
                <span
                  aria-hidden="true"
                  className="pointer-events-none absolute inset-x-0 top-0 -z-10 h-32 rounded-t-2xl bg-gradient-to-b from-brand-400/[0.08] to-transparent"
                />
              ) : null}

              {copy?.badge ? (
                <span className="absolute -top-3 start-6 z-10">
                  <span
                    className={cn(
                      "inline-flex items-center rounded-full border bg-surface-overlay px-3 py-1 font-sans text-[12px] font-medium",
                      copy.featured
                        ? "border-brand-400/40 text-brand-300"
                        : "border-hairline-strong text-ink-secondary",
                    )}
                  >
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
                  {formatMoney(annualTotal)} billed yearly
                  {annualSavingsPercent > 0 ? ` · Save ${annualSavingsPercent}%` : ""}
                </p>
              ) : (
                <p className="mt-1 text-xs text-ink-faint">Billed monthly</p>
              )}

              <dl className="mt-5 grid grid-cols-2 gap-2 rounded-xl border border-hairline-subtle bg-white/[0.03] p-3">
                <div>
                  <dt className="text-[12px] font-medium text-ink-tertiary">
                    Cost-based credits
                  </dt>
                  <dd className="tabular mt-1 text-[15px] font-bold text-ink">
                    {effectiveCredits < 0
                      ? "∞"
                      : effectiveCredits.toLocaleString()}
                  </dd>
                </div>
                <div>
                  <dt className="text-[12px] font-medium text-ink-tertiary">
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
                      <Check className="mt-0.5 size-3.5 shrink-0 text-ink-secondary" />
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
