import { motion } from "framer-motion";
import { Check, ExternalLink, Loader2, TicketPercent, X } from "lucide-react";
import type { UserFailure } from "@/lib/user-errors";
import { cn } from "@/lib/utils";
import type { Billing } from "./plan-selector";
const SMOOTH_OUT_EASE = [0.22, 1, 0.36, 1] as const;

export function BillingControls({ billing, onBillingChange, hasPaidPlan, pending, openPortal, reduceMotion }: {
  billing: Billing;
  onBillingChange: (billing: Billing) => void;
  hasPaidPlan: boolean;
  pending: string | null;
  openPortal: () => void;
  reduceMotion: boolean | null;
}) {
  return (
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
              onClick={() => onBillingChange(option)}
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
  );
}

export function PromoCodeInput({ promoCode, error, onChange }: {
  promoCode: string;
  error: UserFailure | null;
  onChange: (value: string) => void;
}) {
  const { invalid, hasCode, description, border } = promoInputState(promoCode, error);
  return (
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
            aria-invalid={invalid || undefined}
            aria-describedby={description}
            value={promoCode}
            onChange={(event) => { onChange(event.target.value.toUpperCase()); }}
            placeholder="Enter code"
            autoComplete="off"
            spellCheck={false}
            maxLength={32}
            className={cn(
              "h-11 w-full rounded-xl border bg-black/30 ps-3 pe-9 font-sans text-base font-semibold uppercase tracking-wide text-ink outline-none transition-[border-color,box-shadow] duration-150 placeholder:font-normal placeholder:normal-case placeholder:tracking-normal placeholder:text-ink-faint focus:border-brand-400/60 focus:ring-2 focus:ring-brand-400/15 sm:h-10 sm:text-[13px]",
              border,
            )}
          />
          {promoCode ? (
            <button
              type="button"
              onClick={() => { onChange(""); document.getElementById("billing-promo")?.focus(); }}
              aria-label="Clear promo code"
              className="absolute inset-y-0 end-1 my-auto grid size-8 cursor-pointer place-items-center rounded-lg text-ink-faint transition-colors hover:text-ink"
            >
              <X className="size-3.5" aria-hidden="true" />
            </button>
          ) : null}
        </div>
        {/* Stripe checks the code at checkout; this only confirms it will
                be sent, so it never claims a discount it cannot verify. */}
        {hasCode && !invalid ? (
          <p id="billing-promo-status" className="mt-1.5 flex items-center gap-1.5 text-[12px] text-ink-tertiary">
            <Check className="size-3.5 text-brand-300" aria-hidden="true" />
            Applied when you choose a plan below
          </p>
        ) : null}
      </div>
    </div>
  );
}

function promoInputState(promoCode: string, error: UserFailure | null) {
  const invalid = error?.recovery === "edit";
  const hasCode = Boolean(promoCode.trim());
  const description = invalid ? "billing-error" : hasCode ? "billing-promo-status" : undefined;
  const border = invalid ? "border-danger/60" : hasCode ? "border-brand-400/40" : "border-hairline-strong";
  return { invalid, hasCode, description, border };
}
