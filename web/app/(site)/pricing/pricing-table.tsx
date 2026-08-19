"use client";

import Link from "next/link";
import { useState } from "react";
import { Check, ChevronDown, MapPin, Minus, Sparkles } from "lucide-react";
import { StatusPill } from "@/components/ui/primitives";
import {
  ALL_PLAN_COPY,
  PRICING_FAQ,
  annualMonthlyCents,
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
  sort_order: number | null;
};

type Billing = "monthly" | "annual";

type ResolvedPlan = PlanCopy & {
  usdCents: number;
  bdtCents: number;
  usdCredits: number;
  bdtCredits: number;
};

export function PricingTable({ dbPlans }: { dbPlans: DbPlan[] }) {
  const [billing, setBilling] = useState<Billing>("monthly");
  const currency = useRegionCurrency();
  const [openFaq, setOpenFaq] = useState<number | null>(0);

  // DB is the source of truth for numbers; the copy file supplies the words.
  const plans: ResolvedPlan[] = ALL_PLAN_COPY.map((copy) => {
    const row = dbPlans.find((plan) => plan.id === copy.id);
    return {
      ...copy,
      name: row?.name ?? copy.name,
      usdCents: row?.price_usd_cents ?? copy.fallbackUsdCents,
      bdtCents: row?.price_bdt_cents ?? copy.fallbackBdtCents,
      usdCredits: row?.credit_limit ?? copy.fallbackCredits,
      bdtCredits: row?.credit_limit_bdt ?? copy.fallbackBdtCredits,
    };
  });

  return (
    <>
      {/* ── Controls ────────────────────────────────────────────────────── */}
      <div className="mx-auto flex max-w-content flex-wrap items-center justify-center gap-3 px-6 md:px-10">
        <div
          role="radiogroup"
          aria-label="Billing interval"
          className="inline-flex rounded-full border border-hairline bg-white/[0.03] p-1"
        >
          {(["monthly", "annual"] as const).map((option) => (
            <button
              key={option}
              type="button"
              role="radio"
              aria-checked={billing === option}
              onClick={() => setBilling(option)}
              className={cn(
                "rounded-full px-5 py-2 text-[13px] font-semibold capitalize transition-colors",
                billing === option
                  ? "bg-brand-400 text-brand-fg"
                  : "text-ink-secondary hover:text-ink",
              )}
            >
              {option}
              {option === "annual" ? (
                <span className="ml-1.5 font-mono text-[10px] opacity-80">
                  −20%
                </span>
              ) : null}
            </button>
          ))}
        </div>

        {currency === "BDT" ? (
          <span className="inline-flex items-center gap-1.5 rounded-full border border-hairline bg-white/[0.03] px-3.5 py-2 font-mono text-[12px] font-semibold text-ink-secondary">
            <MapPin className="size-3.5 text-brand-400" />
            Bangladesh pricing preview · BDT
          </span>
        ) : null}
      </div>

      {/* ── Plan cards ──────────────────────────────────────────────────── */}
      <div className="mx-auto mt-12 grid max-w-content gap-5 px-6 md:px-10 lg:grid-cols-4">
        {plans.map((plan) => {
          const base = currency === "BDT" ? plan.bdtCents : plan.usdCents;
          const shown =
            billing === "annual" && base > 0 ? annualMonthlyCents(base) : base;
          const free = plan.usdCents === 0;
          const credits = currency === "BDT" ? plan.bdtCredits : plan.usdCredits;
          const assistedMinutes = credits < 0 ? null : Math.max(1, Math.floor(credits / 17));

          return (
            <article
              key={plan.id}
              className={cn(
                "relative flex flex-col rounded-2xl border p-6 transition-colors duration-300",
                plan.featured
                  ? "border-brand-400/40 bg-brand-400/[0.06] shadow-glow-brand lg:-mt-4 lg:mb-4"
                  : "border-hairline-subtle bg-white/[0.02] hover:border-hairline",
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
              <p className="mt-2 min-h-12 text-[13px] leading-relaxed text-ink-tertiary">
                {plan.tagline}
              </p>

              <p className="mt-5 flex items-baseline gap-1.5">
                <span className="tabular text-4xl font-bold text-ink">
                  {formatMoney(shown, currency)}
                </span>
                {!free ? (
                  <span className="text-[13px] text-ink-tertiary">/ mo</span>
                ) : null}
              </p>
              <p className="mt-1 h-4 text-xs text-ink-faint">
                {free
                  ? "No card required"
                  : billing === "annual"
                    ? `${formatMoney(shown * 12, currency)} billed yearly`
                    : "Billed monthly"}
              </p>

              <dl className="mt-5 grid grid-cols-2 gap-3 rounded-xl border border-hairline-subtle bg-white/[0.02] p-3">
                <div>
                  <dt className="mf-eyebrow">Cost credits</dt>
                  <dd className="tabular mt-1 text-[15px] font-semibold text-ink">
                    {credits < 0 ? "∞" : credits.toLocaleString()}
                  </dd>
                </div>
                <div>
                  <dt className="mf-eyebrow">Typical use</dt>
                  <dd className="tabular mt-1 text-[15px] font-semibold text-ink">
                    {assistedMinutes === null ? "Flexible" : `~${assistedMinutes}`}
                    <span className="ml-1 font-sans text-xs font-normal text-ink-tertiary">
                      {assistedMinutes === null ? "" : " min"}
                    </span>
                  </dd>
                </div>
              </dl>

              <ul className="mt-5 flex-1 space-y-2.5">
                {plan.features.map((feature) => (
                  <li
                    key={feature.label}
                    className="flex items-start gap-2.5 text-[13px]"
                  >
                    {feature.included ? (
                      <Check className="mt-0.5 size-3.5 shrink-0 text-brand-400" />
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

              <Link
                href={
                  free
                    ? "/sign-in"
                    : `/sign-in?next=/dashboard/billing&plan=${plan.id}`
                }
                className={cn(
                  "mt-6 inline-flex h-11 items-center justify-center rounded-xl text-[13px] font-bold transition-colors",
                  plan.featured
                    ? "bg-brand-400 text-brand-fg hover:bg-brand-300"
                    : "border border-hairline bg-white/[0.05] text-ink hover:bg-white/[0.1]",
                )}
              >
                {plan.cta}
              </Link>
            </article>
          );
        })}
      </div>

      <p className="mx-auto mt-8 max-w-2xl px-6 text-center text-[13px] leading-relaxed text-ink-tertiary md:px-10">
        Credits cover secure live transcription, AI answers, vision, reports,
        and retry reserve. Time is an estimate based on typical overall usage, not an STT-only limit.
        Bangladesh checkout will open with the local payment provider.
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
                        "size-4 shrink-0 text-ink-tertiary transition-transform duration-300",
                        open && "rotate-180 text-brand-400",
                      )}
                    />
                  </button>
                </h3>
                <div
                  className={cn(
                    "grid transition-all duration-300 ease-out-quint",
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
