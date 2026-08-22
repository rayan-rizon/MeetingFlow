"use client";

import { useState } from "react";
import { AlertCircle, Coins, Loader2 } from "lucide-react";
import { formatMoney, type Currency } from "@/lib/plans";

export type CreditPack = {
  id: string;
  name: string;
  credits: number;
  credits_bdt: number;
  price_usd_cents: number;
  price_bdt_cents: number;
};

export function CreditPackSelector({
  packs,
  currency,
}: {
  packs: CreditPack[];
  currency: Currency;
}) {
  const [pending, setPending] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const localCheckoutPending = currency === "BDT";

  async function buy(packId: string) {
    setPending(packId);
    setError(null);
    try {
      const response = await fetch("/api/billing/checkout", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        // Currency is server-derived; see the note in plan-selector.
        body: JSON.stringify({ packId }),
      });
      const payload = (await response.json()) as { url?: string; error?: string };
      if (!response.ok || !payload.url) throw new Error(payload.error ?? "Could not start checkout.");
      window.location.assign(payload.url);
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Checkout failed.");
      setPending(null);
    }
  }

  return (
    <div className="space-y-4">
      {error ? (
        <p role="alert" className="flex items-center gap-2 rounded-xl border border-danger/25 bg-danger-dim px-4 py-3 text-[13px] text-danger">
          <AlertCircle className="size-4 shrink-0" />
          {error}
        </p>
      ) : null}

      <div className="grid gap-4 md:grid-cols-3">
        {packs.map((pack) => {
          const credits = currency === "BDT" ? pack.credits_bdt : pack.credits;
          const price = currency === "BDT" ? pack.price_bdt_cents : pack.price_usd_cents;
          const assistedMinutes = Math.max(1, Math.floor(credits / 17));
          return (
            <article key={pack.id} className="rounded-2xl border border-hairline-subtle bg-white/[0.02] p-5">
              <div className="flex items-center justify-between gap-3">
                <h3 className="font-display text-lg font-bold text-ink">{pack.name}</h3>
                <Coins className="size-4 text-brand-300" />
              </div>
              <p className="mt-3 tabular text-3xl font-bold text-ink">{credits.toLocaleString()}</p>
              <p className="text-xs text-ink-tertiary">non-expiring credits · estimated {assistedMinutes} min</p>
              <p className="mt-4 text-lg font-semibold text-ink">{formatMoney(price, currency)}</p>
              <button
                type="button"
                onClick={() => buy(pack.id)}
                disabled={pending !== null || localCheckoutPending}
                className="mt-4 inline-flex h-10 w-full items-center justify-center gap-2 rounded-xl bg-brand-400 text-[13px] font-bold text-brand-fg transition-colors hover:bg-brand-300 disabled:cursor-not-allowed disabled:opacity-55"
              >
                {pending === pack.id ? <Loader2 className="size-4 animate-spin" /> : null}
                {localCheckoutPending ? "Local payments coming soon" : "Buy credits"}
              </button>
            </article>
          );
        })}
      </div>
      <p className="text-xs leading-relaxed text-ink-faint">
        Pack credits are used only after your monthly allowance and do not expire.
        Estimates include two-lane live STT plus typical AI answers, vision, reports, and retry reserve.
      </p>
    </div>
  );
}
