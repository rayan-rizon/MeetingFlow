"use client";

import { useEffect, useRef, useState } from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { Check, Crown, ExternalLink, Loader2, Minus, TicketPercent, X } from "lucide-react";
import { BorderBeam } from "@/components/ui/landing-effects";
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

const SMOOTH_OUT_EASE = [0.22, 1, 0.36, 1] as const;
const REEL_DIGITS = [
  0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9,
] as const;

function RollingPrice({
  value,
  billing,
  free,
}: {
  value: string;
  billing: Billing;
  free?: boolean;
}) {
  if (free) {
    return (
      <span className="tabular inline-block text-3xl font-extrabold tracking-tight text-white sm:text-4xl">
        {value}
      </span>
    );
  }

  let digitOrder = 0;

  return (
    <span className="tabular inline-flex items-baseline text-3xl font-extrabold tracking-tight text-white sm:text-4xl">
      <span className="sr-only">{value}</span>
      <span aria-hidden="true" className="inline-flex items-center">
        {value.split("").map((char, index) => {
          const digit = Number.parseInt(char, 10);
          if (Number.isNaN(digit)) {
            return (
              <span key={`sep-${index}`} className="inline-block leading-[1.15]">
                {char}
              </span>
            );
          }

          const staggerIndex = digitOrder++;
          const targetIndex = billing === "annual" ? 10 + digit : digit;

          return (
            <span
              key={`digit-${staggerIndex}`}
              className="relative inline-flex h-[1.15em] overflow-hidden leading-[1.15] [mask-image:linear-gradient(to_bottom,transparent_0%,#000_14%,#000_86%,transparent_100%)] [-webkit-mask-image:linear-gradient(to_bottom,transparent_0%,#000_14%,#000_86%,transparent_100%)]"
            >
              <span className="invisible select-none">8</span>
              <span
                className="absolute inset-x-0 top-0 flex flex-col items-center will-change-transform transition-transform duration-[900ms] ease-[cubic-bezier(0.22,1,0.36,1)] motion-reduce:transition-none"
                style={{
                  transform: `translate3d(0, -${targetIndex * 5}%, 0)`,
                  transitionDelay: `${staggerIndex * 65}ms`,
                }}
              >
                {REEL_DIGITS.map((num, reelIdx) => (
                  <span
                    key={reelIdx}
                    className="flex h-[1.15em] items-center justify-center select-none"
                  >
                    {num}
                  </span>
                ))}
              </span>
            </span>
          );
        })}
      </span>
    </span>
  );
}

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
  const reduceMotion = useReducedMotion();
  const slideDir = billing === "annual" ? 1 : -1;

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
          className="relative grid w-full grid-cols-2 rounded-full border border-white/[0.10] bg-surface-overlay/90 p-1 sm:p-1.5 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.06),0_4px_20px_rgba(0,0,0,0.7)] backdrop-blur-md sm:inline-flex sm:w-auto"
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
                  "relative z-10 flex min-w-[92px] items-center justify-center rounded-full px-4.5 py-2 text-[13px] font-semibold transition-[color,transform] duration-150 ease-out cursor-pointer select-none active:scale-[0.96] sm:min-w-[110px] sm:px-6 sm:py-2.5 sm:text-sm",
                  isSelected
                    ? "text-brand-fg"
                    : "text-ink-secondary hover:text-ink",
                )}
              >
                {isSelected && (
                  <motion.div
                    layoutId="planSelectorBillingPill"
                    className="absolute inset-0 rounded-full bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] shadow-btn-3d"
                    transition={
                      reduceMotion
                        ? { duration: 0 }
                        : {
                            duration: 0.35,
                            ease: SMOOTH_OUT_EASE,
                          }
                    }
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
            className="inline-flex h-11 w-full items-center justify-center gap-2 rounded-full border border-hairline bg-white/[0.04] px-4 text-[13px] font-semibold text-ink transition-colors hover:bg-white/[0.08] active:scale-[0.98] disabled:opacity-60 sm:h-10 sm:w-auto"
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
                  "h-11 w-full rounded-xl border bg-black/30 ps-3 pe-9 font-sans text-base font-semibold uppercase tracking-wide text-ink outline-none transition-[border-color,box-shadow] duration-150 placeholder:font-normal placeholder:normal-case placeholder:tracking-normal placeholder:text-ink-faint focus:border-brand-400/60 focus:ring-2 focus:ring-brand-400/15 sm:h-10 sm:text-[13px]",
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
          const priceCents = plan.price_usd_cents;
          const shown =
            billing === "annual" ? annualMonthlyCents(priceCents, plan.price_usd_annual_cents) : priceCents;
          const annualTotal = annualTotalCents(priceCents, plan.price_usd_annual_cents);
          const annualSavingsPercent = priceCents > 0
            ? Math.round(((priceCents * 12 - annualTotal) / (priceCents * 12)) * 100)
            : 0;
          const hasAnnualSavings =
            annualTotal < priceCents * 12 && annualSavingsPercent > 0;
          const regularMonthlyPrice = formatMoney(priceCents);
          const formattedPrice = formatMoney(shown);
          const billingSubtext = billing === "annual"
            ? `${formatMoney(annualTotal)} billed yearly${
                annualSavingsPercent > 0 ? ` · Save ${annualSavingsPercent}%` : ""
              }`
            : "Billed monthly";
          const effectiveCredits = plan.credit_limit;

          const card = (
            <article
              className={cn(
                "relative isolate flex h-full flex-col justify-between rounded-2xl p-4 sm:p-5 md:p-6",
                "backdrop-blur-2xl backdrop-saturate-150 transition-all duration-300 ease-out",
                copy?.featured || isRequested
                  ? "border border-white/[0.14] bg-gradient-to-b from-white/[0.08] via-surface-overlay/85 to-[#070707]/95 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.18),0_16px_44px_-10px_rgba(255,85,0,0.22)] group-hover:border-white/[0.25] group-hover:shadow-[inset_0_1px_0_0_rgba(255,255,255,0.3),0_24px_56px_-12px_rgba(255,85,0,0.32)]"
                  : "border border-white/[0.07] bg-gradient-to-b from-white/[0.045] via-surface-overlay/80 to-surface-overlay/95 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.12),0_14px_36px_-8px_rgba(0,0,0,0.55)] group-hover:border-white/[0.16] group-hover:bg-gradient-to-b group-hover:from-white/[0.07] group-hover:via-surface-overlay/90 group-hover:to-surface-overlay group-hover:shadow-[inset_0_1px_0_0_rgba(255,255,255,0.2),0_24px_50px_-12px_rgba(0,0,0,0.7)]",
                isRequested && "ring-2 ring-brand-400/30",
              )}
            >
              {/* Directional top specular hairline catch */}
              <span
                aria-hidden="true"
                className={cn(
                  "pointer-events-none absolute inset-x-0 top-0 h-px rounded-t-2xl bg-gradient-to-r from-transparent via-white/[0.16] to-transparent",
                  (copy?.featured || isRequested) && "via-brand-300 shadow-[0_0_12px_rgba(255,140,66,0.8)]",
                )}
              />

              {/* Hover glass illumination layer */}
              <span
                aria-hidden="true"
                className="pointer-events-none absolute inset-0 -z-10 rounded-2xl bg-gradient-to-b from-white/[0.04] to-transparent opacity-0 transition-opacity duration-300 group-hover:opacity-100"
              />

              <div>
                <div className="flex items-start justify-between gap-3">
                  <h2 className="font-display text-xl font-bold text-white">
                    {plan.name}
                  </h2>
                  {isCurrent ? (
                    <StatusPill tone="ok">Current</StatusPill>
                  ) : isRequested ? (
                    <StatusPill tone="brand">Selected</StatusPill>
                  ) : null}
                </div>

                <p className="mt-2 min-h-10 text-[13px] leading-relaxed text-ink-secondary">
                  {copy?.tagline ?? "Higher limits for heavier weeks."}
                </p>

                {/* Price Display */}
                <div className="mt-4 border-t border-white/[0.06] pt-4">
                  <div className="flex flex-wrap items-end justify-between gap-x-3 gap-y-1">
                    <div className="flex items-baseline gap-1.5">
                      <RollingPrice
                        value={formattedPrice}
                        billing={billing}
                      />
                      <span className="text-[13px] font-medium text-ink-tertiary">/ month</span>
                    </div>
                    {billing === "annual" && hasAnnualSavings ? (
                      <span
                        className="mb-0.5 rounded-md border border-white/[0.1] bg-white/[0.045] px-2 py-1 text-[11px] font-semibold text-ink-secondary"
                        aria-label={`Regular monthly price ${regularMonthlyPrice}`}
                      >
                        <span className="mr-1 text-ink-tertiary">was</span>
                        <span className="tabular line-through decoration-white/60 decoration-1">
                          {regularMonthlyPrice}
                        </span>
                        <span className="ml-0.5 text-ink-tertiary">/ mo</span>
                      </span>
                    ) : null}
                  </div>
                  <div className="mt-1 min-h-[18px] overflow-hidden">
                    <AnimatePresence mode="popLayout" initial={false}>
                      <motion.p
                        key={`${billing}-sub`}
                        initial={
                          reduceMotion
                            ? false
                            : {
                                opacity: 0,
                                y: slideDir * 4,
                                filter: "blur(1.5px)",
                              }
                        }
                        animate={{
                          opacity: 1,
                          y: 0,
                          filter: "blur(0px)",
                        }}
                        exit={
                          reduceMotion
                            ? undefined
                            : {
                                opacity: 0,
                                y: slideDir * -4,
                                filter: "blur(1.5px)",
                              }
                        }
                        transition={{
                          duration: 0.38,
                          ease: SMOOTH_OUT_EASE,
                        }}
                        className="text-xs text-ink-tertiary will-change-[transform,opacity,filter]"
                      >
                        {billingSubtext}
                      </motion.p>
                    </AnimatePresence>
                  </div>
                  {billing === "annual" && hasAnnualSavings ? (
                    <p className="mt-1.5 inline-flex rounded-full bg-brand-400/[0.12] px-2 py-0.5 text-[10.5px] font-bold text-brand-300">
                      Save {annualSavingsPercent}% with annual billing
                    </p>
                  ) : null}
                </div>

                {/* Allowance Box with Frosted Glass and Inset Specular */}
                <dl className="mt-5 grid grid-cols-2 gap-2 rounded-xl border border-white/[0.06] bg-white/[0.025] p-3 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.03)] backdrop-blur-md">
                  <div>
                    <dt className="text-[11.5px] font-medium text-ink-tertiary">
                      Cost-based credits
                    </dt>
                    <dd className="tabular mt-0.5 text-[15px] font-bold text-white">
                      {effectiveCredits < 0
                        ? "∞"
                        : effectiveCredits.toLocaleString()}
                    </dd>
                  </div>
                  <div className="border-s border-white/[0.06] ps-3">
                    <dt className="text-[11.5px] font-medium text-ink-tertiary">
                      Saved profiles
                    </dt>
                    <dd className="tabular mt-0.5 text-[15px] font-bold text-white">
                      {(copy?.maxProfiles ?? 1) < 0
                        ? "Unlimited"
                        : (copy?.maxProfiles ?? 1).toLocaleString()}
                    </dd>
                  </div>
                </dl>

                {/* Feature Bullet List */}
                <div className="mt-5 border-t border-white/[0.06] pt-4">
                  <p className="text-[11.5px] font-medium uppercase tracking-wider text-ink-tertiary">
                    Features
                  </p>
                  <ul className="mt-2.5 space-y-2.5">
                    {(copy?.features ?? []).map((feature) => (
                      <li
                        key={feature.label}
                        className="flex items-start gap-2.5 text-[13px] leading-snug"
                      >
                        {feature.included ? (
                          <Check
                            className={cn(
                              "mt-0.5 size-3.5 shrink-0",
                              copy?.featured || isRequested
                                ? "text-brand-400"
                                : "text-ink-secondary",
                            )}
                          />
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
                </div>
              </div>

              {/* Action Button */}
              <button
                type="button"
                onClick={() => checkout(plan.id)}
                disabled={pending !== null || isCurrent}
                className={cn(
                  "mt-6 inline-flex h-11 w-full items-center justify-center gap-2 rounded-full text-[13px] font-bold transition-all duration-200 cursor-pointer disabled:cursor-not-allowed select-none",
                  isCurrent
                    ? "border border-white/10 bg-white/[0.04] text-ink-tertiary shadow-[inset_0_1px_0_0_rgba(255,255,255,0.02)]"
                    : copy?.featured || isRequested
                      ? "bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] text-brand-fg shadow-btn-3d hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-active disabled:opacity-60 disabled:hover:translate-y-0"
                      : "border border-white/10 bg-gradient-to-b from-white/[0.08] to-white/[0.02] text-white shadow-btn-3d-dark hover:border-white/15 hover:from-white/[0.12] hover:to-white/[0.04] hover:shadow-btn-3d-dark-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-dark-active disabled:opacity-60 disabled:hover:translate-y-0",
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

          return (
            <div
              key={plan.id}
              id={`plan-${plan.id}`}
              className="group relative flex h-full flex-col pt-3 transition-all duration-300 ease-out hover:-translate-y-2 scroll-mt-24"
            >
              {/* Breathing ambient glow (unclipped) */}
              {copy?.featured || isRequested ? (
                <span
                  aria-hidden="true"
                  className="pointer-events-none absolute -top-14 left-1/2 -translate-x-1/2 -z-10 h-44 w-3/4 rounded-full bg-brand-400/[0.16] blur-3xl animate-pulse"
                  style={{ animationDuration: "4s" }}
                />
              ) : null}

              {/* Floating Plan Badge (perched on top border, unclipped) */}
              {copy?.badge ? (
                <div className="absolute top-0 left-1/2 -translate-x-1/2 z-30 whitespace-nowrap pointer-events-none">
                  <span
                    className={cn(
                      "inline-flex items-center gap-1.5 rounded-full border px-3 py-0.5 text-[11px] font-semibold tracking-[-0.01em] whitespace-nowrap shadow-[0_4px_16px_rgba(0,0,0,0.6)] backdrop-blur-xl",
                      copy.featured || isRequested
                        ? "border-white/[0.14] bg-[#141414]/90 text-white shadow-[inset_0_1px_0_0_rgba(255,255,255,0.22),0_2px_12px_rgba(255,85,0,0.3)]"
                        : "border-white/[0.12] bg-[#141414]/90 text-ink shadow-[inset_0_1px_0_0_rgba(255,255,255,0.18)]",
                    )}
                  >
                    {copy.featured || isRequested ? (
                      <span
                        className="size-1.5 shrink-0 rounded-full bg-brand-400 shadow-[0_0_8px_#ff5500] animate-pulse"
                        aria-hidden="true"
                      />
                    ) : (
                      <Crown className="size-3 text-[#f0d59e]" aria-hidden="true" />
                    )}
                    <span>{copy.badge}</span>
                  </span>
                </div>
              ) : null}

              {copy?.featured || isRequested ? (
                <BorderBeam
                  size="md"
                  colorVariant="mono"
                  theme="dark"
                  strength={0.45}
                  className="h-full flex flex-col"
                >
                  {card}
                </BorderBeam>
              ) : (
                <div className="h-full flex flex-col">
                  {card}
                </div>
              )}
            </div>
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
