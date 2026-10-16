"use client";

import { useRef, useState } from "react";
import { Coins, Loader2 } from "lucide-react";
import { formatMoney } from "@/lib/plans";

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
          return (
            <article key={pack.id} className="rounded-2xl border border-hairline-subtle bg-white/[0.02] p-5">
              <div className="flex items-center justify-between gap-3">
                <h2 className="font-display text-lg font-bold text-ink">{pack.name}</h2>
                <Coins className="size-4 text-brand-300" aria-hidden="true" />
              </div>
              <p className="mt-3 tabular text-3xl font-bold text-ink">{credits.toLocaleString()}</p>
              <p className="text-xs text-ink-tertiary">non-expiring cloud credits</p>
              <p className="mt-4 text-lg font-semibold text-ink">{formatMoney(price)}</p>
              <button
                type="button"
                onClick={() => buy(pack.id)}
                disabled={pending !== null}
                className="mt-4 inline-flex h-10 w-full items-center justify-center gap-2 rounded-xl bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] text-[13px] font-bold text-brand-fg shadow-btn-3d transition-all duration-200 hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-active disabled:cursor-not-allowed disabled:opacity-55 disabled:hover:translate-y-0"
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
