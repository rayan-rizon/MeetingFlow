"use client";

import { useRef, useState } from "react";
import { Coins, Loader2 } from "lucide-react";
import { formatMoney } from "@/lib/plans";
import { cn } from "@/lib/utils";

import { RecoveryNotice } from "@/components/app/recovery-notice";
import { readUserResponse, userFailure, UserRequestError, type UserFailure } from "@/lib/user-errors";

export type CreditPack = {
  id: string;
  name: string;
  credits: number;
  price_usd_cents: number;
};

export function CreditPackSelector({
  packs,
}: {
  packs: CreditPack[];
}) {
  const [pending, setPending] = useState<string | null>(null);
  const [error, setError] = useState<UserFailure | null>(null);
  const retry = useRef<(() => void) | null>(null);
  const checkoutRequestIds = useRef<Record<string, string>>({});
  // Cheapest per credit. Only marked when packs actually differ on price.
  const perCredit = packs.map((pack) => pack.price_usd_cents / Math.max(pack.credits, 1));
  const bestValueId =
    packs.length > 1 && new Set(perCredit.map((value) => value.toFixed(6))).size > 1
      ? packs[perCredit.indexOf(Math.min(...perCredit))].id
      : null;

  async function buy(packId: string) {
    setPending(packId);
    retry.current = () => { void buy(packId); };
    setError(null);
    const requestId = checkoutRequestIds.current[packId] ?? crypto.randomUUID();
    checkoutRequestIds.current[packId] = requestId;
    try {
      const response = await fetch("/api/billing/checkout", {
        method: "POST",
        signal: AbortSignal.timeout(20_000),
        headers: {
          "Content-Type": "application/json",
          "Idempotency-Key": requestId,
        },
        // Currency is server-derived; see the note in plan-selector.
        body: JSON.stringify({ packId }),
      });
      const payload = await readUserResponse<{ url?: string }>(response, "checkout");
      if (typeof payload.url !== "string") throw new UserRequestError(userFailure("checkout"));
      delete checkoutRequestIds.current[packId];
      window.location.assign(payload.url);
    } catch (caught) {
      setError(userFailure("checkout", caught));
      setPending(null);
    }
  }

  return (
    <div className="space-y-4">
      {error ? <RecoveryNotice failure={error} onRetry={() => retry.current?.()} returnTo="/dashboard/billing" /> : null}

      <div className="grid gap-4 md:grid-cols-3">
        {packs.map((pack) => {
          const credits = pack.credits;
          const price = pack.price_usd_cents;
          const best = pack.id === bestValueId;
          return (
            <article
              key={pack.id}
              className={cn(
                "relative rounded-2xl border bg-surface-overlay p-5 shadow-panel",
                best ? "border-brand-400/35" : "border-hairline",
              )}
            >
              {best ? (
                // A faint warm wash from the top edge marks the one pack worth
                // pointing at, the same way the featured plan is marked.
                <span
                  aria-hidden="true"
                  className="pointer-events-none absolute inset-x-0 top-0 h-24 rounded-t-2xl bg-gradient-to-b from-brand-400/[0.07] to-transparent"
                />
              ) : null}
              <div className="relative flex items-center justify-between gap-3">
                <h2 className="font-display text-lg font-bold text-ink">{pack.name}</h2>
                {best ? (
                  <span className="text-[12px] font-medium text-brand-300">Best value</span>
                ) : (
                  <Coins className="size-4 text-ink-faint" aria-hidden="true" />
                )}
              </div>
              <p className="relative mt-3 tabular text-3xl font-bold text-ink">{credits.toLocaleString()}</p>
              <p className="relative text-xs text-ink-tertiary">non-expiring cloud credits</p>
              <p className="relative mt-4 flex items-baseline justify-between gap-2">
                <span className="text-lg font-semibold text-ink">{formatMoney(price)}</span>
                <span className="tabular text-xs text-ink-tertiary">
                  {formatMoney(Math.round((price / credits) * 1000))} per 1,000
                </span>
              </p>
              <button
                type="button"
                onClick={() => buy(pack.id)}
                disabled={pending !== null}
                className={cn(
                  "relative mt-4 inline-flex h-10 w-full items-center justify-center gap-2 rounded-xl text-[13px] font-bold transition-[background-color,border-color,box-shadow,translate,scale] duration-200 disabled:cursor-not-allowed disabled:opacity-55",
                  best
                    ? "bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] text-brand-fg shadow-btn-3d hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-active disabled:hover:translate-y-0"
                    : "border border-hairline-strong bg-white/[0.06] text-ink hover:bg-white/[0.1] active:scale-[0.98]",
                )}
              >
                {pending === pack.id ? <Loader2 className="size-4 animate-spin" /> : null}
                Buy credits
              </button>
            </article>
          );
        })}
      </div>
      <p className="text-xs leading-relaxed text-ink-faint text-pretty">
        Pack credits are used only after your monthly allowance and do not expire.
        Local transcription does not use pack credits. Cloud transcription and AI work are billed from this balance.
      </p>
    </div>
  );
}
