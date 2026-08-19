"use client";

import Link from "next/link";
import { ArrowRight, Check, MapPin } from "lucide-react";
import { StatusPill } from "@/components/ui/primitives";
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
      className="scroll-mt-24 border-b border-hairline-subtle bg-surface-sunken px-6 py-24 md:px-10"
    >
      <div className="mx-auto max-w-content">
        <div className="flex flex-wrap items-end justify-between gap-4">
          <div className="max-w-2xl">
            <p className="mf-eyebrow">Pricing</p>
            <h2 className="mt-4 font-display text-[clamp(1.9rem,4vw,2.75rem)] font-extrabold tracking-tight text-ink">
              Start free, upgrade only if a week gets heavy
            </h2>
            <p className="mt-4 text-[15px] leading-relaxed text-ink-secondary">
              Every tier includes secure live transcription, the stealth overlay,
              and both desktop builds. Allowances follow actual AI and audio cost.
            </p>
          </div>

          {currency === "BDT" ? (
            <span className="inline-flex items-center gap-1.5 rounded-full border border-hairline bg-white/[0.03] px-3.5 py-2 font-mono text-[12px] font-semibold text-ink-secondary">
              <MapPin className="size-3.5 text-brand-400" />
              Bangladesh pricing preview · BDT
            </span>
          ) : null}
        </div>

        <div className="mt-14 grid gap-4 md:grid-cols-2 lg:grid-cols-4">
          {ALL_PLAN_COPY.map((plan) => {
            const free = plan.fallbackUsdCents === 0;
            const cents =
              currency === "BDT" ? plan.fallbackBdtCents : plan.fallbackUsdCents;
            const credits = currency === "BDT"
              ? plan.fallbackBdtCredits
              : plan.fallbackCredits;
            const assistedMinutes = Math.max(1, Math.floor(credits / 17));

            return (
              <article
                key={plan.id}
                className={cn(
                  "relative flex flex-col rounded-2xl border p-6",
                  plan.featured
                    ? "border-brand-400/40 bg-brand-400/[0.06]"
                    : "border-hairline-subtle bg-surface-raised",
                )}
              >
                {plan.badge ? (
                  <span className="absolute -top-3 left-6 z-10">
                    <span className="inline-flex items-center gap-1.5 rounded-full border border-brand-400/40 bg-surface-base px-3 py-1 font-mono text-[10px] font-bold uppercase tracking-[0.14em] text-brand-300 shadow-[0_4px_12px_rgba(0,0,0,0.8)] ring-1 ring-brand-400/20">
                      <span className="size-1.5 rounded-full bg-brand-400 animate-pulse" />
                      {plan.badge}
                    </span>
                  </span>
                ) : null}

                <h3 className="font-display text-lg font-bold text-ink">
                  {plan.name}
                </h3>

                <p className="mt-4 flex items-baseline gap-1.5">
                  <span className="tabular text-3xl font-bold text-ink">
                    {formatMoney(cents, currency)}
                  </span>
                  {!free ? (
                    <span className="text-[13px] text-ink-tertiary">/ mo</span>
                  ) : null}
                </p>

                <p className="mt-3 min-h-16 text-[13px] leading-relaxed text-ink-tertiary">
                  {plan.tagline}
                </p>

                <dl className="flex gap-6 border-y border-hairline-subtle py-4">
                  <div>
                    <dt className="mf-eyebrow">Credits</dt>
                    <dd className="tabular mt-1 text-[15px] font-semibold text-ink">
                      {credits.toLocaleString()}
                    </dd>
                  </div>
                  <div>
                    <dt className="mf-eyebrow">Typical use</dt>
                    <dd className="tabular mt-1 text-[15px] font-semibold text-ink">
                      ~{assistedMinutes} min
                    </dd>
                  </div>
                </dl>

                <ul className="mt-5 flex-1 space-y-2">
                  {plan.features
                    .filter((feature) => feature.included)
                    .slice(0, 4)
                    .map((feature) => (
                      <li
                        key={feature.label}
                        className="flex items-start gap-2 text-[13px] text-ink-secondary"
                      >
                        <Check className="mt-0.5 size-3.5 shrink-0 text-brand-400" />
                        {feature.label}
                      </li>
                    ))}
                </ul>

                <Link
                  href={free ? "/sign-in" : "/pricing"}
                  className={cn(
                    "mt-6 inline-flex h-11 items-center justify-center rounded-xl text-[13px] font-bold transition-colors",
                    plan.featured
                      ? "bg-brand-400 text-brand-fg hover:bg-brand-300"
                      : "border border-hairline bg-white/[0.05] text-ink hover:bg-white/[0.1]",
                  )}
                >
                  {free ? "Start free" : "See details"}
                </Link>
              </article>
            );
          })}
        </div>

        <p className="mt-10 text-center">
          <Link
            href="/pricing"
            className="inline-flex items-center gap-2 text-[13px] font-semibold text-brand-300 transition-colors hover:text-brand-200"
          >
            Full comparison and annual pricing
            <ArrowRight className="size-3.5" />
          </Link>
        </p>
      </div>
    </section>
  );
}
