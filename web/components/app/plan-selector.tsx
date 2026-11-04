"use client";

import { useEffect, useState } from "react";
import { useReducedMotion } from "framer-motion";
import { Loader2 } from "lucide-react";
import { RecoveryNotice } from "./recovery-notice";
import { BillingControls, PromoCodeInput } from "./plan-selector-controls";
import { PlanCard } from "./plan-selector-card";
import { useBillingActions } from "./use-billing-actions";

export type SelectablePlan = {
  id: string;
  name: string;
  price_usd_cents: number;
  price_usd_annual_cents?: number | null;
  credit_limit: number;
  usage_limit_minutes: number;
};

export type Billing = "monthly" | "annual";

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
  const [billing, setBilling] = useState<Billing>("annual");
  const [promoCode, setPromoCode] = useState("");
  const reduceMotion = useReducedMotion();
  const { pending, error, setError, retry, checkout, openPortal } = useBillingActions(plans, billing, promoCode);

  const paid = plans
    .filter((plan) => plan.price_usd_cents > 0)
    .sort((a, b) => a.price_usd_cents - b.price_usd_cents);

  useRequestedPlan(requestedPlanId);

  return (
    <div className="space-y-5">
      <BillingControls billing={billing} onBillingChange={(option) => { setBilling(option); setError(null); }} hasPaidPlan={hasPaidPlan} pending={pending} openPortal={openPortal} reduceMotion={reduceMotion} />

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

      {!hasPaidPlan ? <PromoCodeInput promoCode={promoCode} error={error} onChange={(value) => { setPromoCode(value); setError(null); }} /> : null}

      <div className="grid gap-5 lg:grid-cols-3">
        {paid.map((plan) => <PlanCard key={plan.id} plan={plan} billing={billing} currentPlanId={currentPlanId} requestedPlanId={requestedPlanId} pending={pending} checkout={checkout} reduceMotion={reduceMotion} />)}
      </div>

      <p className="text-xs text-ink-faint">
        Credits cover live transcription, AI answers, vision, retries, and
        reports. Time is an estimate based on typical overall usage, not an STT-only limit.
        {" Payments and invoices are handled by Stripe; we never see your card details."}
      </p>
    </div>
  );
}

function useRequestedPlan(requestedPlanId?: string) {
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
}
