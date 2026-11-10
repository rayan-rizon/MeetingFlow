"use client";

import Link from "next/link";
import { ArrowRight, Check } from "lucide-react";
import { BorderBeam } from "@/components/ui/landing-effects";
import { SectionBadge } from "./SectionBadge";
import { ALL_PLAN_COPY, formatMoney } from "@/lib/plans";
import { cn } from "@/lib/utils";
import { formatMeetingTime } from "@/lib/credit-runway";

/**
 * Landing-page pricing teaser.
 *
 * Deliberately lighter than /pricing: no billing toggle, no FAQ. Its only job
 * is to answer "roughly what does this cost?" and hand off. Prices are global
 * USD, the same as /pricing.
 */
export function Pricing() {

  return (
    <section
      id="pricing"
      className="mf-seam scroll-mt-24 border-b border-hairline-subtle bg-surface-sunken px-6 py-24 md:px-10"
    >
      <div className="mx-auto max-w-content">
        <div className="mf-enter flex flex-wrap items-end justify-between gap-4">
          <div className="max-w-2xl">
            <SectionBadge className="mb-4">Pricing</SectionBadge>
            <h2 className="font-display text-[clamp(2.2rem,4.5vw,3.4rem)] font-extrabold leading-[1.08] tracking-[-0.03em] text-ink text-balance">
              Start free, upgrade only{" "}
              <span className="text-gradient-brand">
                as you scale
              </span>
            </h2>
            <p className="mt-4 max-w-[58ch] text-base leading-[1.6] text-ink-secondary text-pretty">
              Every plan includes the invisible screen-share overlay and live
              transcription, even on the free tier. Upgrade only when you need
              more monthly AI credits, saved profiles or device sync.
            </p>
          </div>
        </div>

        <div className="mf-cascade mt-10 grid max-w-[1360px] mx-auto gap-4.5 md:grid-cols-2 lg:grid-cols-4 items-stretch">
          {ALL_PLAN_COPY.map((plan) => {
            const free = plan.fallbackUsdCents === 0;
            const cents = plan.fallbackUsdCents;
            const credits = plan.fallbackCredits;

            const card = (
              <article
                className={cn(
                  "relative flex flex-col justify-between rounded-2xl p-5 md:p-5.5 transition-all duration-300 backdrop-blur-md h-full",
                  plan.featured
                    ? "border border-white/[0.12] bg-gradient-to-b from-white/[0.03] via-surface-raised to-[#050505] shadow-[0_6px_24px_-2px_rgba(0,0,0,0.35)]"
                    : "border border-white/[0.05] bg-surface-raised hover:border-white/[0.08] hover:bg-surface-overlay shadow-card",
                )}
              >
                <div>
                  <h3 className="font-display text-lg font-bold tracking-[-0.015em] text-ink">
                    {plan.name}
                  </h3>

                  <p className="mt-1.5 min-h-[38px] text-[13px] leading-[1.45] text-ink-secondary text-pretty">
                    {plan.tagline}
                  </p>

                  <div className="mt-3.5 border-t border-white/[0.035] pt-3.5">
                    <div className="flex items-baseline gap-1.5">
                      <span className="tabular text-3xl lg:text-[2.2rem] font-extrabold text-ink tracking-tight">
                        {formatMoney(cents)}
                      </span>
                      {!free ? (
                        <span className="text-[12.5px] font-medium text-ink-tertiary">/ mo</span>
                      ) : null}
                    </div>
                    <p className="mt-0.5 text-[11.5px] text-ink-tertiary">
                      {free ? "Free forever" : "Billed monthly"}
                    </p>
                  </div>

                  <div className="mt-3.5 flex items-center justify-between rounded-xl border border-white/[0.04] bg-white/[0.015] px-3 py-2">
                    <div>
                      <p className="text-[10.5px] font-semibold uppercase tracking-[0.06em] text-ink-tertiary">
                        Credits / month
                      </p>
                      <p className="tabular mt-0.5 text-[13.5px] font-bold text-ink">
                        {credits.toLocaleString()}
                        <span className="mt-0.5 block text-[11px] font-medium text-brand-300">
                          ≈ {formatMeetingTime(credits)} of meetings
                        </span>
                      </p>
                    </div>
                    <div className="h-5 w-px bg-white/[0.03]" />
                    <div className="text-right">
                      <p className="text-[10.5px] font-semibold uppercase tracking-[0.06em] text-ink-tertiary">
                        Saved profiles
                      </p>
                      <p className="tabular mt-0.5 text-[13.5px] font-bold text-ink">
                        {plan.maxProfiles < 0 ? "Unlimited" : plan.maxProfiles}
                      </p>
                    </div>
                  </div>

                  <div className="mt-4 border-t border-white/[0.035] pt-3.5">
                    <p className="text-[10.5px] font-semibold uppercase tracking-[0.06em] text-ink-tertiary">
                      Included
                    </p>
                    <ul className="mt-2.5 space-y-2">
                      {plan.features
                        .filter((feature) => feature.included)
                        .slice(0, 4)
                        .map((feature) => (
                          <li
                            key={feature.label}
                            className="flex items-start gap-2 text-[13px] leading-[1.45] text-ink-secondary"
                          >
                            <Check className="mt-0.5 size-3.5 shrink-0 text-brand-400" />
                            <span>{feature.label}</span>
                          </li>
                        ))}
                    </ul>
                  </div>
                </div>

                {plan.featured ? (
                  <Link
                    href={free ? "/sign-in" : "/pricing"}
                    className="mt-6 inline-flex h-10 w-full items-center justify-center rounded-full bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] text-[13px] font-bold text-brand-fg shadow-btn-3d transition-all duration-200 hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-active cursor-pointer"
                  >
                    {free ? "Start free" : "Upgrade to Pro"}
                  </Link>
                ) : (
                  <Link
                    href={free ? "/sign-in" : "/pricing"}
                    className={cn(
                      "mt-6 inline-flex h-10 w-full items-center justify-center rounded-full text-[13px] font-bold transition-all duration-200 cursor-pointer",
                      "border border-white/10 bg-gradient-to-b from-white/[0.08] to-white/[0.02] text-ink shadow-btn-3d-dark hover:border-white/15 hover:from-white/[0.12] hover:to-white/[0.04] hover:shadow-btn-3d-dark-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-dark-active",
                    )}
                  >
                    {free ? "Start free" : "Compare plans"}
                  </Link>
                )}
              </article>
            );

            return (
              <div
                key={plan.id}
                className="relative flex h-full flex-col pt-3.5"
              >
                {plan.badge ? (
                  <div className="absolute top-0 left-1/2 -translate-x-1/2 z-30 whitespace-nowrap pointer-events-none">
                    <span className="inline-flex items-center gap-1.5 rounded-full border border-white/[0.14] bg-[#141414]/90 px-3 py-0.5 text-[11px] font-semibold tracking-[-0.01em] text-white shadow-[inset_0_1px_0_0_rgba(255,255,255,0.2),0_4px_16px_rgba(0,0,0,0.6)] backdrop-blur-xl">
                      <span className="size-1.5 shrink-0 rounded-full bg-brand-400 shadow-[0_0_8px_#ff5500]" />
                      <span>{plan.badge}</span>
                    </span>
                  </div>
                ) : null}

                {plan.featured ? (
                  <BorderBeam
                    size="md"
                    colorVariant="mono"
                    theme="dark"
                    strength={0.4}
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

        <p className="mt-10 text-center">
          <Link
            href="/pricing"
            className="group inline-flex items-center gap-2 text-[13px] font-semibold text-brand-300 transition-colors hover:text-brand-200"
          >
            Full comparison and annual pricing
            <ArrowRight className="size-3.5 transition-transform duration-200 group-hover:translate-x-0.5" />
          </Link>
        </p>
      </div>
    </section>
  );
}
