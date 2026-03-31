"use client";

import Link from "next/link";
import { motion } from "framer-motion";
import {
  ArrowRight,
  CheckCircle2,
  ChevronRight,
  Cpu,
  CreditCard,
  Download,
  LockKeyhole,
  MessagesSquare,
  MonitorSmartphone,
  Network,
  ShieldCheck,
  Sparkles,
  Workflow
} from "lucide-react";
import { appConfig } from "@/lib/config";
import { cn } from "@/lib/utils";
import {
  capabilityCards,
  landingFaq,
  securityPoints,
  stackBadges,
  workflowSteps
} from "@/lib/marketing";

type MarketingPlan = {
  id: string;
  name: string;
  description: string;
  priceLabel: string;
  billingLabel: string;
  highlights: string[];
  featured: boolean;
};

type Props = {
  ctaHref?: string;
  ctaLabel?: string;
  showInlinePricing?: boolean;
  plans?: MarketingPlan[];
};

const localFallbackPlans: MarketingPlan[] = [
  {
    id: "starter",
    name: "Starter",
    description: "Entry plan for lighter weekly meeting prep.",
    priceLabel: "$9.99",
    billingLabel: "per month",
    highlights: [
      "Credits refresh each billing cycle",
      "Monthly and annual checkout options",
      "Manage plan in Stripe customer portal"
    ],
    featured: false
  },
  {
    id: "pro",
    name: "Pro",
    description: "Balanced plan for frequent interview and call workflows.",
    priceLabel: "$14.99",
    billingLabel: "per month",
    highlights: [
      "Recommended balance for daily professionals",
      "Monthly and annual checkout options",
      "Manage plan in Stripe customer portal"
    ],
    featured: true
  },
  {
    id: "unlimited",
    name: "Unlimited",
    description: "Highest allowance plan for intensive professional usage.",
    priceLabel: "$19.99",
    billingLabel: "per month",
    highlights: [
      "Largest configured allowance",
      "Monthly and annual checkout options",
      "Manage plan in Stripe customer portal"
    ],
    featured: false
  }
];

function capabilityIcon(id: string) {
  const className = "h-5 w-5 text-amber-300";
  switch (id) {
    case "native":
      return <MonitorSmartphone className={className} />;
    case "speech":
      return <MessagesSquare className={className} />;
    case "context":
      return <Workflow className={className} />;
    case "billing":
      return <CreditCard className={className} />;
    case "sync":
      return <Network className={className} />;
    default:
      return <Sparkles className={className} />;
  }
}

const reveal = {
  hidden: { opacity: 0, y: 24 },
  show: { opacity: 1, y: 0 }
};

const revealTransition = {
  duration: 0.7,
  ease: [0.22, 1, 0.36, 1]
} as const;

export function MarketingShell({
  ctaHref = "/auth",
  ctaLabel = "Create your account",
  showInlinePricing = true,
  plans
}: Props) {
  const resolvedPlans = plans && plans.length > 0 ? plans : localFallbackPlans;
  const primaryDownloadHref =
    appConfig.downloads.mac !== "#"
      ? appConfig.downloads.mac
      : appConfig.downloads.windows !== "#"
        ? appConfig.downloads.windows
        : "/app";

  const isExternalDownload = primaryDownloadHref.startsWith("http");

  return (
    <main className="relative overflow-hidden bg-[#050505] text-[#f4efe4]">
      <section className="relative isolate overflow-hidden px-6 pb-20 pt-24 md:px-10 lg:px-14 lg:pb-24 lg:pt-28">
        <div className="pointer-events-none absolute inset-0 -z-10">
          <div className="absolute inset-0 bg-[radial-gradient(circle_at_20%_16%,rgba(242,202,80,0.18),transparent_36%),radial-gradient(circle_at_86%_18%,rgba(245,150,56,0.14),transparent_33%),radial-gradient(circle_at_50%_80%,rgba(255,200,120,0.08),transparent_38%)]" />
          <div className="absolute -left-32 top-24 h-72 w-72 rounded-full bg-amber-300/10 blur-[110px] animate-ambient-float" />
          <div className="absolute right-0 top-12 h-80 w-80 rounded-full bg-orange-400/10 blur-[120px] animate-ambient-float-delayed" />
          <div className="absolute inset-0 opacity-[0.15] [background-image:linear-gradient(rgba(255,255,255,0.05)_1px,transparent_1px),linear-gradient(90deg,rgba(255,255,255,0.05)_1px,transparent_1px)] [background-size:46px_46px] [mask-image:radial-gradient(circle_at_center,black,transparent_82%)]" />
        </div>

        <div className="mx-auto grid w-full max-w-7xl gap-16 lg:grid-cols-[1.05fr_0.95fr] lg:items-center">
          <motion.div
            variants={reveal}
            initial="hidden"
            animate="show"
            transition={revealTransition}
          >
            <div className="mb-7 inline-flex items-center gap-2 rounded-full border border-amber-200/25 bg-amber-200/10 px-4 py-1.5 text-[11px] font-semibold uppercase tracking-[0.18em] text-amber-200">
              <span className="h-1.5 w-1.5 rounded-full bg-amber-300" />
              Desktop Runtime + Web Control Surface
            </div>

            <h1 className="font-display text-5xl font-bold leading-[0.93] tracking-tight text-[#fef6e5] md:text-7xl lg:text-8xl">
              Surgical clarity for
              <span className="block bg-gradient-to-r from-[#f6d57a] via-[#fbeec7] to-[#dfa42d] bg-clip-text text-transparent">
                high-stakes meetings.
              </span>
            </h1>

            <p className="mt-6 max-w-2xl text-base leading-relaxed text-[#d2c7b3] md:text-lg">
              Desktop app + web control. One account. Hybrid transcription. Manage everything live.
            </p>

            <div className="mt-9 flex flex-wrap items-center gap-3">
              <Link
                href={ctaHref}
                className="group inline-flex h-12 items-center gap-2 rounded-full bg-gradient-to-r from-[#f5c448] to-[#d79f2d] px-6 text-xs font-bold uppercase tracking-wider text-[#221a06] transition-transform hover:scale-[1.02] active:scale-[0.98]"
              >
                {ctaLabel}
                <ArrowRight className="h-3.5 w-3.5 transition-transform group-hover:translate-x-1" />
              </Link>

              <Link
                href="#pricing"
                className="inline-flex h-12 items-center rounded-full border border-white/20 bg-white/5 px-6 text-xs font-semibold uppercase tracking-wider text-white/90 transition-colors hover:bg-white/10"
              >
                See pricing
              </Link>

              <Link
                href={primaryDownloadHref}
                target={isExternalDownload ? "_blank" : undefined}
                rel={isExternalDownload ? "noreferrer" : undefined}
                className="inline-flex h-12 items-center gap-2 rounded-full border border-amber-200/30 bg-amber-200/10 px-6 text-xs font-semibold uppercase tracking-wider text-amber-100 transition-colors hover:bg-amber-200/20"
              >
                <Download className="h-3.5 w-3.5" />
                Download
              </Link>
            </div>

            <div className="mt-7 flex flex-wrap items-center gap-2 text-[10px] uppercase tracking-wider text-[#a89f87]">
              <span className="rounded-full border border-white/10 px-3 py-1">Supabase + Stripe</span>
              <span className="rounded-full border border-white/10 px-3 py-1">Native Swift & WinUI</span>
              <span className="rounded-full border border-white/10 px-3 py-1">Compliant workflows</span>
            </div>
          </motion.div>

          <motion.div
            initial={{ opacity: 0, y: 34 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ duration: 0.95, delay: 0.15, ease: [0.22, 1, 0.36, 1] }}
            className="relative hidden min-h-[520px] lg:block"
          >
            <motion.div
              animate={{ y: [0, -10, 0], rotate: [0, 0.8, 0] }}
              transition={{ duration: 7.5, repeat: Infinity, ease: "easeInOut" }}
              className="absolute left-0 top-14 w-[78%] rounded-3xl border border-amber-100/20 bg-[linear-gradient(180deg,rgba(255,255,255,0.08),rgba(255,255,255,0.02))] p-7 backdrop-blur-xl shadow-[0_30px_90px_rgba(0,0,0,0.45)]"
            >
              <div className="mb-5 flex items-center justify-between">
                <p className="text-[10px] font-semibold uppercase tracking-[0.24em] text-amber-100/80">
                  Live intelligence stream
                </p>
                <Sparkles className="h-4 w-4 text-amber-300" />
              </div>
              <div className="space-y-4">
                <div className="rounded-xl border border-white/10 bg-black/25 p-4">
                  <div className="mb-2 h-2 w-20 rounded-full bg-amber-300/35" />
                  <div className="h-2.5 w-[88%] rounded-full bg-white/75" />
                </div>
                <div className="rounded-xl border border-white/10 bg-black/20 p-4">
                  <div className="mb-2 h-2 w-16 rounded-full bg-white/30" />
                  <div className="h-2.5 w-[72%] rounded-full bg-white/45" />
                </div>
              </div>
            </motion.div>

            <motion.div
              animate={{ y: [0, 12, 0], rotate: [0, -1, 0] }}
              transition={{ duration: 8.8, repeat: Infinity, ease: "easeInOut", delay: 0.5 }}
              className="absolute right-2 top-0 w-[58%] rounded-3xl border border-amber-100/20 bg-black/45 p-6 backdrop-blur-xl"
            >
              <p className="text-[10px] uppercase tracking-[0.24em] text-amber-100/80">Profile context</p>
              <div className="mt-4 space-y-3">
                <div className="h-9 rounded-xl border border-white/10 bg-white/5" />
                <div className="h-9 rounded-xl border border-white/10 bg-white/5" />
              </div>
            </motion.div>

            <motion.div
              animate={{ y: [0, -8, 0], rotate: [0, 0.7, 0] }}
              transition={{ duration: 6.8, repeat: Infinity, ease: "easeInOut", delay: 0.8 }}
              className="absolute bottom-7 right-0 w-[64%] rounded-3xl border border-amber-200/35 bg-gradient-to-br from-amber-300/20 to-transparent p-6 shadow-[0_18px_60px_rgba(212,159,45,0.2)]"
            >
              <div className="mb-4 flex items-center gap-2 text-amber-100">
                <ShieldCheck className="h-4 w-4" />
                <p className="text-[10px] uppercase tracking-[0.24em]">Policy + billing guardrails</p>
              </div>
              <p className="text-sm leading-relaxed text-[#f2e8d6]">
                Usage limits and model access are enforced from active subscription state before billable cloud actions run.
              </p>
            </motion.div>
          </motion.div>
        </div>
      </section>

      <section className="border-y border-white/10 bg-black/35 py-9">
        <div className="mx-auto flex w-full max-w-7xl flex-wrap items-center justify-center gap-3 px-6 md:px-10 lg:px-14">
          {stackBadges.map((badge) => (
            <span
              key={badge}
              className="rounded-full border border-white/15 bg-white/[0.03] px-4 py-1.5 text-[11px] font-semibold uppercase tracking-[0.16em] text-[#dacdb7]"
            >
              {badge}
            </span>
          ))}
        </div>
      </section>

      <section id="capabilities" className="relative px-6 py-24 md:px-10 lg:px-14 lg:py-28">
        <div className="pointer-events-none absolute inset-0 -z-10 bg-[radial-gradient(circle_at_30%_20%,rgba(250,201,76,0.08),transparent_35%),radial-gradient(circle_at_70%_80%,rgba(246,154,59,0.06),transparent_32%)]" />
        <div className="mx-auto w-full max-w-7xl">
          <motion.div
            variants={reveal}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true, amount: 0.35 }}
            transition={revealTransition}
            className="mb-14 flex flex-col gap-5 lg:mb-16 lg:flex-row lg:items-end lg:justify-between"
          >
            <div>
              <p className="text-[10px] font-semibold uppercase tracking-wider text-amber-200/70">What you get</p>
              <h2 className="mt-3 font-display text-3xl font-bold tracking-tight text-[#fbf5e8] md:text-5xl">
                Everything built in.
              </h2>
            </div>
            <p className="max-w-md text-sm leading-relaxed text-[#cabfa9] md:text-base">
              Fast, local-first desktop. Unified web account. Hybrid speech. Billing in one place.
            </p>
          </motion.div>

          <motion.div className="grid gap-4 md:grid-cols-2 xl:grid-cols-3">
            {capabilityCards.map((card, index) => (
              <motion.article
                key={card.id}
                variants={reveal}
                initial="hidden"
                whileInView="show"
                viewport={{ once: true, amount: 0.2 }}
                transition={{ ...revealTransition, delay: index * 0.06 }}
                whileHover={{ y: -4 }}
                className="rounded-2xl border border-white/10 bg-white/[0.03] p-6 backdrop-blur-sm hover:border-amber-200/30 transition-colors duration-300"
              >
                <div className="mb-4 inline-flex h-10 w-10 items-center justify-center rounded-xl border border-amber-200/30 bg-amber-200/10">
                  {capabilityIcon(card.id)}
                </div>
                <h3 className="text-lg font-semibold tracking-tight text-[#f8f1e2]">{card.title}</h3>
                <p className="mt-2 text-xs leading-relaxed text-[#cbbda6]">{card.body}</p>
                <ul className="mt-4 space-y-2 text-xs text-[#e2d8c5]">
                  {card.points.map((point) => (
                    <li key={point} className="flex items-start gap-2">
                      <CheckCircle2 className="mt-0.5 h-3 w-3 shrink-0 text-amber-300" />
                      <span>{point}</span>
                    </li>
                  ))}
                </ul>
              </motion.article>
            ))}
          </motion.div>
        </div>
      </section>

      <section className="border-y border-white/10 bg-black/35 px-6 py-24 md:px-10 lg:px-14">
        <div className="mx-auto w-full max-w-7xl">
          <motion.div
            variants={reveal}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true, amount: 0.4 }}
            transition={revealTransition}
            className="mb-10"
          >
            <p className="text-[10px] font-semibold uppercase tracking-wider text-amber-200/70">Onboarding</p>
            <h2 className="mt-3 font-display text-3xl font-bold tracking-tight text-[#fbf5e8] md:text-5xl">
              Ready in minutes.
            </h2>
          </motion.div>

          <motion.div className="grid gap-4 lg:grid-cols-3">
            {workflowSteps.map((step, index) => (
              <motion.div
                key={step.step}
                variants={reveal}
                initial="hidden"
                whileInView="show"
                viewport={{ once: true, amount: 0.2 }}
                transition={{ ...revealTransition, delay: index * 0.08 }}
                className="rounded-2xl border border-white/10 bg-gradient-to-br from-white/5 to-white/[0.02] p-6 backdrop-blur-sm"
              >
                <motion.div 
                  className="mb-4 inline-flex h-9 w-9 items-center justify-center rounded-lg border border-amber-200/40 bg-amber-200/15 text-xs font-bold text-amber-200"
                  whileHover={{ scale: 1.1 }}
                >
                  {step.step}
                </motion.div>
                <h3 className="text-sm font-semibold tracking-tight text-[#f9f2e3]">{step.title}</h3>
                <p className="mt-2 text-xs leading-relaxed text-[#d1c3ad]">{step.body}</p>
              </motion.div>
            ))}
          </motion.div>
        </div>
      </section>

      {showInlinePricing ? (
        <section id="pricing" className="relative px-6 py-24 md:px-10 lg:px-14 lg:py-28">
          <div className="pointer-events-none absolute inset-0 -z-10 bg-[radial-gradient(circle_at_50%_20%,rgba(244,189,60,0.09),transparent_35%)]" />
          <div className="mx-auto w-full max-w-7xl">
            <motion.div
              variants={reveal}
              initial="hidden"
              whileInView="show"
              viewport={{ once: true, amount: 0.4 }}
              transition={revealTransition}
              className="mb-14 text-center"
            >
              <p className="text-[10px] font-semibold uppercase tracking-wider text-amber-200/70">Plans</p>
              <h2 className="mt-3 font-display text-3xl font-bold tracking-tight text-[#fcf5e8] md:text-5xl">
                Choose what fits.
              </h2>
              <p className="mx-auto mt-4 max-w-2xl text-sm leading-relaxed text-[#cabca5] md:text-base">
                Flexible billing with monthly or annual options. Upgrade, downgrade, or cancel anytime.
              </p>
            </motion.div>

            <motion.div className="grid gap-5 lg:grid-cols-3 lg:items-stretch">
              {resolvedPlans.map((plan, index) => (
                <motion.article
                  key={plan.id}
                  variants={reveal}
                  initial="hidden"
                  whileInView="show"
                  viewport={{ once: true, amount: 0.2 }}
                  transition={{ ...revealTransition, delay: index * 0.1 }}
                  whileHover={{ y: -6 }}
                  className={cn(
                    "relative flex h-full flex-col rounded-2xl border p-6 backdrop-blur-sm transition-all duration-300",
                    plan.featured
                      ? "border-amber-200/50 bg-gradient-to-br from-amber-200/20 to-amber-200/[0.05] shadow-lg shadow-amber-900/20"
                      : "border-white/15 bg-white/5 hover:border-white/25"
                  )}
                >
                  {plan.featured ? (
                    <motion.span className="mb-3 inline-flex w-fit rounded-full border border-amber-100/50 bg-amber-100/20 px-2.5 py-0.5 text-[9px] font-bold uppercase tracking-wider text-amber-100"
                      initial={{ scale: 0.8, opacity: 0 }}
                      animate={{ scale: 1, opacity: 1 }}
                      transition={{ delay: 0.3 }}
                    >
                      ⭐ Best for you
                    </motion.span>
                  ) : null}

                  <p className="text-[10px] font-semibold uppercase tracking-wider text-[#e8dcc5]">{plan.name}</p>
                  <div className="mt-3 flex items-baseline gap-1">
                    <p className="font-display text-4xl font-bold tracking-tight text-[#fff8eb]">{plan.priceLabel}</p>
                    <p className="text-[9px] uppercase tracking-wider text-[#dacdb6]">{plan.billingLabel}</p>
                  </div>

                  <p className="mt-3 text-xs leading-relaxed text-[#dfd4c0]">{plan.description}</p>

                  <ul className="mt-5 flex-1 space-y-2 text-xs text-[#f0e8db]">
                    {plan.highlights.map((highlight) => (
                      <li key={highlight} className="flex items-start gap-2">
                        <CheckCircle2 className="mt-0.5 h-3 w-3 shrink-0 text-amber-300" />
                        <span>{highlight}</span>
                      </li>
                    ))}
                  </ul>

                  <Link
                    href={`/auth?next=/app/billing&plan=${plan.id}`}
                    className={cn(
                      "mt-6 inline-flex h-11 items-center justify-center gap-2 rounded-full text-xs font-semibold uppercase tracking-wider transition-all duration-300",
                      plan.featured
                        ? "bg-amber-200 text-amber-950 hover:bg-amber-100 hover:shadow-lg hover:shadow-amber-900/30"
                        : "border border-white/20 bg-white/5 text-white hover:bg-white/10"
                    )}
                  >
                    Get started
                    <ChevronRight className="h-3.5 w-3.5" />
                  </Link>
                </motion.article>
              ))}
            </motion.div>
          </div>
        </section>
      ) : null}

      <section id="security" className="border-y border-white/10 bg-black/40 px-6 py-24 md:px-10 lg:px-14">
        <div className="mx-auto grid w-full max-w-7xl gap-12 lg:grid-cols-[0.95fr_1.05fr] lg:items-start">
          <motion.div
            variants={reveal}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true, amount: 0.35 }}
            transition={revealTransition}
          >
            <p className="text-[10px] font-semibold uppercase tracking-wider text-amber-200/70">Security</p>
            <h2 className="mt-3 font-display text-3xl font-bold tracking-tight text-[#fdf5e8] md:text-5xl">
              Built-in protection.
            </h2>
            <p className="mt-4 max-w-md text-sm leading-relaxed text-[#cbbda7] md:text-base">
              Auth, credential storage, and access control from the ground up—not retrofitted.
            </p>
          </motion.div>

          <motion.div
            variants={reveal}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true, amount: 0.3 }}
            transition={{ ...revealTransition, delay: 0.08 }}
            className="rounded-[1.8rem] border border-amber-200/25 bg-[linear-gradient(160deg,rgba(242,201,80,0.14),rgba(20,13,5,0.2))] p-7"
          >
            <div className="mb-5 flex items-center gap-3">
              <div className="flex h-11 w-11 items-center justify-center rounded-2xl border border-amber-200/35 bg-amber-200/15">
                <LockKeyhole className="h-5 w-5 text-amber-100" />
              </div>
              <p className="text-sm font-semibold uppercase tracking-[0.18em] text-amber-100">Verified implementation notes</p>
            </div>
            <ul className="space-y-3 text-sm leading-relaxed text-[#f2e8d6] md:text-base">
              {securityPoints.map((point) => (
                <li key={point} className="flex items-start gap-2.5">
                  <CheckCircle2 className="mt-0.5 h-4 w-4 shrink-0 text-amber-200" />
                  <span>{point}</span>
                </li>
              ))}
            </ul>
          </motion.div>
        </div>
      </section>

      <section className="px-6 py-24 md:px-10 lg:px-14">
        <div className="mx-auto w-full max-w-5xl">
          <motion.div
            variants={reveal}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true, amount: 0.4 }}
            transition={revealTransition}
            className="mb-10 text-center"
          >
            <p className="text-[10px] font-semibold uppercase tracking-wider text-amber-200/70">Questions?</p>
            <h2 className="mt-3 font-display text-3xl font-bold tracking-tight text-[#fdf5e8] md:text-5xl">
              We've got answers.
            </h2>
          </motion.div>

          <motion.div className="space-y-3">
            {landingFaq.map((item, index) => (
              <motion.details
                key={item.question}
                variants={reveal}
                initial="hidden"
                whileInView="show"
                viewport={{ once: true, amount: 0.15 }}
                transition={{ ...revealTransition, delay: index * 0.06 }}
                className="group rounded-xl border border-white/10 bg-white/[0.02] px-5 py-4 hover:border-white/20 transition-colors duration-300"
              >
                <summary className="cursor-pointer list-none text-sm font-semibold tracking-tight text-[#f8f0e2] flex items-center justify-between">
                  {item.question}
                  <motion.span className="inline-flex items-center justify-center" initial={{ rotate: 0 }} animate={{ rotate: "open" in document.createElement("details") ? 0 : 0 }}>
                    <ChevronRight className="h-4 w-4 text-amber-300" />
                  </motion.span>
                </summary>
                <motion.p className="mt-2 text-xs leading-relaxed text-[#cdbfa9]"
                  initial={{ opacity: 0, height: 0 }}
                  animate={{ opacity: 1, height: "auto" }}
                  exit={{ opacity: 0, height: 0 }}
                >
                  {item.answer}
                </motion.p>
              </motion.details>
            ))}
          </motion.div>
        </div>
      </section>

      <section className="relative overflow-hidden border-t border-white/10 px-6 py-20 md:px-10 lg:px-14">
        <div className="pointer-events-none absolute inset-0 -z-10 bg-[radial-gradient(circle_at_center,rgba(243,195,70,0.2),transparent_50%)]" />
        <div className="mx-auto flex w-full max-w-5xl flex-col items-center text-center">
          <motion.div
            variants={reveal}
            initial="hidden"
            whileInView="show"
            viewport={{ once: true, amount: 0.35 }}
            transition={revealTransition}
          >
            <p className="text-[10px] font-semibold uppercase tracking-wider text-amber-200/70">Ready?</p>
            <h2 className="mt-3 font-display text-3xl font-bold leading-tight tracking-tight text-[#fff5df] md:text-5xl">
              Start now.
            </h2>
            <p className="mx-auto mt-4 max-w-2xl text-sm leading-relaxed text-[#ccbfa9] md:text-base">
              Free account with your first profile. Upgrade when you're ready.
            </p>
          </motion.div>

          <div className="mt-8 flex flex-wrap items-center justify-center gap-3">
            <Link
              href={ctaHref}
              className="inline-flex h-12 items-center gap-2 rounded-full bg-gradient-to-r from-[#f5c447] to-[#ddac3b] px-6 text-xs font-bold uppercase tracking-wider text-[#241b06] transition-all hover:scale-[1.03] hover:shadow-lg hover:shadow-amber-900/40 active:scale-[0.97]"
            >
              {ctaLabel}
              <ArrowRight className="h-3.5 w-3.5" />
            </Link>

            <Link
              href="/pricing"
              className="inline-flex h-12 items-center rounded-full border border-white/20 bg-white/5 px-6 text-xs font-semibold uppercase tracking-wider text-white/90 transition-all hover:bg-white/[0.08] hover:border-white/30"
            >
              View plans
            </Link>
          </div>
        </div>
      </section>

      <footer className="border-t border-white/10 bg-black/70 px-6 py-12 md:px-10 lg:px-14">
        <div className="mx-auto flex w-full max-w-7xl flex-col gap-8 md:flex-row md:items-end md:justify-between">
          <div>
            <div className="inline-flex items-center gap-2 text-2xl font-semibold tracking-tight text-[#f3dfb7]">
              <div className="flex h-8 w-8 items-center justify-center rounded-lg bg-gradient-to-br from-[#f3ca58] to-[#c88b1f]">
                <Cpu className="h-4 w-4 text-[#291d07]" />
              </div>
              Meeting Flow
            </div>
            <p className="mt-3 max-w-md text-sm leading-relaxed text-[#b7a98f]">
              Native desktop interview-assistance software with Supabase-backed account control and Stripe subscription management.
            </p>
          </div>

          <div className="grid grid-cols-2 gap-8 text-sm text-[#cdbfa9]">
            <div className="space-y-2">
              <p className="text-[11px] font-semibold uppercase tracking-[0.2em] text-[#efd7a3]">Product</p>
              <Link href="/pricing" className="block hover:text-white">Pricing</Link>
              <Link href="/app" className="block hover:text-white">Workspace</Link>
            </div>
            <div className="space-y-2">
              <p className="text-[11px] font-semibold uppercase tracking-[0.2em] text-[#efd7a3]">Legal</p>
              <Link href="/terms" className="block hover:text-white">Terms</Link>
              <Link href="/privacy" className="block hover:text-white">Privacy</Link>
            </div>
          </div>
        </div>
      </footer>
    </main>
  );
}
