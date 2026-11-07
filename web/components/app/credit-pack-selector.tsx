"use client";

import { useRef, useState } from "react";
import { Coins, Loader2 } from "lucide-react";
import { formatMoney } from "@/lib/plans";
import { meetingMinutes } from "@/lib/credit-runway";
import { cn } from "@/lib/utils";

import { RecoveryNotice } from "@/components/app/recovery-notice";
import { readUserResponse, userFailure, UserRequestError, type UserFailure } from "@/lib/user-errors";
import { AllowanceMeter } from "@/components/app/allowance-meter";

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
                "group relative isolate flex flex-col justify-between rounded-2xl p-4 sm:p-5 md:p-5.5",
                "backdrop-blur-2xl backdrop-saturate-150 transition-all duration-300 ease-out hover:-translate-y-1.5",
                best
                  ? "border border-white/[0.14] bg-gradient-to-b from-white/[0.08] via-surface-overlay/85 to-[#070707]/95 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.18),0_16px_44px_-10px_rgba(255,85,0,0.22)] hover:border-white/[0.25] hover:shadow-[inset_0_1px_0_0_rgba(255,255,255,0.3),0_24px_56px_-12px_rgba(255,85,0,0.32)] [html[data-theme=light]_&]:border-brand-400/30 [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-panel [html[data-theme=light]_&]:hover:border-brand-400/50"
                  : "border border-white/[0.07] bg-gradient-to-b from-white/[0.045] via-surface-overlay/80 to-surface-overlay/95 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.12),0_14px_36px_-8px_rgba(0,0,0,0.55)] hover:border-white/[0.16] hover:bg-gradient-to-b hover:from-white/[0.07] hover:via-surface-overlay/90 hover:to-surface-overlay hover:shadow-[inset_0_1px_0_0_rgba(255,255,255,0.2),0_24px_50px_-12px_rgba(0,0,0,0.7)] [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-panel [html[data-theme=light]_&]:hover:border-black/[0.14]",
              )}
            >
              {/* Directional top specular hairline catch */}
              <span
                aria-hidden="true"
                className={cn(
                  "pointer-events-none absolute inset-x-0 top-0 h-px rounded-t-2xl bg-gradient-to-r from-transparent via-white/[0.16] to-transparent",
                  best && "via-brand-300 shadow-[0_0_12px_rgba(255,140,66,0.8)]",
                )}
              />

              {/* Hover glass illumination layer */}
              <span
                aria-hidden="true"
                className="pointer-events-none absolute inset-0 -z-10 rounded-2xl bg-gradient-to-b from-white/[0.04] to-transparent opacity-0 transition-opacity duration-300 group-hover:opacity-100"
              />

              <div>
                <div className="relative flex items-center justify-between gap-3">
                  <h2 className="font-display text-lg font-bold text-white [html[data-theme=light]_&]:text-[#171717]">{pack.name}</h2>
                  {best ? (
                    <span className="inline-flex items-center gap-1.5 rounded-full border border-white/[0.14] bg-[#141414] px-2.5 py-0.5 text-[11px] font-bold uppercase tracking-wider text-white shadow-[inset_0_1px_0_0_rgba(255,255,255,0.22),0_2px_12px_rgba(255,85,0,0.3)] [html[data-theme=light]_&]:border-black/[0.1] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:text-[#171717] [html[data-theme=light]_&]:shadow-xs">
                      <span className="size-1.5 shrink-0 rounded-full bg-brand-400 shadow-[0_0_8px_#ff5500] animate-pulse" aria-hidden="true" />
                      Best value
                    </span>
                  ) : (
                    <Coins className="size-4 text-ink-tertiary" aria-hidden="true" />
                  )}
                </div>
                <AllowanceMeter
                  className="relative mt-3"
                  credits={credits}
                  highlight={best}
                  aside="valid 30 days"
                />
                <p className="relative mt-4 flex items-baseline justify-between gap-2 border-t border-hairline-subtle pt-3">
                  <span className="text-lg font-semibold text-white [html[data-theme=light]_&]:text-[#171717]">{formatMoney(price)}</span>
                  <span className="tabular text-xs text-ink-tertiary">
                    {(price / meetingMinutes(credits)).toFixed(1)}¢ per min
                  </span>
                </p>
              </div>

              <button
                type="button"
                onClick={() => buy(pack.id)}
                disabled={pending !== null}
                className={cn(
                  "relative mt-5 inline-flex h-11 sm:h-10 w-full items-center justify-center gap-2 rounded-full text-[13px] font-bold transition-all duration-200 cursor-pointer disabled:cursor-not-allowed disabled:opacity-55 select-none active:scale-[0.98]",
                  best
                    ? "bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] text-brand-fg shadow-btn-3d hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-active disabled:hover:translate-y-0"
                    : "border border-white/10 bg-gradient-to-b from-white/[0.08] to-white/[0.02] text-white shadow-btn-3d-dark hover:border-white/15 hover:from-white/[0.12] hover:to-white/[0.04] hover:shadow-btn-3d-dark-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-dark-active [html[data-theme=light]_&]:border-black/[0.1] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:text-[#171717] [html[data-theme=light]_&]:shadow-xs",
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
        Pack credits are used only after your monthly allowance, and expire 30 days after purchase.
        Local transcription does not use pack credits. Cloud transcription and AI work are billed from this balance.
      </p>
    </div>
  );
}
