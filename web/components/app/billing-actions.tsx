"use client";

import { useState } from "react";

import { PRICING_PLANS } from "@/app/pricing/PricingClient";

type Plan = {
  id: string;
  name: string;
  sort_order: number;
  price_usd_cents: number;
  credit_limit: number;
  usage_limit_minutes: number;
  features: { description?: string } | null;
};

function CurrentPlanBadge({ isCurrent }: { isCurrent: boolean }) {
  if (!isCurrent) return null;

  return (
    <span className="rounded-full border border-emerald-400/20 bg-emerald-400/10 px-2.5 py-1 text-[10px] font-bold uppercase text-emerald-300">
      Current
    </span>
  );
}

export function BillingActions({ plans, currentPlanId }: { plans: Plan[], currentPlanId: string }) {
  const [loading, setLoading] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  async function openCheckout(planId: string, billingInterval: "monthly" | "annual") {
    setLoading(`${planId}-${billingInterval}`);
    setError(null);

    try {
      const response = await fetch("/api/billing/checkout", {
        method: "POST",
        headers: {
          "Content-Type": "application/json"
        },
        body: JSON.stringify({
          planId,
          billingInterval
        })
      });
      const payload = (await response.json()) as { url?: string; error?: string };
      if (!response.ok || !payload.url) {
        throw new Error(payload.error ?? "Could not create checkout session.");
      }
      window.location.assign(payload.url);
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Checkout failed.");
      setLoading(null);
    }
  }

  async function openPortal() {
    setLoading("portal");
    setError(null);

    try {
      const response = await fetch("/api/billing/portal", {
        method: "POST"
      });
      const payload = (await response.json()) as { url?: string; error?: string };
      if (!response.ok || !payload.url) {
        throw new Error(payload.error ?? "Could not open customer portal.");
      }
      window.location.assign(payload.url);
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Portal launch failed.");
      setLoading(null);
    }
  }

  return (
    <div className="space-y-6">
      <div className="grid gap-4 md:grid-cols-3">
        {plans.filter(p => p.price_usd_cents > 0).map((plan) => {
          const staticPlan = PRICING_PLANS.find((sp) => sp.id === plan.id);
          const desc = plan.features?.description || staticPlan?.description || "Experience Meeting Flow with higher limits.";
          const isCurrentPlan = plan.id === currentPlanId;
          return (
          <div
            key={plan.id}
            className="rounded-3xl border border-white/5 bg-white/[0.01] p-6 hover:bg-white/[0.03] flex flex-col justify-between transition-colors"
          >
            <div>
              <div className="flex items-center justify-between gap-3">
                <h3 className="font-display font-medium text-3xl text-white">{plan.name}</h3>
                <CurrentPlanBadge isCurrent={isCurrentPlan} />
              </div>
              <p className="mt-3 text-[13px] leading-relaxed text-slate-400">
                {desc}
              </p>
            </div>
            <div className="mt-6 flex flex-wrap gap-2">
              <button
                type="button"
                onClick={() => openCheckout(plan.id, "monthly")}
                disabled={loading !== null}
                className="rounded-xl bg-ember-500 hover:bg-ember-400 px-5 py-2.5 text-xs font-bold text-slate-950 transition-colors disabled:opacity-60"
              >
                {loading === `${plan.id}-monthly` ? "..." : "Monthly"}
              </button>
              <button
                type="button"
                onClick={() => openCheckout(plan.id, "annual")}
                disabled={loading !== null}
                className="rounded-xl border border-white/10 bg-transparent hover:bg-white/5 px-5 py-2.5 text-xs font-bold text-slate-200 transition-colors disabled:opacity-60"
              >
                {loading === `${plan.id}-annual` ? "..." : "Annual"}
              </button>
            </div>
          </div>
          );
        })}
      </div>

      <div className="rounded-3xl border border-white/5 bg-white/[0.01] p-8 hover:bg-white/[0.03] transition-colors group">
        <div className="flex flex-col gap-5 md:flex-row md:items-center md:justify-between">
          <div>
            <h3 className="font-display font-medium text-2xl text-white">Manage billing</h3>
            <p className="mt-2 text-sm text-slate-400">
              Open the Stripe customer portal through the existing Supabase edge function to manage your subscription.
            </p>
          </div>
          <button
            type="button"
            onClick={openPortal}
            disabled={loading !== null}
            className="shrink-0 rounded-2xl bg-white px-6 py-3 text-sm font-bold text-slate-950 shadow-[0_0_15px_rgba(255,255,255,0.1)] transition-all hover:bg-slate-200 active:scale-95 disabled:opacity-60"
          >
            {loading === "portal" ? "Opening portal..." : "Open customer portal"}
          </button>
        </div>
      </div>

      {error ? <p className="text-sm text-red-300">{error}</p> : null}
    </div>
  );
}
