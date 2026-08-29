"use client";

import Link from "next/link";
import { useState } from "react";
import { motion } from "framer-motion";
import { Check, ChevronDown, Sparkles } from "lucide-react";
import {
  ALL_PLAN_COPY,
  PRICING_FAQ,
  annualMonthlyCents,
  annualTotalCents,
  formatMoney,
  type PlanCopy,
} from "@/lib/plans";
import { useRegionCurrency } from "@/lib/use-region-currency";
import { cn } from "@/lib/utils";

export type DbPlan = {
  id: string;
  name: string;
  price_usd_cents: number;
  price_bdt_cents: number;
  credit_limit: number;
  credit_limit_bdt: number | null;
  usage_limit_minutes: number;
  vision_tier: string | null;
  max_profiles: number | null;
  sort_order: number | null;
};

type Billing = "monthly" | "annual";

type ResolvedPlan = PlanCopy & {
  usdCents: number;
  bdtCents: number;
  usdCredits: number;
  bdtCredits: number;
  maxProfiles: number;
};

export function PricingTable({ dbPlans }: { dbPlans: DbPlan[] }) {
  const [billing, setBilling] = useState<Billing>("monthly");
  const currency = useRegionCurrency();
  const [openFaq, setOpenFaq] = useState<number | null>(0);

  // DB is the source of truth for numbers; the copy file supplies the words.
  const plans: ResolvedPlan[] = ALL_PLAN_COPY.map((copy) => {
    const row = dbPlans.find((plan) => plan.id === copy.id);
    const visionTier = (row?.vision_tier ?? copy.visionTier) as PlanCopy["visionTier"];
    return {
      ...copy,
      name: row?.name ?? copy.name,
      usdCents: row?.price_usd_cents ?? copy.fallbackUsdCents,
      bdtCents: row?.price_bdt_cents ?? copy.fallbackBdtCents,
      usdCredits: row?.credit_limit ?? copy.fallbackCredits,
      bdtCredits: row?.credit_limit_bdt ?? copy.fallbackBdtCredits,
      maxProfiles: row?.max_profiles ?? copy.maxProfiles,
      visionTier,
      // The multimodal rows are the one feature the server genuinely gates, so
      // they are driven by the plan's stored tier rather than by static copy.
      // An admin changing the tier changes this page, instead of the two
      // drifting until somebody notices a paid feature advertised on a plan
      // that cannot reach it.
      features: copy.features.map((feature) => {
        if (feature.label === "Screen capture & multimodal") {
          return { ...feature, included: visionTier !== "none" };
        }
        if (feature.label === "Advanced screen & code analysis") {
          return { ...feature, included: visionTier === "advanced" };
        }
        return feature;
      }),
    };
  });

  return (
    <>
      {/* ── Controls ────────────────────────────────────────────────────── */}
      <div className="mx-auto flex max-w-content flex-wrap items-center justify-center gap-3 px-6 md:px-10">
        <div
          role="radiogroup"
          aria-label="Billing interval"
          className="relative inline-flex items-center rounded-full border border-white/[0.08] bg-surface-sunken p-1 shadow-[0_2px_12px_rgba(0,0,0,0.6)]"
        >
          {(["monthly", "annual"] as const).map((option) => {
            const isSelected = billing === option;
            return (
              <button
                key={option}
                type="button"
                role="radio"
                aria-checked={isSelected}
                onClick={() => setBilling(option)}
                className={cn(
                  "relative z-10 flex items-center justify-center gap-2 rounded-full px-5 py-2 text-[13px] font-semibold capitalize transition-colors duration-200 cursor-pointer select-none",
                  isSelected
                    ? "text-brand-fg font-bold"
                    : "text-ink-secondary hover:text-ink",
                )}
              >
                {isSelected && (
                  <motion.div
                    layoutId="activeBillingPill"
                    className="absolute inset-0 rounded-full bg-brand-400 shadow-btn-3d"
                    transition={{
                      type: "spring",
                      stiffness: 500,
                      damping: 35,
                      mass: 0.8,
                    }}
                  />
                )}
                <span className="relative z-10">{option}</span>
                {option === "annual" ? (
                  <span
                    className={cn(
                      "relative z-10 inline-flex items-center rounded-full px-2.5 py-0.5 font-mono text-[10.5px] font-bold tracking-tight transition-all duration-200",
                      isSelected
                        ? "bg-black text-brand-400 shadow-[0_1px_4px_rgba(0,0,0,0.3)] ring-1 ring-black/20"
                        : "bg-brand-400/15 text-brand-300 ring-1 ring-brand-400/35 shadow-[0_0_12px_rgba(255,85,0,0.18)]",
                    )}
                  >
                    Save ~17%
                  </span>
                ) : null}
              </button>
            );
          })}
        </div>
      </div>

      {currency === "BDT" ? (
        <p className="mx-auto mt-5 max-w-2xl px-6 text-center text-[13px] leading-relaxed text-ink-secondary md:px-10">
          Bangladesh prices are shown in BDT. Local payment checkout will be
          available after the payment provider is connected.
        </p>
      ) : null}

      {/* ── Plan cards ──────────────────────────────────────────────────── */}
      <div className="mx-auto mt-10 grid max-w-[1360px] gap-4.5 px-4 md:px-6 lg:grid-cols-4">
        {plans.map((plan, planIndex) => {
          const base = currency === "BDT" ? plan.bdtCents : plan.usdCents;
          const shown =
            billing === "annual" && base > 0 ? annualMonthlyCents(base) : base;
          const free = plan.usdCents === 0;
          const credits = currency === "BDT" ? plan.bdtCredits : plan.usdCredits;
          const includedFeatures = plan.features.filter((f) => f.included);
          const previousPlan = plans[planIndex - 1];
          const newlyIncluded = previousPlan
            ? includedFeatures
                .filter(
                  (feature) =>
                    !previousPlan.features.some(
                      (previousFeature) =>
                        previousFeature.label === feature.label &&
                        previousFeature.included,
                    ),
                )
                .slice(0, 2)
                .map((feature) => feature.label)
            : [];

          return (
            <article
              key={plan.id}
              className={cn(
                "relative flex flex-col justify-between rounded-2xl p-5 md:p-5.5 transition-all duration-300 backdrop-blur-md",
                plan.featured
                  ? "border border-brand-400/35 bg-gradient-to-b from-brand-400/[0.06] via-[#100f0c]/90 to-[#0c0d12]/90 shadow-[0_4px_24px_rgba(255,85,0,0.12)]"
                  : "border border-white/[0.08] bg-[#0c0d12]/80 hover:border-white/[0.14] hover:bg-[#111218]/90 shadow-card",
              )}
            >
              <div>
                {plan.badge ? (
                  <div className="absolute -top-3 left-1/2 -translate-x-1/2 z-10 whitespace-nowrap pointer-events-none">
                    <span className="inline-flex items-center gap-1.5 rounded-full border border-brand-400/35 bg-[#0d0d12] px-2.5 py-0.5 text-[9px] font-bold uppercase tracking-wider text-brand-300 shadow-[0_2px_8px_rgba(0,0,0,0.8)] whitespace-nowrap">
                      <span className="size-1.5 shrink-0 rounded-full bg-brand-400 shadow-[0_0_6px_#ff5500] animate-pulse" />
                      <span>{plan.badge}</span>
                    </span>
                  </div>
                ) : null}

                {/* Plan Title & Tagline */}
                <h2 className="font-display text-lg font-bold text-white">
                  {plan.name}
                </h2>

                <p className="mt-1.5 min-h-[34px] text-[12.5px] leading-snug text-ink-secondary">
                  {plan.tagline}
                </p>
                <p className="mt-2 text-[11px] leading-snug text-ink-tertiary">
                  <span className="font-semibold text-ink-secondary">Best for</span>{" "}
                  {plan.bestFor}
                </p>
                {newlyIncluded.length > 0 ? (
                  <p className="mt-1 text-[11px] leading-snug text-brand-300">
                    <span className="font-semibold">Adds</span>{" "}
                    {newlyIncluded.join(" · ")}
                  </p>
                ) : null}

                {/* Price Display */}
                <div className="mt-3.5 border-t border-white/[0.06] pt-3.5">
                  <div className="flex items-baseline gap-1.5">
                    <span className="tabular text-3xl lg:text-[2.2rem] font-extrabold text-white tracking-tight">
                      {formatMoney(shown, currency)}
                    </span>
                    {!free ? (
                      <span className="text-[12.5px] font-medium text-ink-tertiary">/ mo</span>
                    ) : null}
                  </div>
                  <p className="mt-0.5 text-[11px] text-ink-tertiary">
                    {free
                      ? "Free forever · No card required"
                      : billing === "annual"
                        ? `${formatMoney(annualTotalCents(base), currency)} billed yearly`
                        : "Billed monthly"}
                  </p>
                </div>

                {/* Unified Allowance Banner */}
                <div className="mt-3.5 flex items-center justify-between rounded-xl border border-white/[0.06] bg-white/[0.025] px-3 py-2">
                  <div>
                    <p className="text-[10px] font-semibold uppercase tracking-wider text-ink-tertiary">
                      Credits
                    </p>
                    <p className="tabular mt-0.5 text-[13px] font-bold text-white">
                      {credits < 0 ? "Unlimited" : credits.toLocaleString()}
                    </p>
                  </div>
                  <div className="h-5 w-px bg-white/[0.08]" />
                  <div className="text-right">
                    <p className="text-[10px] font-semibold uppercase tracking-wider text-ink-tertiary">
                      Saved profiles
                    </p>
                    <p className="tabular mt-0.5 text-[13px] font-bold text-white">
                      {plan.maxProfiles < 0 ? "Unlimited" : plan.maxProfiles.toLocaleString()}
                    </p>
                  </div>
                </div>

                {/* Feature Bullet List */}
                <div className="mt-4 border-t border-white/[0.06] pt-3.5">
                  <p className="text-[10.5px] font-semibold uppercase tracking-wider text-ink-tertiary">
                    Included
                  </p>
                  <ul className="mt-2.5 space-y-2">
                    {includedFeatures.map((feature) => (
                      <li
                        key={feature.label}
                        className="flex items-start gap-2 text-[12.5px] leading-snug text-ink-secondary"
                      >
                        <Check className="mt-0.5 size-3.5 shrink-0 text-brand-400" />
                        <span>{feature.label}</span>
                      </li>
                    ))}
                  </ul>
                </div>
              </div>

              {/* Action Button */}
              {currency === "BDT" && !free ? (
                <span className="mt-6 inline-flex h-10 w-full cursor-not-allowed items-center justify-center rounded-xl border border-white/[0.1] bg-white/[0.04] text-[13px] font-bold text-ink-tertiary">
                  Local payment coming soon
                </span>
              ) : (
                <Link
                  href={
                    free
                      ? "/sign-in"
                      : `/sign-in?next=/dashboard/billing&plan=${plan.id}`
                  }
                  className={cn(
                    "mt-6 inline-flex h-10 w-full items-center justify-center rounded-xl text-[13px] font-bold transition-all duration-200 cursor-pointer",
                    plan.featured
                      ? "bg-brand-400 text-brand-fg shadow-[0_2px_12px_rgba(255,85,0,0.25)] hover:bg-brand-300 hover:scale-[1.01] active:scale-[0.99]"
                      : "border border-white/[0.1] bg-white/[0.04] text-white hover:bg-white/[0.09] hover:border-white/[0.2] hover:scale-[1.01] active:scale-[0.99]",
                  )}
                >
                  {plan.cta}
                </Link>
              )}
            </article>
          );
        })}
      </div>

      <p className="mx-auto mt-8 max-w-2xl px-6 text-center text-[13px] leading-relaxed text-ink-tertiary md:px-10">
        Credits cover cloud transcription and AI work. Smart Saver keeps your
        microphone transcription on-device, so that lane uses no cloud transcription credits.
      </p>

      {/* ── FAQ ─────────────────────────────────────────────────────────── */}
      <section className="mx-auto mt-24 max-w-3xl px-6 md:px-10">
        <div className="flex items-center gap-2.5">
          <Sparkles className="size-4 text-brand-400" />
          <h2 className="font-display text-xl font-bold text-ink">
            Questions people actually ask
          </h2>
        </div>

        <div className="mt-8 divide-y divide-white/[0.06] border-y border-hairline-subtle">
          {PRICING_FAQ.map((item, index) => {
            const open = openFaq === index;
            return (
              <div key={item.q}>
                <h3>
                  <button
                    type="button"
                    onClick={() => setOpenFaq(open ? null : index)}
                    aria-expanded={open}
                    className="flex w-full items-center justify-between gap-4 py-5 text-left"
                  >
                    <span className="font-display text-[15px] font-semibold text-ink">
                      {item.q}
                    </span>
                    <ChevronDown
                      className={cn(
                        "size-4 shrink-0 text-ink-tertiary transition-transform duration-250 ease-[cubic-bezier(0.22,1,0.36,1)]",
                        open && "rotate-180 text-brand-400",
                      )}
                    />
                  </button>
                </h3>
                <div
                  className={cn(
                    "grid transition-all duration-250 ease-[cubic-bezier(0.22,1,0.36,1)]",
                    open
                      ? "grid-rows-[1fr] opacity-100"
                      : "grid-rows-[0fr] opacity-0",
                  )}
                >
                  <div className="overflow-hidden">
                    <p className="pb-5 pr-10 text-[14px] leading-relaxed text-ink-secondary">
                      {item.a}
                    </p>
                  </div>
                </div>
              </div>
            );
          })}
        </div>
      </section>
    </>
  );
}
