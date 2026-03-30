"use client";

import { useState } from "react";

export function BillingActions() {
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
      window.location.href = payload.url;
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
      window.location.href = payload.url;
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Portal launch failed.");
      setLoading(null);
    }
  }

  return (
    <div className="space-y-4">
      <div className="grid gap-4 md:grid-cols-3">
        {[
          { id: "starter", name: "Starter" },
          { id: "pro", name: "Pro" },
          { id: "unlimited", name: "Unlimited" }
        ].map((plan) => (
          <div
            key={plan.id}
            className="rounded-[1.5rem] border border-white/10 bg-white/[0.04] p-5"
          >
            <h3 className="font-display text-2xl text-white">{plan.name}</h3>
            <p className="mt-2 text-sm leading-6 text-slate-300">
              Route directly into the existing checkout function using the
              billing interval your user selected.
            </p>
            <div className="mt-5 flex gap-3">
              <button
                type="button"
                onClick={() => openCheckout(plan.id, "monthly")}
                disabled={loading !== null}
                className="rounded-full bg-amber-400 px-4 py-2 text-sm font-semibold text-slate-950 transition hover:bg-amber-300 disabled:opacity-60"
              >
                {loading === `${plan.id}-monthly` ? "Opening..." : "Monthly"}
              </button>
              <button
                type="button"
                onClick={() => openCheckout(plan.id, "annual")}
                disabled={loading !== null}
                className="rounded-full border border-white/15 bg-white/5 px-4 py-2 text-sm font-semibold text-white transition hover:bg-white/10 disabled:opacity-60"
              >
                {loading === `${plan.id}-annual` ? "Opening..." : "Annual"}
              </button>
            </div>
          </div>
        ))}
      </div>

      <div className="rounded-[1.5rem] border border-cyan-300/20 bg-cyan-300/10 p-5">
        <div className="flex flex-col gap-4 md:flex-row md:items-center md:justify-between">
          <div>
            <h3 className="font-display text-2xl text-white">Manage billing</h3>
            <p className="mt-2 text-sm leading-6 text-slate-200">
              Open the Stripe customer portal through the existing Supabase edge
              function.
            </p>
          </div>
          <button
            type="button"
            onClick={openPortal}
            disabled={loading !== null}
            className="rounded-full bg-white px-5 py-3 text-sm font-semibold text-slate-950 transition hover:bg-shell disabled:opacity-60"
          >
            {loading === "portal" ? "Opening portal..." : "Open customer portal"}
          </button>
        </div>
      </div>

      {error ? <p className="text-sm text-red-300">{error}</p> : null}
    </div>
  );
}
