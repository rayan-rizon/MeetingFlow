"use client";

import Link from "next/link";
import { ArrowRight, Check } from "lucide-react";
import { BorderBeam } from "border-beam";
import { SectionBadge } from "./SectionBadge";
import { ALL_PLAN_COPY, formatMoney } from "@/lib/plans";
import { useRegionCurrency } from "@/lib/use-region-currency";
import { cn } from "@/lib/utils";

/**
 * Landing-page pricing teaser.
 *
 * Deliberately lighter than /pricing: no billing toggle, no FAQ. Its only job
 * is to answer "roughly what does this cost?" and hand off. It shares
 * `useRegionCurrency` with /pricing (same detection, same source of truth) so
 * a Bangladesh visitor never sees $ here and ৳ on the next page — the two
 * disagreeing was the bug, not the currency logic itself.
 */
export function Pricing() {
  const currency = useRegionCurrency();

  return (
    <section
      id="pricing"
      className="mf-seam scroll-mt-24 border-b border-hairline-subtle bg-surface-sunken px-6 py-24 md:px-10"
    >
      <div className="mx-auto max-w-content">
        <div className="mf-enter flex flex-wrap items-end justify-between gap-4">
          <div className="max-w-2xl">
            <SectionBadge className="mb-4">Pricing</SectionBadge>
            <h2 className="font-display text-[clamp(2.2rem,4.5vw,3.4rem)] font-extrabold leading-[1.04] tracking-[-0.035em] text-ink text-balance">
              Start free, upgrade only{" "}
              <span className="text-gradient-brand">
                as you scale
              </span>
            </h2>
            <p className="mt-4 text-[15px] leading-relaxed text-ink-secondary text-pretty">
              Every tier &mdash; free included &mdash; carries the stealth overlay and live
              transcription. Nothing about being invisible sits behind an
              upgrade.
            </p>
          </div>
        </div>

        <div className="mf-cascade mt-10 grid max-w-[1360px] mx-auto gap-4.5 md:grid-cols-2 lg:grid-cols-4 items-stretch">
          {ALL_PLAN_COPY.map((plan) => {
            const free = plan.fallbackUsdCents === 0;
            const cents =
              currency === "BDT" ? plan.fallbackBdtCents : plan.fallbackUsdCents;
            const credits = currency === "BDT"
              ? plan.fallbackBdtCredits
              : plan.fallbackCredits;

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
                  {plan.badge ? (
                    <div className="absolute -top-3.5 left-1/2 -translate-x-1/2 z-20 whitespace-nowrap pointer-events-none">
                      <span className="inline-flex items-center gap-1.5 rounded-full border border-white/[0.08] bg-surface-raised px-3 py-0.5 font-badge text-[11px] font-bold uppercase tracking-wider text-white shadow-[0_2px_8px_rgba(0,0,0,0.3)]">
                        <span className="size-1.5 shrink-0 rounded-full bg-brand-400 shadow-[0_0_8px_#ff5500] animate-pulse" />
                        <span>{plan.badge}</span>
                      </span>
                    </div>
                  ) : null}

                  <h3 className="font-display text-lg font-bold text-ink">
                    {plan.name}
                  </h3>

                  <p className="mt-1.5 min-h-[34px] text-[12.5px] leading-snug text-ink-secondary">
                    {plan.tagline}
                  </p>

                  <div className="mt-3.5 border-t border-white/[0.035] pt-3.5">
                    <div className="flex items-baseline gap-1.5">
                      <span className="tabular text-3xl lg:text-[2.2rem] font-extrabold text-ink tracking-tight">
                        {formatMoney(cents, currency)}
                      </span>
                      {!free ? (
                        <span className="text-[12.5px] font-medium text-ink-tertiary">/ mo</span>
                      ) : null}
                    </div>
                    <p className="mt-0.5 text-[11px] text-ink-tertiary">
                      {free ? "Free forever" : "Billed monthly"}
                    </p>
                  </div>

                  <div className="mt-3.5 flex items-center justify-between rounded-xl border border-white/[0.04] bg-white/[0.015] px-3 py-2">
                    <div>
                      <p className="text-[10px] font-semibold uppercase tracking-wider text-ink-tertiary">
                        Credits
                      </p>
                      <p className="tabular mt-0.5 text-[13px] font-bold text-ink">
                        {credits.toLocaleString()}
                      </p>
                    </div>
                    <div className="h-5 w-px bg-white/[0.03]" />
                    <div className="text-right">
                      <p className="text-[10px] font-semibold uppercase tracking-wider text-ink-tertiary">
                        Saved profiles
                      </p>
                      <p className="tabular mt-0.5 text-[13px] font-bold text-ink">
                        {plan.maxProfiles < 0 ? "Unlimited" : plan.maxProfiles}
                      </p>
                    </div>
                  </div>

                  <div className="mt-4 border-t border-white/[0.035] pt-3.5">
                    <p className="text-[10.5px] font-semibold uppercase tracking-wider text-ink-tertiary">
                      Included
                    </p>
                    <ul className="mt-2.5 space-y-2">
                      {plan.features
                        .filter((feature) => feature.included)
                        .slice(0, 4)
                        .map((feature) => (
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

                {plan.featured ? (
                  <Link
                    href={free ? "/sign-in" : "/pricing"}
                    className="mt-6 inline-flex h-10 w-full items-center justify-center rounded-xl bg-brand-400 text-[13px] font-bold text-brand-fg shadow-btn-3d transition-all duration-200 hover:bg-brand-hover hover:scale-[1.01] active:scale-[0.96] cursor-pointer"
                  >
                    {free ? "Start free" : "Upgrade to Pro"}
                  </Link>
                ) : (
                  <Link
                    href={free ? "/sign-in" : "/pricing"}
                    className={cn(
                      "mt-6 inline-flex h-10 w-full items-center justify-center rounded-xl text-[13px] font-bold transition-all duration-200 cursor-pointer",
                      "border border-white/[0.06] bg-white/[0.03] text-ink hover:bg-white/[0.06] hover:border-white/[0.08] hover:scale-[1.01] active:scale-[0.96]",
                    )}
                  >
                    {free ? "Start free" : "Compare plans"}
                  </Link>
                )}
              </article>
            );

            return plan.featured ? (
              <BorderBeam
                key={plan.id}
                size="md"
                colorVariant="mono"
                theme="dark"
                strength={0.4}
                className="h-full flex flex-col"
              >
                {card}
              </BorderBeam>
            ) : (
              <div key={plan.id} className="h-full flex flex-col">
                {card}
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
