"use client";

import { useEffect, useState } from "react";
import { motion, AnimatePresence } from "framer-motion";
import Link from "next/link";
import {
  CheckCircle2,
  ChevronRight,
  Sparkles,
  Zap,
  Shield,
  Clock,
  Headphones,
  Globe,
  ArrowRight,
  Star,
} from "lucide-react";
import { cn } from "@/lib/utils";

type Currency = "USD" | "BDT";
type Billing = "monthly" | "annual";

export const PRICING_PLANS = [
  {
    id: "starter",
    name: "Starter",
    badge: null,
    description: "A minimal package designed to let you dip your toes in before committing.",
    price: { monthly: 9.99, annual: 7.99 },
    bdtPrice: { monthly: 499, annual: 399 },
    featured: false,
    color: "slate",
    icon: <Zap className="h-5 w-5" />,
    features: [
      { label: "Fast streaming AI model", included: true },
      { label: "10 languages supported", included: true },
      { label: "600 AI credits / mo", included: true },
      { label: "300 min runtime / mo", included: true },
      { label: "Resume parsing & context profiles", included: true },
      { label: "Job description matching", included: true },
      { label: "Stealth mode overlay", included: true },
      { label: "Email support", included: true },
      { label: "AI feedback & analytics", included: false },
      { label: "Priority support", included: false },
    ],
    cta: "Start with Starter",
    ctaPlan: "starter",
  },
  {
    id: "pro",
    name: "Pro",
    badge: "Most Popular",
    description: "The ideal balance of credits and features for everyday professionals.",
    price: { monthly: 14.99, annual: 11.99 },
    bdtPrice: { monthly: 799, annual: 639 },
    featured: true,
    color: "ember",
    icon: <Star className="h-5 w-5" />,
    features: [
      { label: "Fast + advanced AI models", included: true },
      { label: "15+ languages supported", included: true },
      { label: "3,000 AI credits / mo", included: true },
      { label: "900 min runtime / mo", included: true },
      { label: "Resume parsing & context profiles", included: true },
      { label: "Job description matching", included: true },
      { label: "Stealth mode overlay", included: true },
      { label: "AI feedback & analytics", included: true },
      { label: "Screen capture support", included: true },
      { label: "Priority support", included: false },
    ],
    cta: "Go Pro",
    ctaPlan: "pro",
  },
  {
    id: "unlimited",
    name: "Premium",
    badge: "Power Users",
    description: "Maximum intelligence credits and runtime for power users who need it all.",
    price: { monthly: 19.99, annual: 15.99 },
    bdtPrice: { monthly: 1499, annual: 1199 },
    featured: false,
    color: "amber",
    icon: <Sparkles className="h-5 w-5" />,
    features: [
      { label: "Fast + advanced AI models", included: true },
      { label: "15+ languages supported", included: true },
      { label: "7,000 AI credits / mo", included: true },
      { label: "1,200 min runtime / mo", included: true },
      { label: "Resume parsing & context profiles", included: true },
      { label: "Job description matching", included: true },
      { label: "Stealth mode overlay", included: true },
      { label: "AI feedback & analytics", included: true },
      { label: "Screen capture support", included: true },
      { label: "Priority support", included: true },
    ],
    cta: "Go Premium",
    ctaPlan: "unlimited",
  },
];

const guarantees = [
  { icon: <Shield className="h-4 w-4" />, text: "7-day free trial on all plans" },
  { icon: <Clock className="h-4 w-4" />, text: "Cancel anytime, no lock-in" },
  { icon: <Headphones className="h-4 w-4" />, text: "Support included in every plan" },
  { icon: <Globe className="h-4 w-4" />, text: "Local pricing for Bangladesh 🇧🇩" },
];

const faq = [
  {
    q: "Can I switch plans later?",
    a: "Yes — upgrade or downgrade at any time through your billing portal. Changes take effect at the next billing cycle.",
  },
  {
    q: "What happens to unused credits?",
    a: "Credits reset at the start of each billing cycle. They do not carry over to the next month.",
  },
  {
    q: "Is the Bangladesh pricing (BDT) legitimate?",
    a: "Yes. We offer localized pricing for users in Bangladesh to make Meeting Flow more accessible. BDT billing is processed through Stripe at the displayed rate.",
  },
  {
    q: "Does Meeting Flow work on both macOS and Windows?",
    a: "Yes. The desktop runtime supports both platforms. Download links are available from your account dashboard after subscribing.",
  },
  {
    q: "What is a 'regeneration cooldown'?",
    a: "This is the minimum time between AI response regenerations during an active meeting session. Lower cooldowns mean faster AI cycling.",
  },
];

function formatPrice(amount: number, currency: Currency): string {
  if (currency === "BDT") {
    return `৳${amount.toLocaleString("en-BD")}`;
  }
  return `$${amount.toFixed(2)}`;
}

/* ─── Detect Bangladesh via timezone or API ─── */
function useBangladeshDetect(): boolean {
  const [detected, setDetected] = useState(false);

  useEffect(() => {
    let cancelled = false;

    // Fast timezone check first
    const tz = Intl.DateTimeFormat().resolvedOptions().timeZone;
    if (tz === "Asia/Dhaka") {
      Promise.resolve().then(() => {
        if (!cancelled) setDetected(true);
      });
      return () => {
        cancelled = true;
      };
    }

    // Fallback: server geo header
    fetch("/api/geo")
      .then((r) => r.json())
      .then(({ country }) => {
        if (!cancelled && country === "BD") setDetected(true);
      })
      .catch(() => {});

    return () => {
      cancelled = true;
    };
  }, []);

  return detected;
}

type DatabasePlan = {
  id: string;
  price_usd_cents: number;
  price_bdt_cents: number;
  credit_limit: number;
  usage_limit_minutes: number;
};

export default function PricingPageClient({ dbPlans = [] }: { dbPlans?: DatabasePlan[] }) {
  const [billing, setBilling] = useState<Billing>("monthly");
  const [currencyChoice, setCurrencyChoice] = useState<Currency | null>(null);
  const [openFaq, setOpenFaq] = useState<number | null>(null);
  const detected = useBangladeshDetect();
  const currency = currencyChoice ?? (detected ? "BDT" : "USD");

  // Merge database plans into static UI plans
  const mergedPlans = PRICING_PLANS.map((p) => {
    const dbPlan = dbPlans.find((d) => d.id === p.id);
    if (!dbPlan) return p;
    return {
      ...p,
      price: {
        monthly: dbPlan.price_usd_cents / 100,
        annual: (dbPlan.price_usd_cents * 0.8) / 100,
      },
      bdtPrice: {
        monthly: dbPlan.price_bdt_cents / 100,
        annual: Math.floor(dbPlan.price_bdt_cents * 0.8) / 100,
      },
      features: [
        ...p.features.slice(0, 2),
        { label: `${dbPlan.credit_limit.toLocaleString()} AI credits / mo`, included: true },
        { label: `${dbPlan.usage_limit_minutes} min runtime / mo`, included: true },
        ...p.features.slice(4),
      ],
    };
  });

  const annualSaving = billing === "annual";

  return (
    <div className="relative min-h-screen overflow-hidden bg-[#050505] text-[#f4efe4]">
      {/* Background glows */}
      <div className="pointer-events-none fixed inset-0 -z-10">
        <div className="absolute inset-0 bg-[radial-gradient(ellipse_at_top,rgba(246, 165, 13,0.12),transparent_40%),radial-gradient(ellipse_at_bottom_right,rgba(246, 165, 13,0.05),transparent_45%)]" />
        <div className="absolute left-1/2 top-0 h-px w-full -translate-x-1/2 bg-gradient-to-r from-transparent via-[#f6a50d]/30 to-transparent" />
      </div>

      <div className="mx-auto max-w-7xl px-6 pb-24 pt-14 md:px-10 lg:px-12">
        {/* ── Header ── */}
        <motion.div
          initial={{ opacity: 0, y: 20 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.6, ease: [0.16, 1, 0.3, 1] }}
          className="mb-16 text-center"
        >
          <div className="mb-5 inline-flex items-center gap-2 rounded-full border border-[#f6a50d]/25 bg-[#f6a50d]/8 px-5 py-2 text-[11px] font-semibold uppercase tracking-[0.2em] text-[#f6a50d]">
            <span className="h-1.5 w-1.5 animate-pulse rounded-full bg-[#f6a50d]" />
            Transparent Pricing
          </div>

          <h1 className="font-display text-5xl font-bold leading-tight tracking-tight text-white md:text-6xl lg:text-7xl">
            Simple plans for{" "}
            <span className="bg-gradient-to-r from-[#ffd9a0] via-[#f6a50d] to-[#c47f06] bg-clip-text text-transparent">
              serious professionals
            </span>
          </h1>

          <p className="mx-auto mt-5 max-w-2xl text-base leading-relaxed text-[#c9bcaa] md:text-lg">
            Every plan includes a 7-day free trial. No credit card surprises — cancel anytime from your portal.
          </p>

          {/* Free tier note */}
          <div className="mx-auto mt-5 inline-flex flex-wrap items-center justify-center gap-2 rounded-full border border-emerald-500/25 bg-emerald-500/[0.06] px-5 py-2 text-sm text-emerald-300">
            <Zap className="h-3.5 w-3.5" />
            <span>
              Start on the <strong className="text-white">Free plan</strong> — 100 AI credits and 20 minutes of
              runtime each month, no card required.
            </span>
          </div>

          {/* Controls row */}
          <div className="mt-10 flex flex-wrap items-center justify-center gap-4">
            {/* Billing toggle */}
            <div className="flex items-center gap-1 rounded-full border border-white/10 bg-white/[0.04] p-1">
              <button
                onClick={() => setBilling("monthly")}
                className={cn(
                  "rounded-full px-5 py-2 text-sm font-semibold transition-all duration-200",
                  billing === "monthly"
                    ? "bg-white text-slate-950 shadow-sm"
                    : "text-slate-400 hover:text-white"
                )}
              >
                Monthly
              </button>
              <button
                onClick={() => setBilling("annual")}
                className={cn(
                  "flex items-center gap-2 rounded-full px-5 py-2 text-sm font-semibold transition-all duration-200",
                  billing === "annual"
                    ? "bg-white text-slate-950 shadow-sm"
                    : "text-slate-400 hover:text-white"
                )}
              >
                Annual
                <span
                  className={cn(
                    "rounded-full px-2 py-0.5 text-[10px] font-black uppercase tracking-wider transition-colors",
                    billing === "annual"
                      ? "bg-emerald-500 text-white"
                      : "bg-emerald-500/20 text-emerald-400"
                  )}
                >
                  −20%
                </span>
              </button>
            </div>

            {/* Currency toggle */}
            <div className="flex items-center gap-1 rounded-full border border-white/10 bg-white/[0.04] p-1">
              <button
                onClick={() => setCurrencyChoice("USD")}
                className={cn(
                  "rounded-full px-4 py-2 text-sm font-semibold transition-all duration-200",
                  currency === "USD"
                    ? "bg-white text-slate-950 shadow-sm"
                    : "text-slate-400 hover:text-white"
                )}
              >
                🌍 USD
              </button>
              <button
                onClick={() => setCurrencyChoice("BDT")}
                className={cn(
                  "flex items-center gap-1.5 rounded-full px-4 py-2 text-sm font-semibold transition-all duration-200",
                  currency === "BDT"
                    ? "bg-[#006a4e] text-white shadow-sm"
                    : "text-slate-400 hover:text-white"
                )}
              >
                🇧🇩 BDT
                {detected && currency !== "BDT" && (
                  <span className="h-1.5 w-1.5 rounded-full bg-emerald-400 animate-pulse" />
                )}
              </button>
            </div>
          </div>

          {/* BDT callout banner */}
          <AnimatePresence>
            {currency === "BDT" && (
              <motion.div
                initial={{ opacity: 0, height: 0, marginTop: 0 }}
                animate={{ opacity: 1, height: "auto", marginTop: 16 }}
                exit={{ opacity: 0, height: 0, marginTop: 0 }}
                className="overflow-hidden"
              >
                <div className="mx-auto inline-flex items-center gap-2 rounded-2xl border border-[#006a4e]/40 bg-[#006a4e]/10 px-5 py-2.5 text-sm text-emerald-300">
                  <span>🇧🇩</span>
                  <span>
                    Showing{" "}
                    <strong className="text-white">Bangladeshi Taka (BDT)</strong> pricing —
                    localized for users in Bangladesh
                  </span>
                </div>
              </motion.div>
            )}
          </AnimatePresence>
        </motion.div>

        {/* ── Pricing cards ── */}
        <div className="grid gap-6 lg:grid-cols-3 lg:items-stretch">
          {mergedPlans.map((plan, index) => {
            const price =
              currency === "BDT"
                ? plan.bdtPrice[billing]
                : plan.price[billing];

            return (
              <motion.div
                key={plan.id}
                initial={{ opacity: 0, y: 30 }}
                animate={{ opacity: 1, y: 0 }}
                transition={{
                  duration: 0.6,
                  delay: index * 0.1,
                  ease: [0.16, 1, 0.3, 1],
                }}
                whileHover={{ y: -6, transition: { duration: 0.2 } }}
                className={cn(
                  "relative flex h-full flex-col rounded-[2rem] border p-8 shadow-[0_24px_80px_rgba(0,0,0,0.4)]",
                  plan.featured
                    ? "border-[#f6a50d]/50 bg-[linear-gradient(160deg,rgba(246, 165, 13,0.2),rgba(15,9,1,0.55))]"
                    : "border-white/[0.09] bg-[linear-gradient(160deg,rgba(255,255,255,0.05),rgba(0,0,0,0.4))]"
                )}
              >
                {/* Featured glow */}
                {plan.featured && (
                  <div className="pointer-events-none absolute -inset-px rounded-[2rem] bg-[radial-gradient(ellipse_at_top,rgba(246, 165, 13,0.18),transparent_65%)]" />
                )}

                {/* Badge */}
                {plan.badge && (
                  <div
                    className={cn(
                      "mb-5 inline-flex w-fit items-center gap-1.5 rounded-full px-3 py-1 text-[10px] font-black uppercase tracking-[0.18em]",
                      plan.featured
                        ? "border border-[#f6a50d]/40 bg-[#f6a50d]/15 text-[#f6a50d]"
                        : "border border-white/15 bg-white/5 text-slate-300"
                    )}
                  >
                    {plan.id === "pro" && <Star className="h-3 w-3 fill-current" />}
                    {plan.badge}
                  </div>
                )}

                {/* Plan name & icon */}
                <div className="flex items-center gap-3 mb-2">
                  <div
                    className={cn(
                      "flex h-9 w-9 items-center justify-center rounded-xl border",
                      plan.featured
                        ? "border-[#f6a50d]/40 bg-[#f6a50d]/15 text-[#f6a50d]"
                        : "border-white/10 bg-white/5 text-slate-300"
                    )}
                  >
                    {plan.icon}
                  </div>
                  <p className="text-xs font-black uppercase tracking-[0.2em] text-[#e8dcc5]">
                    {plan.name}
                  </p>
                </div>

                {/* Price */}
                <div className="mt-4 flex items-end gap-2">
                  <AnimatePresence mode="wait">
                    <motion.p
                      key={`${price}-${currency}`}
                      initial={{ opacity: 0, y: -8 }}
                      animate={{ opacity: 1, y: 0 }}
                      exit={{ opacity: 0, y: 8 }}
                      transition={{ duration: 0.2 }}
                      className="font-display text-5xl font-bold tracking-tight text-white"
                    >
                      {formatPrice(price, currency)}
                    </motion.p>
                  </AnimatePresence>
                  <div className="pb-1.5 text-xs text-[#a89880]">
                    <div className="uppercase tracking-[0.14em]">per month</div>
                    {annualSaving && (
                      <div className="text-emerald-400 font-semibold">billed annually</div>
                    )}
                  </div>
                </div>

                {/* USD equivalent when showing BDT */}
                {currency === "BDT" && (
                  <p className="mt-1 text-[11px] text-slate-500">
                    ≈ {formatPrice(plan.price[billing], "USD")} USD
                  </p>
                )}

                {/* Description */}
                <p className="mt-4 text-sm leading-relaxed text-[#c8bba9]">{plan.description}</p>

                {/* Features */}
                <ul className="mt-6 flex-1 space-y-2.5">
                  {plan.features.map((f) => (
                    <li key={f.label} className="flex items-center gap-3 text-sm">
                      <CheckCircle2
                        className={cn(
                          "h-4 w-4 shrink-0",
                          f.included
                            ? plan.featured
                              ? "text-[#f6a50d]"
                              : "text-emerald-400"
                            : "text-white/15"
                        )}
                      />
                      <span
                        className={
                          f.included ? "text-[#e8e0d0]" : "text-[#5a5242] line-through"
                        }
                      >
                        {f.label}
                      </span>
                    </li>
                  ))}
                </ul>

                {/* CTA */}
                <Link
                  href={`/sign-in?next=/dashboard/billing&plan=${plan.ctaPlan}`}
                  className={cn(
                    "mt-8 flex h-12 items-center justify-center gap-2 rounded-full text-sm font-bold uppercase tracking-[0.12em] transition-all",
                    plan.featured
                      ? "bg-[#f6a50d] text-[#1c1100] hover:bg-[#ffb52e] shadow-[0_0_28px_rgba(246, 165, 13,0.35)] hover:shadow-[0_0_40px_rgba(246, 165, 13,0.5)]"
                      : "border border-white/15 bg-white/[0.06] text-white hover:bg-white/12 hover:border-white/25"
                  )}
                >
                  {plan.cta}
                  <ChevronRight className="h-4 w-4" />
                </Link>
              </motion.div>
            );
          })}
        </div>

        {/* ── Guarantees strip ── */}
        <motion.div
          initial={{ opacity: 0, y: 20 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.6, delay: 0.4 }}
          className="mt-14 grid grid-cols-2 gap-4 sm:grid-cols-4"
        >
          {guarantees.map((g) => (
            <div
              key={g.text}
              className="flex items-center gap-3 rounded-2xl border border-white/[0.07] bg-white/[0.02] px-5 py-4"
            >
              <span className="text-[#f6a50d] shrink-0">{g.icon}</span>
              <p className="text-xs font-medium leading-snug text-[#bdaf9a]">{g.text}</p>
            </div>
          ))}
        </motion.div>

        {/* ── Comparison table ── */}
        <motion.div
          initial={{ opacity: 0, y: 24 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.6, delay: 0.5 }}
          className="mt-20"
        >
          <div className="mb-8 text-center">
            <p className="text-[11px] font-black uppercase tracking-[0.26em] text-[#f6a50d]/70">
              Compare Plans
            </p>
            <h2 className="mt-3 font-display text-3xl font-bold text-white md:text-4xl">
              Everything side by side
            </h2>
          </div>

          <div className="overflow-x-auto rounded-[1.5rem] border border-white/10">
            <table className="w-full min-w-[640px] text-sm">
              <thead>
                <tr className="border-b border-white/10 bg-white/[0.03]">
                  <th className="p-5 text-left text-xs font-black uppercase tracking-[0.2em] text-slate-500">
                    Feature
                  </th>
                  {mergedPlans.map((p) => (
                    <th
                      key={p.id}
                      className={cn(
                        "p-5 text-center text-xs font-black uppercase tracking-[0.18em]",
                        p.featured ? "text-[#f6a50d]" : "text-slate-400"
                      )}
                    >
                      {p.name}
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody className="divide-y divide-white/[0.06]">
                {[
                  { label: "Monthly price", values: ["$9.99", "$14.99", "$19.99"] },
                  { label: "AI Credits / mo", values: ["600", "3,000", "7,000"] },
                  { label: "Runtime minutes / mo", values: ["300 min", "900 min", "1,200 min"] },
                  { label: "AI Model", values: ["Fast", "Fast + advanced", "Fast + advanced"] },
                  { label: "Languages", values: ["10", "15+", "15+"] },
                  { label: "Resume parsing", values: ["✓", "✓", "✓"] },
                  { label: "Job description matching", values: ["✓", "✓", "✓"] },
                  { label: "Stealth mode overlay", values: ["✓", "✓", "✓"] },
                  { label: "AI feedback & analytics", values: ["—", "✓", "✓"] },
                  { label: "Screen capture", values: ["—", "✓", "✓"] },
                  { label: "Support", values: ["Email", "Standard", "Priority"] },
                ].map((row, i) => (
                  <tr
                    key={row.label}
                    className={cn(
                      "transition-colors hover:bg-white/[0.02]",
                      i % 2 === 0 ? "bg-transparent" : "bg-white/[0.01]"
                    )}
                  >
                    <td className="p-5 text-slate-400">{row.label}</td>
                    {row.values.map((v, vi) => (
                      <td
                        key={vi}
                        className={cn(
                          "p-5 text-center font-medium",
                          v === "—"
                            ? "text-white/20"
                            : mergedPlans[vi]?.featured
                              ? "text-[#f6a50d]"
                              : "text-slate-300",
                          v === "✓" && "text-emerald-400"
                        )}
                      >
                        {v}
                      </td>
                    ))}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </motion.div>

        {/* ── FAQ ── */}
        <motion.div
          initial={{ opacity: 0, y: 24 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.6, delay: 0.6 }}
          className="mt-20 max-w-3xl mx-auto"
        >
          <div className="mb-10 text-center">
            <p className="text-[11px] font-black uppercase tracking-[0.26em] text-[#f6a50d]/70">FAQ</p>
            <h2 className="mt-3 font-display text-3xl font-bold text-white md:text-4xl">
              Straight answers before you commit
            </h2>
          </div>

          <div className="space-y-3">
            {faq.map((item, i) => (
              <motion.div
                key={i}
                layout
                className="overflow-hidden rounded-2xl border border-white/10 bg-white/[0.02]"
              >
                <button
                  onClick={() => setOpenFaq(openFaq === i ? null : i)}
                  className="flex w-full items-center justify-between p-5 text-left"
                >
                  <span className="text-sm font-semibold text-[#f0e8d9] md:text-base pr-4">
                    {item.q}
                  </span>
                  <motion.div
                    animate={{ rotate: openFaq === i ? 90 : 0 }}
                    transition={{ duration: 0.2 }}
                  >
                    <ChevronRight className="h-4 w-4 shrink-0 text-slate-400" />
                  </motion.div>
                </button>
                <AnimatePresence initial={false}>
                  {openFaq === i && (
                    <motion.div
                      initial={{ height: 0, opacity: 0 }}
                      animate={{ height: "auto", opacity: 1 }}
                      exit={{ height: 0, opacity: 0 }}
                      transition={{ duration: 0.25, ease: "easeInOut" }}
                    >
                      <p className="px-5 pb-5 text-sm leading-relaxed text-[#cabca5]">
                        {item.a}
                      </p>
                    </motion.div>
                  )}
                </AnimatePresence>
              </motion.div>
            ))}
          </div>
        </motion.div>

        {/* ── Final CTA ── */}
        <motion.div
          initial={{ opacity: 0, y: 24 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.6, delay: 0.7 }}
          className="relative mt-20 overflow-hidden rounded-[2rem] border border-[#f6a50d]/20 bg-[radial-gradient(ellipse_at_center,rgba(246, 165, 13,0.15),rgba(15,9,1,0.6))] p-12 text-center"
        >
          <div className="pointer-events-none absolute inset-0 bg-[radial-gradient(ellipse_at_center,rgba(246, 165, 13,0.12),transparent_65%)]" />
          <div className="relative">
            <p className="text-[11px] font-black uppercase tracking-[0.26em] text-[#f6a50d]/80">
              Ready to start?
            </p>
            <h2 className="mt-3 font-display text-3xl font-bold text-white md:text-5xl">
              Bring structure to every critical conversation.
            </h2>
            <p className="mx-auto mt-4 max-w-xl text-[#c5b89e] md:text-lg">
              Create your account and configure your first meeting context in under 2 minutes.
            </p>
            <div className="mt-8 flex flex-wrap items-center justify-center gap-4">
              <Link
                href="/sign-in?next=/dashboard/billing"
                className="inline-flex h-14 items-center gap-2 rounded-full bg-gradient-to-r from-[#f6a50d] to-[#c47f06] px-8 text-sm font-bold uppercase tracking-[0.14em] text-[#1c1100] shadow-[0_0_40px_rgba(246, 165, 13,0.3)] transition-all hover:scale-[1.02] hover:shadow-[0_0_60px_rgba(246, 165, 13,0.45)]"
              >
                Get started free
                <ArrowRight className="h-4 w-4" />
              </Link>
              <Link
                href="#pricing"
                onClick={() => window.scrollTo({ top: 0, behavior: "smooth" })}
                className="inline-flex h-14 items-center rounded-full border border-white/15 bg-white/[0.04] px-8 text-sm font-semibold text-white/80 hover:bg-white/10 hover:text-white transition-colors"
              >
                Compare plans ↑
              </Link>
            </div>
          </div>
        </motion.div>
      </div>
    </div>
  );
}
