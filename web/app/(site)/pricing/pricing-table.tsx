"use client";

import Link from "next/link";
import { useState } from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { Check, ChevronDown, Sparkles } from "lucide-react";
import {
  ALL_PLAN_COPY,
  PRICING_FAQ,
  annualMonthlyCents,
  annualTotalCents,
  formatMoney,
  type PlanCopy,
} from "@/lib/plans";
import { cn } from "@/lib/utils";

export type DbPlan = {
  id: string;
  name: string;
  price_usd_cents: number;
  price_usd_annual_cents?: number | null;
  credit_limit: number;
  usage_limit_minutes: number;
  vision_tier: string | null;
  max_profiles: number | null;
  sort_order: number | null;
};

type Billing = "monthly" | "annual";

type ResolvedPlan = PlanCopy & {
  usdCents: number;
  annualCents: number;
  usdCredits: number;
  maxProfiles: number;
};

const SMOOTH_OUT_EASE = [0.22, 1, 0.36, 1] as const;
const REEL_DIGITS = [
  0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9,
] as const;

function RollingPrice({
  value,
  billing,
  free,
}: {
  value: string;
  billing: Billing;
  free: boolean;
}) {
  // Keep server and hydration markup identical; motion-reduce disables
  // the digit transition in CSS without replacing the price subtree.
  if (free) {
    return (
      <span className="tabular inline-block text-3xl lg:text-[2.2rem] font-extrabold text-white tracking-tight">
        {value}
      </span>
    );
  }

  let digitOrder = 0;

  return (
    <span className="tabular inline-flex items-baseline text-3xl lg:text-[2.2rem] font-extrabold text-white tracking-tight">
      <span className="sr-only">{value}</span>
      <span aria-hidden="true" className="inline-flex items-center">
        {value.split("").map((char, index) => {
          const digit = Number.parseInt(char, 10);
          if (Number.isNaN(digit)) {
            return (
              <span key={`sep-${index}`} className="inline-block leading-[1.15]">
                {char}
              </span>
            );
          }

          const staggerIndex = digitOrder++;
          const targetIndex = billing === "annual" ? 10 + digit : digit;

          return (
            <span
              key={`digit-${staggerIndex}`}
              className="relative inline-flex h-[1.15em] overflow-hidden leading-[1.15] [mask-image:linear-gradient(to_bottom,transparent_0%,#000_14%,#000_86%,transparent_100%)] [-webkit-mask-image:linear-gradient(to_bottom,transparent_0%,#000_14%,#000_86%,transparent_100%)]"
            >
              <span className="invisible select-none">8</span>
              <span
                className="absolute inset-x-0 top-0 flex flex-col items-center will-change-transform transition-transform duration-[900ms] ease-[cubic-bezier(0.22,1,0.36,1)] motion-reduce:transition-none"
                style={{
                  transform: `translate3d(0, -${targetIndex * 5}%, 0)`,
                  transitionDelay: `${staggerIndex * 65}ms`,
                }}
              >
                {REEL_DIGITS.map((num, reelIdx) => (
                  <span
                    key={reelIdx}
                    className="flex h-[1.15em] items-center justify-center select-none"
                  >
                    {num}
                  </span>
                ))}
              </span>
            </span>
          );
        })}
      </span>
    </span>
  );
}

export function PricingTable({ dbPlans }: { dbPlans: DbPlan[] }) {
  const [billing, setBilling] = useState<Billing>("monthly");
  const [openFaq, setOpenFaq] = useState<number | null>(0);
  const reduceMotion = useReducedMotion();

  // DB is the source of truth for numbers; the copy file supplies the words.
  const plans: ResolvedPlan[] = ALL_PLAN_COPY.filter((copy) => dbPlans.some((row) => row.id === copy.id)).map((copy) => {
    const row = dbPlans.find((plan) => plan.id === copy.id);
    const visionTier = (row?.vision_tier ?? copy.visionTier) as PlanCopy["visionTier"];
    return {
      ...copy,
      name: row?.name ?? copy.name,
      usdCents: row?.price_usd_cents ?? copy.fallbackUsdCents,
      annualCents: annualTotalCents(row?.price_usd_cents ?? copy.fallbackUsdCents, row?.price_usd_annual_cents),
      usdCredits: row?.credit_limit ?? copy.fallbackCredits,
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

  const slideDir = billing === "annual" ? 1 : -1;

  return (
    <>
      {/* ── Controls ────────────────────────────────────────────────────── */}
      <div className="mx-auto flex max-w-content flex-wrap items-center justify-center gap-3 px-6 md:px-10">
        <div
          role="radiogroup"
          aria-label="Billing interval"
          className="relative inline-flex items-center gap-1 rounded-full border border-white/[0.12] bg-surface-overlay p-1.5 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.05),0_4px_20px_rgba(0,0,0,0.7)]"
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
                  "relative z-10 flex min-w-[112px] items-center justify-center rounded-full px-6 py-2.5 text-sm font-semibold transition-colors duration-200 ease-[cubic-bezier(0.23,1,0.32,1)] cursor-pointer select-none active:scale-[0.98]",
                  isSelected
                    ? "text-brand-fg"
                    : "text-ink-secondary hover:text-ink",
                )}
              >
                {isSelected && (
                  <motion.div
                    layoutId="activeBillingPill"
                    className="absolute inset-0 rounded-full bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] shadow-btn-3d"
                    transition={
                      reduceMotion
                        ? { duration: 0 }
                        : {
                            duration: 0.42,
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
      </div>

      {/* ── Plan cards ──────────────────────────────────────────────────── */}
      <div className="mx-auto mt-10 grid max-w-[1360px] gap-4.5 px-4 md:px-6 lg:grid-cols-4">
        {plans.map((plan) => {
          const base = plan.usdCents;
          const shown =
            billing === "annual" && base > 0 ? annualMonthlyCents(base, plan.annualCents) : base;
          const free = plan.usdCents === 0;
          const credits = plan.usdCredits;
          const includedFeatures = plan.features.filter((f) => f.included);
          const formattedPrice = formatMoney(shown);
          const annualSavingsPercent =
            plan.usdCents > 0
              ? Math.round(((plan.usdCents * 12 - plan.annualCents) / (plan.usdCents * 12)) * 100)
              : 0;
          const billingSubtext = free
            ? "Free forever · No card required"
            : billing === "annual"
              ? `${formatMoney(plan.annualCents)} billed yearly${
                  annualSavingsPercent > 0 ? ` · Save ${annualSavingsPercent}%` : ""
                }`
              : "Billed monthly";

          return (
            <article
              key={plan.id}
              className={cn(
                // The panel surface so the cards stand off the black page; the
                // featured plan adds a warm border and a wash from the top.
                "relative isolate flex flex-col justify-between rounded-2xl border bg-surface-overlay p-5 shadow-panel transition-colors duration-200 md:p-5.5",
                plan.featured
                  ? "border-brand-400/40"
                  : "border-hairline hover:border-hairline-strong",
              )}
            >
              {plan.featured ? (
                <span
                  aria-hidden="true"
                  className="pointer-events-none absolute inset-x-0 top-0 -z-10 h-32 rounded-t-2xl bg-gradient-to-b from-brand-400/[0.09] to-transparent"
                />
              ) : null}
              <div>
                {plan.badge ? (
                  <div className="absolute -top-3 left-1/2 -translate-x-1/2 z-10 whitespace-nowrap pointer-events-none">
                    <span
                      className={cn(
                        "inline-flex items-center rounded-full border bg-surface-overlay px-3 py-1 text-[12px] font-medium whitespace-nowrap",
                        plan.featured
                          ? "border-brand-400/40 text-brand-300"
                          : "border-hairline-strong text-ink-secondary",
                      )}
                    >
                      {plan.badge}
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
                {/* Price Display */}
                <div className="mt-3.5 border-t border-white/[0.06] pt-3.5">
                  <div className="flex items-baseline gap-1.5">
                    <RollingPrice
                      value={formattedPrice}
                      billing={billing}
                      free={free}
                    />
                    {!free ? (
                      <span className="text-[12.5px] font-medium text-ink-tertiary">/ mo</span>
                    ) : null}
                  </div>
                  <div className="mt-0.5 min-h-[17px] overflow-hidden">
                    <AnimatePresence mode="popLayout" initial={false}>
                      <motion.p
                        key={`${billing}-sub`}
                        initial={
                          reduceMotion || free
                            ? false
                            : {
                                opacity: 0,
                                y: slideDir * 4,
                                filter: "blur(1.5px)",
                              }
                        }
                        animate={{
                          opacity: 1,
                          y: 0,
                          filter: "blur(0px)",
                        }}
                        exit={
                          reduceMotion || free
                            ? undefined
                            : {
                                opacity: 0,
                                y: slideDir * -4,
                                filter: "blur(1.5px)",
                              }
                        }
                        transition={{
                          duration: 0.38,
                          ease: SMOOTH_OUT_EASE,
                        }}
                        className="text-[11px] text-ink-tertiary will-change-[transform,opacity,filter]"
                      >
                        {billingSubtext}
                      </motion.p>
                    </AnimatePresence>
                  </div>
                </div>

                {/* Unified Allowance Banner */}
                <div className="mt-3.5 flex items-center justify-between rounded-xl border border-hairline-subtle bg-white/[0.03] px-3 py-2">
                  <div>
                    <p className="text-[12px] font-medium text-ink-tertiary">
                      Credits
                    </p>
                    <p className="tabular mt-0.5 text-[13px] font-bold text-white">
                      {credits < 0 ? "Unlimited" : credits.toLocaleString()}
                    </p>
                  </div>
                  <div className="h-5 w-px bg-white/[0.08]" />
                  <div className="text-right">
                    <p className="text-[12px] font-medium text-ink-tertiary">
                      Saved profiles
                    </p>
                    <p className="tabular mt-0.5 text-[13px] font-bold text-white">
                      {plan.maxProfiles < 0 ? "Unlimited" : plan.maxProfiles.toLocaleString()}
                    </p>
                  </div>
                </div>

                {/* Feature Bullet List */}
                <div className="mt-4 border-t border-white/[0.06] pt-3.5">
                  <p className="text-[12px] font-medium text-ink-tertiary">
                    Included
                  </p>
                  <ul className="mt-2.5 space-y-2">
                    {includedFeatures.map((feature) => (
                      <li
                        key={feature.label}
                        className="flex items-start gap-2 text-[12.5px] leading-snug text-ink-secondary"
                      >
                        <Check className="mt-0.5 size-3.5 shrink-0 text-ink-secondary" />
                        <span>{feature.label}</span>
                      </li>
                    ))}
                  </ul>
                </div>
              </div>

              {/* Action Button */}
              <Link
                href={
                  free
                    ? "/sign-in"
                    : `/sign-in?next=/dashboard/billing&plan=${plan.id}`
                }
                className={cn(
                  "mt-6 inline-flex h-10 w-full items-center justify-center rounded-xl text-[13px] font-bold transition-all duration-200 cursor-pointer",
                  plan.featured
                    ? "bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] text-brand-fg shadow-btn-3d hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-active"
                    : "border border-white/10 bg-gradient-to-b from-white/[0.08] to-white/[0.02] text-white shadow-btn-3d-dark hover:border-white/15 hover:from-white/[0.12] hover:to-white/[0.04] hover:shadow-btn-3d-dark-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-dark-active",
                )}
              >
                {plan.cta}
              </Link>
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
