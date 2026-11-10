"use client";

import Link from "next/link";
import { useState } from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { Check, ChevronDown, Crown, Sparkles } from "lucide-react";
import { BorderBeam } from "@/components/ui/landing-effects";
import { useTheme } from "@/components/theme-provider";
import {
  ALL_PLAN_COPY,
  PRICING_FAQ,
  SCREEN_CAPTURE_LABEL,
  captureLabel,
  annualMonthlyCents,
  annualTotalCents,
  formatMoney,
  type PlanCopy,
} from "@/lib/plans";
import { cn } from "@/lib/utils";
import { AllowanceMeter } from "@/components/app/allowance-meter";

export type DbPlan = {
  id: string;
  name: string;
  price_usd_cents: number;
  price_usd_annual_cents?: number | null;
  credit_limit: number;
  usage_limit_minutes: number;
  vision_tier: string | null;
  max_profiles: number | null;
  monthly_capture_limit?: number | null;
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
      <span className="tabular inline-block text-3xl lg:text-[2.2rem] font-extrabold text-white tracking-tight [html[data-theme=light]_&]:text-[#171717]">
        {value}
      </span>
    );
  }

  let digitOrder = 0;

  return (
    <span className="tabular inline-flex items-baseline text-3xl lg:text-[2.2rem] font-extrabold text-white tracking-tight [html[data-theme=light]_&]:text-[#171717]">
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
                  // em, not %: a percentage of an auto-height absolute box
                  // resolves inconsistently across browsers and can leave
                  // the reel parked on the annual digits.
                  transform: `translate3d(0, -${(targetIndex * 1.15).toFixed(2)}em, 0)`,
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
  const { theme } = useTheme();
  const [billing, setBilling] = useState<Billing>("annual");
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
        if (feature.label === SCREEN_CAPTURE_LABEL) {
          return {
            label: captureLabel(row?.monthly_capture_limit ?? copy.monthlyCaptureLimit),
            included: visionTier !== "none",
          };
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
      <div className="mx-auto flex max-w-content flex-wrap items-center justify-center gap-3 px-4 sm:px-6 md:px-10">
        <div
          role="radiogroup"
          aria-label="Billing interval"
          className="relative inline-flex items-center gap-1 rounded-full border border-white/[0.10] bg-surface-overlay/90 p-1 sm:p-1.5 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.06),0_4px_20px_rgba(0,0,0,0.7)] backdrop-blur-md [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:shadow-[0_4px_20px_rgba(0,0,0,0.06)]"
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
                  "relative z-10 flex min-w-[92px] sm:min-w-[110px] items-center justify-center rounded-full px-4.5 py-2 sm:px-6 sm:py-2.5 text-[13px] sm:text-sm font-semibold transition-[color,transform] duration-150 ease-out cursor-pointer select-none active:scale-[0.96]",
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
          const hasAnnualSavings =
            plan.annualCents < plan.usdCents * 12 && annualSavingsPercent > 0;
          const regularMonthlyPrice = formatMoney(plan.usdCents);
          const billingSubtext = free
            ? "Free forever · No card required"
            : billing === "annual"
              ? `${formatMoney(plan.annualCents)} billed yearly${
                  annualSavingsPercent > 0 ? ` · Save ${annualSavingsPercent}%` : ""
                }`
              : "Billed monthly";

          const card = (
            <article
              className={cn(
                "relative isolate flex flex-col justify-between rounded-2xl p-5 md:p-5.5 h-full",
                "backdrop-blur-2xl backdrop-saturate-150 transition-[border-color,box-shadow,background-color] duration-200 ease-out",
                plan.featured
                  ? "border border-white/[0.14] bg-gradient-to-b from-white/[0.08] via-surface-overlay/85 to-[#070707]/95 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.18),0_16px_44px_-10px_rgba(255,85,0,0.22)] group-hover:border-white/[0.25] group-hover:shadow-[inset_0_1px_0_0_rgba(255,255,255,0.3),0_24px_56px_-12px_rgba(255,85,0,0.32)] [html[data-theme=light]_&]:border-brand-500/40 [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-[0_16px_44px_-10px_rgba(255,85,0,0.18),0_4px_20px_rgba(0,0,0,0.04)]"
                  : "border border-white/[0.07] bg-gradient-to-b from-white/[0.045] via-surface-overlay/80 to-surface-overlay/95 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.12),0_14px_36px_-8px_rgba(0,0,0,0.55)] group-hover:border-white/[0.16] group-hover:bg-gradient-to-b group-hover:from-white/[0.07] group-hover:via-surface-overlay/90 group-hover:to-surface-overlay group-hover:shadow-[inset_0_1px_0_0_rgba(255,255,255,0.2),0_24px_50px_-12px_rgba(0,0,0,0.7)] [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-[0_10px_30px_rgba(0,0,0,0.04)]",
              )}
            >
              {/* Directional top specular hairline catch */}
              <span
                aria-hidden="true"
                className={cn(
                  "pointer-events-none absolute inset-x-0 top-0 h-px rounded-t-2xl bg-gradient-to-r from-transparent via-white/[0.16] to-transparent",
                  plan.featured && "via-brand-300 shadow-[0_0_12px_rgba(255,140,66,0.8)]",
                )}
              />

              {/* Hover glass illumination layer */}
              <span
                aria-hidden="true"
                className="pointer-events-none absolute inset-0 -z-10 rounded-2xl bg-gradient-to-b from-white/[0.04] to-transparent opacity-0 transition-opacity duration-300 group-hover:opacity-100"
              />

              <div>
                {/* Plan Title & Tagline */}
                <h2 className="font-display text-lg font-bold text-white [html[data-theme=light]_&]:text-[#171717]">
                  {plan.name}
                </h2>

                <p className="mt-1.5 min-h-[34px] text-[12.5px] leading-snug text-ink-secondary">
                  {plan.tagline}
                </p>
                {/* Price Display */}
                <div className="mt-3.5 border-t border-white/[0.06] pt-3.5 [html[data-theme=light]_&]:border-black/[0.06]">
                  <div className="flex flex-wrap items-end justify-between gap-x-3 gap-y-1">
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
                    {billing === "annual" && hasAnnualSavings ? (
                      <span
                        className="mb-0.5 rounded-md border border-white/[0.1] bg-white/[0.045] px-2 py-1 text-[11px] font-semibold text-ink-secondary [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-black/[0.03] [html[data-theme=light]_&]:text-[#52525B]"
                        aria-label={`Regular monthly price ${regularMonthlyPrice}`}
                      >
                        <span className="mr-1 text-ink-tertiary">vs</span>
                        <span className="tabular line-through decoration-white/60 decoration-1 [html[data-theme=light]_&]:decoration-black/40">
                          {regularMonthlyPrice}
                        </span>
                        <span className="ml-0.5 text-ink-tertiary">/ mo monthly</span>
                      </span>
                    ) : null}
                  </div>
                  <div className="mt-1 min-h-[17px] overflow-hidden">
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
                  {billing === "annual" && hasAnnualSavings ? (
                    <p className="mt-1.5 inline-flex rounded-full bg-brand-400/[0.12] px-2 py-0.5 text-[10.5px] font-bold text-brand-300">
                      Save {annualSavingsPercent}% with annual billing
                    </p>
                  ) : null}
                </div>

                <AllowanceMeter
                  className="mt-3.5"
                  credits={credits}
                  highlight={plan.featured}
                  aside={plan.maxProfiles < 0 ? "Unlimited profiles" : `${plan.maxProfiles} ${plan.maxProfiles === 1 ? "profile" : "profiles"}`}
                />

                {/* Feature Bullet List */}
                <div className="mt-4 border-t border-white/[0.06] pt-3.5 [html[data-theme=light]_&]:border-black/[0.06]">
                  <p className="text-[11.5px] font-medium text-ink-tertiary">
                    Included
                  </p>
                  <ul className="mt-2.5 space-y-2">
                    {includedFeatures.map((feature) => (
                      <li
                        key={feature.label}
                        className="flex items-start gap-2 text-[12.5px] leading-snug text-ink-secondary"
                      >
                        <Check
                          className={cn(
                            "mt-0.5 size-3.5 shrink-0",
                            plan.featured ? "text-brand-400" : "text-ink-tertiary",
                          )}
                        />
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
                  "mt-6 inline-flex h-10 w-full items-center justify-center rounded-full text-[13px] font-bold transition-[transform,background-color,border-color,box-shadow] duration-150 ease-out cursor-pointer active:scale-[0.96]",
                  plan.featured
                    ? "bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] text-brand-fg shadow-btn-3d [@media(hover:hover)]:hover:from-[#ff7733] [@media(hover:hover)]:hover:via-[#ff5e0d] [@media(hover:hover)]:hover:to-[#eb4d00] [@media(hover:hover)]:hover:shadow-btn-3d-hover [@media(hover:hover)]:hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-active"
                    : "border border-white/10 bg-gradient-to-b from-white/[0.08] to-white/[0.02] text-white shadow-btn-3d-dark [@media(hover:hover)]:hover:border-white/15 [@media(hover:hover)]:hover:from-white/[0.12] [@media(hover:hover)]:hover:to-white/[0.04] [@media(hover:hover)]:hover:shadow-btn-3d-dark-hover [@media(hover:hover)]:hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-dark-active [html[data-theme=light]_&]:border-black/[0.1] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:text-[#171717] [html[data-theme=light]_&]:shadow-xs [html[data-theme=light]_&]:hover:border-black/[0.2] [html[data-theme=light]_&]:hover:bg-[#FFF7ED]",
                )}
              >
                {plan.cta}
              </Link>
            </article>
          );

          return (
            <div
              key={plan.id}
              className="group relative flex h-full flex-col pt-3 transition-[transform,box-shadow] duration-200 ease-out hover:-translate-y-1"
            >
              {/* Breathing ambient glow (unclipped by BorderBeam) */}
              {plan.featured ? (
                <span
                  aria-hidden="true"
                  className="pointer-events-none absolute -top-14 left-1/2 -translate-x-1/2 -z-10 h-44 w-3/4 rounded-full bg-brand-400/[0.14] blur-2xl"
                />
              ) : null}

              {/* Floating Plan Badge (perched on top border, unclipped) */}
              {plan.badge ? (
                <div className="absolute top-0 left-1/2 -translate-x-1/2 z-30 whitespace-nowrap pointer-events-none">
                  <span
                    className={cn(
                      "inline-flex items-center gap-1.5 rounded-full border px-3 py-0.5 text-[11px] font-semibold tracking-[-0.01em] whitespace-nowrap shadow-[0_4px_16px_rgba(0,0,0,0.6)] backdrop-blur-xl",
                      plan.featured
                        ? "border-white/[0.14] bg-[#141414]/90 text-white shadow-[inset_0_1px_0_0_rgba(255,255,255,0.22),0_2px_12px_rgba(255,85,0,0.3)] [html[data-theme=light]_&]:border-brand-500/30 [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:text-[#171717] [html[data-theme=light]_&]:shadow-sm"
                        : "border-white/[0.12] bg-[#141414]/90 text-ink shadow-[inset_0_1px_0_0_rgba(255,255,255,0.18)] [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:text-[#171717] [html[data-theme=light]_&]:shadow-xs",
                    )}
                  >
                    {plan.featured ? (
                      <span
                        className="size-1.5 shrink-0 rounded-full bg-brand-400 shadow-[0_0_8px_#ff5500]"
                        aria-hidden="true"
                      />
                    ) : (
                      <Crown className="size-3 text-[#f0d59e] [html[data-theme=light]_&]:text-amber-700" aria-hidden="true" />
                    )}
                    <span>{plan.badge}</span>
                  </span>
                </div>
              ) : null}

              {plan.featured ? (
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

        <div className="mt-8 divide-y divide-white/[0.06] border-y border-hairline-subtle [html[data-theme=light]_&]:divide-black/[0.06] [html[data-theme=light]_&]:border-black/[0.08]">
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
                    "grid transition-[grid-template-rows,opacity] duration-250 ease-[cubic-bezier(0.22,1,0.36,1)]",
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
