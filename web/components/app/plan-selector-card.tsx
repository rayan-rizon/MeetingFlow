import { Check, Crown, Loader2, Minus } from "lucide-react";
import { BorderBeam } from "@/components/ui/landing-effects";
import { StatusPill } from "@/components/ui/primitives";
import { planCopy, type PlanCopy } from "@/lib/plans";
import { cn } from "@/lib/utils";
import { AllowanceMeter } from "./allowance-meter";
import { PlanPrice } from "./plan-selector-price";
import type { SelectablePlan, Billing } from "./plan-selector";
import { useTheme } from "@/components/theme-provider";

export function PlanCard({ plan, billing, currentPlanId, requestedPlanId, pending, checkout, reduceMotion }: {
  plan: SelectablePlan;
  billing: Billing;
  currentPlanId: string;
  requestedPlanId?: string;
  pending: string | null;
  checkout: (planId: string) => void;
  reduceMotion: boolean | null;
}) {
  const { theme } = useTheme();
  const copy: PlanCopy | undefined = planCopy(plan.id);
  const isCurrent = plan.id === currentPlanId;
  const isRequested = plan.id === requestedPlanId;
  const highlighted = Boolean(copy?.featured || isRequested);

  const card = <PlanCardBody plan={plan} copy={copy} isCurrent={isCurrent} isRequested={isRequested} billing={billing} pending={pending} checkout={checkout} reduceMotion={reduceMotion} />;

  return (
    <div
      id={`plan-${plan.id}`}
      className="group relative flex h-full flex-col pt-3 transition-[transform,box-shadow] duration-200 ease-out hover:-translate-y-1 scroll-mt-24"
    >
      {/* Breathing ambient glow (unclipped) */}
      {highlighted ? (
        <span
          aria-hidden="true"
          className="pointer-events-none absolute -top-14 left-1/2 -translate-x-1/2 -z-10 h-44 w-3/4 rounded-full bg-brand-400/[0.14] blur-2xl"
        />
      ) : null}

      {/* Floating Plan Badge (perched on top border, unclipped) */}
      {copy?.badge ? (
        <div className="absolute top-0 left-1/2 -translate-x-1/2 z-30 whitespace-nowrap pointer-events-none">
          <span
            className={cn(
              "inline-flex items-center gap-1.5 rounded-full border px-3 py-0.5 text-[11px] font-semibold tracking-[-0.01em] whitespace-nowrap shadow-[0_4px_16px_rgba(0,0,0,0.6)] backdrop-blur-xl [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:border-black/[0.1] [html[data-theme=light]_&]:text-[#171717] [html[data-theme=light]_&]:shadow-sm",
              highlighted
                ? "border-white/[0.14] bg-[#141414]/90 text-white shadow-[inset_0_1px_0_0_rgba(255,255,255,0.22),0_2px_12px_rgba(255,85,0,0.3)]"
                : "border-white/[0.12] bg-[#141414]/90 text-ink shadow-[inset_0_1px_0_0_rgba(255,255,255,0.18)]",
            )}
          >
            {highlighted ? (
              <span
                className="size-1.5 shrink-0 rounded-full bg-brand-400 shadow-[0_0_8px_#ff5500]"
                aria-hidden="true"
              />
            ) : (
              <Crown className="size-3 text-[#f0d59e] [html[data-theme=light]_&]:text-amber-700" aria-hidden="true" />
            )}
            <span>{copy.badge}</span>
          </span>
        </div>
      ) : null}

      {highlighted ? (
        <BorderBeam
          size="md"
          colorVariant="mono"
          theme={theme === "light" ? "light" : "dark"}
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

}

function PlanFeatures({ copy, isRequested }: { copy: PlanCopy | undefined; isRequested: boolean; }) {
  const highlighted = Boolean(copy?.featured || isRequested);
  return (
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
                  highlighted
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
  );
}

function PlanCardBody({ plan, copy, isCurrent, isRequested, billing, pending, checkout, reduceMotion }: {
  plan: SelectablePlan;
  copy: PlanCopy | undefined;
  isCurrent: boolean;
  isRequested: boolean;
  billing: Billing;
  pending: string | null;
  checkout: (planId: string) => void;
  reduceMotion: boolean | null;
}) {
  const highlighted = Boolean(copy?.featured || isRequested);
  return (
    <article
      className={cn(
        "relative isolate flex h-full flex-col justify-between rounded-2xl p-4 sm:p-5 md:p-6",
        "backdrop-blur-2xl backdrop-saturate-150 transition-all duration-300 ease-out",
        highlighted
          ? "border border-white/[0.14] bg-gradient-to-b from-white/[0.08] via-surface-overlay/85 to-[#070707]/95 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.18),0_16px_44px_-10px_rgba(255,85,0,0.22)] group-hover:border-white/[0.25] group-hover:shadow-[inset_0_1px_0_0_rgba(255,255,255,0.3),0_24px_56px_-12px_rgba(255,85,0,0.32)] [html[data-theme=light]_&]:border-brand-400/30 [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-panel [html[data-theme=light]_&]:group-hover:border-brand-400/50"
          : "border border-white/[0.07] bg-gradient-to-b from-white/[0.045] via-surface-overlay/80 to-surface-overlay/95 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.12),0_14px_36px_-8px_rgba(0,0,0,0.55)] group-hover:border-white/[0.16] group-hover:bg-gradient-to-b group-hover:from-white/[0.07] group-hover:via-surface-overlay/90 group-hover:to-surface-overlay group-hover:shadow-[inset_0_1px_0_0_rgba(255,255,255,0.2),0_24px_50px_-12px_rgba(0,0,0,0.7)] [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-panel [html[data-theme=light]_&]:group-hover:border-black/[0.14]",
        isRequested && "ring-2 ring-brand-400/30",
      )}
    >
      {/* Directional top specular hairline catch */}
      <span
        aria-hidden="true"
        className={cn(
          "pointer-events-none absolute inset-x-0 top-0 h-px rounded-t-2xl bg-gradient-to-r from-transparent via-white/[0.16] to-transparent",
          (highlighted) && "via-brand-300 shadow-[0_0_12px_rgba(255,140,66,0.8)]",
        )}
      />

      {/* Hover glass illumination layer */}
      <span
        aria-hidden="true"
        className="pointer-events-none absolute inset-0 -z-10 rounded-2xl bg-gradient-to-b from-white/[0.04] to-transparent opacity-0 transition-opacity duration-300 group-hover:opacity-100"
      />

      <div>
        <PlanCardHeading name={plan.name} isCurrent={isCurrent} isRequested={isRequested} />

        <p className="mt-2 min-h-10 text-[13px] leading-relaxed text-ink-secondary">
          {copy?.tagline ?? "Higher limits for heavier weeks."}
        </p>

        <PlanPrice plan={plan} billing={billing} reduceMotion={reduceMotion} />

        <AllowanceMeter
          className="mt-5"
          credits={plan.credit_limit}
          highlight={highlighted}
          aside={profileAllowance(copy?.maxProfiles ?? 1)}
        />

        <PlanFeatures copy={copy} isRequested={isRequested} />
      </div>

      <PlanCheckoutButton plan={plan} copy={copy} isCurrent={isCurrent} highlighted={highlighted} pending={pending} checkout={checkout} />
    </article>
  );
}

function profileAllowance(maxProfiles: number) {
  if (maxProfiles < 0) return "Unlimited profiles";
  return `${maxProfiles} ${maxProfiles === 1 ? "profile" : "profiles"}`;
}

function PlanCheckoutButton({ plan, copy, isCurrent, highlighted, pending, checkout }: {
  plan: SelectablePlan;
  copy: PlanCopy | undefined;
  isCurrent: boolean;
  highlighted: boolean;
  pending: string | null;
  checkout: (planId: string) => void;
}) {
  return (
    <button
      type="button"
      onClick={() => checkout(plan.id)}
      disabled={pending !== null || isCurrent}
      className={cn(
        "mt-6 inline-flex h-11 w-full items-center justify-center gap-2 rounded-full text-[13px] font-bold transition-[transform,background-color,border-color,box-shadow,color] duration-150 cursor-pointer disabled:cursor-not-allowed select-none",
        isCurrent
          ? "border border-white/10 bg-white/[0.04] text-ink-tertiary shadow-[inset_0_1px_0_0_rgba(255,255,255,0.02)] [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-black/[0.03] [html[data-theme=light]_&]:text-ink-tertiary"
          : highlighted
            ? "bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] text-brand-fg shadow-btn-3d hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-active disabled:opacity-60 disabled:hover:translate-y-0"
            : "border border-white/10 bg-gradient-to-b from-white/[0.08] to-white/[0.02] text-white shadow-btn-3d-dark hover:border-white/15 hover:from-white/[0.12] hover:to-white/[0.04] hover:shadow-btn-3d-dark-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-dark-active disabled:opacity-60 disabled:hover:translate-y-0 [html[data-theme=light]_&]:border-black/[0.1] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:text-[#171717] [html[data-theme=light]_&]:shadow-sm",
      )}
    >
      {pending === plan.id ? (
        <Loader2 className="size-4 animate-spin" />
      ) : null}
      {isCurrent
        ? "Your current plan"
        : (copy?.cta ?? `Choose ${plan.name}`)}
    </button>
  );
}

function PlanCardHeading({ name, isCurrent, isRequested }: { name: string; isCurrent: boolean; isRequested: boolean; }) {
  return (
    <div className="flex items-start justify-between gap-3">
      <h2 className="font-display text-xl font-bold text-white [html[data-theme=light]_&]:text-[#171717]">
        {name}
      </h2>
      {isCurrent ? (
        <StatusPill tone="ok">Current</StatusPill>
      ) : isRequested ? (
        <StatusPill tone="brand">Selected</StatusPill>
      ) : null}
    </div>
  );
}
