"use client";

import Link from "next/link";
import { motion, useScroll, useTransform } from "framer-motion";
import { 
  Check, 
  ChevronRight, 
  Sparkles, 
  ArrowRight, 
  Globe, 
  Zap, 
  History, 
  Cpu, 
  ShieldCheck,
  Play,
  Download,
  Terminal,
  Layers,
  Layout
} from "lucide-react";
import { cn } from "@/lib/utils";
import { appConfig } from "@/lib/config";
import {
  featureCards,
  howItWorks,
  pricingFaq,
  setupHighlights,
  trustItems
} from "@/lib/marketing";

type Props = {
  ctaHref?: string;
  ctaLabel?: string;
  showInlinePricing?: boolean;
};

export function MarketingShell({
  ctaHref = "/auth",
  ctaLabel = "Create your account",
  showInlinePricing = true
}: Props) {
  const plans = [
    {
      id: "starter",
      name: "Starter",
      price: "$9.99",
      period: "per month",
      description: "Perfect for occasional high-stakes meetings.",
      icon: <Zap className="h-5 w-5 text-amber-400" />,
      features: [
        "600 credits/mo (≈ 2h runtime)",
        "Advanced AI models (Flash Lite)",
        "3 primary languages support",
        "10 session history archive",
        "Standard processing speed"
      ],
      accent: "border-white/10"
    },
    {
      id: "pro",
      name: "Professional",
      price: "$14.99",
      period: "per month",
      description: "For serious professionals and power users.",
      icon: <Sparkles className="h-5 w-5 text-cyan-400" />,
      features: [
        "3000 credits/mo (≈ 10h runtime)",
        "Top-tier AI models (Full Flash)",
        "10 language support",
        "50 session history archive",
        "Priority processing queue",
        "Custom meeting context"
      ],
      popular: true,
      accent: "border-amber-400/30"
    },
    {
      id: "unlimited",
      name: "Premium",
      price: "$19.99",
      period: "per month",
      description: "Maximum intelligence for every call.",
      icon: <ShieldCheck className="h-5 w-5 text-emerald-400" />,
      features: [
        "7000 credits/mo (≈ 23h runtime)",
        "Unrestricted AI models (Pro)",
        "Unlimited language support",
        "Infinite session history",
        "Highest priority processing",
        "Advanced context tuning"
      ],
      accent: "border-cyan-300/20"
    }
  ];

  return (
    <div className="flex flex-col bg-graphite selection:bg-amber-500/30 selection:text-amber-200 overflow-x-hidden">
      {/* Hero Section */}
      <section className="relative flex min-h-screen flex-col items-center justify-center overflow-hidden px-6 pb-24 pt-32 text-center md:px-10">
        {/* Animated Background Elements */}
        <div className="absolute inset-0 z-0">
          <motion.div 
            animate={{ 
              scale: [1, 1.2, 1],
              opacity: [0.1, 0.15, 0.1] 
            }}
            transition={{ duration: 8, repeat: Infinity, ease: "easeInOut" }}
            className="absolute top-1/4 left-1/4 h-[500px] w-[500px] rounded-full bg-amber-500/10 blur-[120px]" 
          />
          <motion.div 
            animate={{ 
              scale: [1, 1.3, 1],
              opacity: [0.05, 0.1, 0.05] 
            }}
            transition={{ duration: 10, repeat: Infinity, ease: "easeInOut", delay: 1 }}
            className="absolute bottom-1/4 right-1/4 h-[600px] w-[600px] rounded-full bg-cyan-500/5 blur-[100px]" 
          />
          <div className="absolute inset-0 bg-[url('/grid.svg')] bg-center [mask-image:linear-gradient(180deg,white,rgba(255,255,255,0))]" />
        </div>

        <motion.div
          initial={{ opacity: 0, y: 30 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.8, ease: "easeOut" }}
          className="relative z-10 max-w-7xl mx-auto"
        >
          <motion.div
            initial={{ opacity: 0, scale: 0.9 }}
            animate={{ opacity: 1, scale: 1 }}
            transition={{ delay: 0.2 }}
            className="mx-auto mb-8 flex max-w-fit items-center gap-2 rounded-full border border-white/10 bg-white/5 px-4 py-1.5 text-[10px] font-bold uppercase tracking-[0.2em] text-amber-200 backdrop-blur-md"
          >
            <span className="flex h-2 w-2 rounded-full bg-amber-400 animate-pulse" />
            V2.0 Core Release • Native Performance
          </motion.div>
          
          <h1 className="mx-auto max-w-5xl font-display text-5xl font-bold leading-[1.05] tracking-tight text-white md:text-8xl lg:text-9xl">
            High-Stakes <br />
            <span className="bg-gradient-to-r from-amber-300 via-amber-100 to-amber-500 bg-clip-text text-transparent">
              Intelligence
            </span>
          </h1>
          
          <p className="mx-auto mt-10 max-w-2xl text-lg text-slate-400 md:text-xl leading-relaxed">
            The premium intelligence layer for critical conversations. 
            Real-time insights, context-syncing, and administrative control—built for professionals.
          </p>

          <div className="mt-14 flex flex-col items-center justify-center gap-5 sm:flex-row">
            <Link 
              href={ctaHref} 
              className="group relative flex h-16 items-center justify-center gap-2 rounded-full bg-white px-10 text-lg font-bold text-graphite transition-all hover:scale-105 active:scale-95 shadow-[0_0_30px_rgba(255,255,255,0.15)]"
            >
              {ctaLabel}
              <ArrowRight className="h-5 w-5 transition-transform group-hover:translate-x-1" />
            </Link>
            <Link 
              href="#pricing"
              className="flex h-16 items-center justify-center gap-3 rounded-full border border-white/10 bg-white/5 px-10 text-lg font-medium text-white backdrop-blur-md transition-all hover:bg-white/10 active:scale-95"
            >
              View Plans
            </Link>
          </div>
        </motion.div>

        {/* Dashboard Preview */}
        <motion.div 
          initial={{ opacity: 0, y: 60 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ delay: 0.5, duration: 1.2, ease: [0.16, 1, 0.3, 1] }}
          className="relative mt-24 w-full max-w-6xl px-4"
        >
          <div className="group relative rounded-[2.5rem] border border-white/10 bg-[#0a0f18] p-3 shadow-[0_0_50px_rgba(0,0,0,0.5)] backdrop-blur-sm overflow-hidden">
            <div className="absolute inset-0 bg-gradient-to-br from-amber-500/5 via-transparent to-cyan-500/5 opacity-0 group-hover:opacity-100 transition-opacity duration-1000" />
            <div className="relative aspect-[16/9] rounded-[1.75rem] bg-[#0c121d] border border-white/5 overflow-hidden flex flex-col">
              {/* Fake UI Header */}
              <div className="h-10 border-b border-white/5 bg-white/[0.02] flex items-center px-4 gap-1.5">
                 <div className="h-2 w-2 rounded-full bg-red-400/40" />
                 <div className="h-2 w-2 rounded-full bg-amber-400/40" />
                 <div className="h-2 w-2 rounded-full bg-green-400/40" />
                 <div className="mx-auto text-[10px] text-slate-600 font-mono tracking-widest uppercase">Meeting Flow Control Surface</div>
              </div>
              {/* Fake UI Body */}
              <div className="flex-1 grid grid-cols-[200px_1fr] overflow-hidden">
                <div className="border-r border-white/5 p-4 space-y-4">
                  {[1,2,3,4].map(i => <div key={i} className="h-2 w-full rounded-full bg-white/5" />)}
                </div>
                <div className="p-8 grid grid-cols-2 gap-6">
                  <div className="rounded-2xl border border-white/5 bg-white/[0.02] p-6 space-y-4">
                    <div className="h-4 w-1/2 rounded-full bg-amber-400/20" />
                    <div className="space-y-2">
                       <div className="h-2 w-full rounded-full bg-white/5" />
                       <div className="h-2 w-3/4 rounded-full bg-white/5" />
                    </div>
                  </div>
                  <div className="rounded-2xl border border-white/5 bg-white/[0.02] p-6 flex items-center justify-center">
                    <Sparkles className="h-12 w-12 text-amber-400/20" />
                  </div>
                </div>
              </div>
            </div>
          </div>
        </motion.div>
      </section>

      {/* Trust & Stats */}
      <section className="border-y border-white/5 bg-slate-950/40 py-16">
        <div className="mx-auto max-w-7xl px-6 md:px-12 flex flex-wrap justify-center items-center gap-8 md:gap-16 opacity-50 grayscale hover:grayscale-0 transition-all">
          {trustItems.map((item, i) => (
            <span key={i} className="text-xs font-bold uppercase tracking-[0.3em] text-slate-400 whitespace-nowrap">
              {item}
            </span>
          ))}
        </div>
      </section>

      {/* Features Grid */}
      <section className="py-32 relative">
        <div className="mx-auto max-w-7xl px-6 md:px-12">
          <div className="flex flex-col md:flex-row md:items-end justify-between gap-8 mb-20">
            <div className="max-w-2xl">
              <h2 className="font-display text-4xl font-bold tracking-tight text-white md:text-6xl">
                The ecosystem built for <br />
                <span className="text-amber-300">perfect performance.</span>
              </h2>
            </div>
            <p className="max-w-md text-slate-400 text-lg leading-relaxed">
              We separated the administrative layer from the execution environment to give you the best of both worlds.
            </p>
          </div>

          <div className="grid gap-6 md:grid-cols-2 lg:grid-cols-3">
             <FeatureCard 
               icon={<Terminal className="h-6 w-6" />}
               title="Native Performance"
               description="Low-latency transcription and analysis performed natively on your machine."
             />
             <FeatureCard 
               icon={<Layers className="h-6 w-6" />}
               title="Multi-App Setup"
               description="Configure profiles for Zoom, Google Meet, and Microsoft Teams seamlessly."
             />
             <FeatureCard 
               icon={<Layout className="h-6 w-6" />}
               title="Web Dashboard"
               description="A premium account layer to manage context, history, and billing centralized."
             />
             {featureCards.map((f, i) => (
               <FeatureCard 
                 key={i}
                 icon={<History className="h-6 w-6" />}
                 title={f.title}
                 description={f.body}
               />
             ))}
          </div>
        </div>
      </section>

      {/* Visual Separator */}
      <div className="h-px w-full bg-gradient-to-r from-transparent via-white/10 to-transparent" />

      {/* Pricing Section */}
      <section id="pricing" className="py-32 scroll-mt-20">
        <div className="mx-auto max-w-7xl px-6 md:px-12">
          <div className="mb-24 text-center">
            <h2 className="font-display text-5xl font-bold tracking-tight text-white md:text-7xl">
              Accurate, Honest <br />
              <span className="text-amber-300">Plan Entry</span>
            </h2>
            <p className="mx-auto mt-8 max-w-2xl text-xl text-slate-400">
              No hidden fees. No over-selling. Just the intelligence you need.
            </p>
          </div>

          <div className="grid gap-8 lg:grid-cols-3 lg:items-center">
            {plans.map((plan, idx) => (
              <motion.div
                key={plan.id}
                initial={{ opacity: 0, y: 30 }}
                whileInView={{ opacity: 1, y: 0 }}
                viewport={{ once: true }}
                transition={{ delay: idx * 0.1 }}
                className={cn(
                  "relative flex flex-col p-10 rounded-[3rem] border transition-all duration-700",
                  plan.popular 
                    ? "border-amber-400/40 bg-white/[0.04] shadow-[0_0_60px_rgba(251,191,36,0.08)] lg:scale-105 z-10" 
                    : "border-white/5 bg-white/[0.01] hover:bg-white/[0.03] hover:border-white/10"
                )}
              >
                {plan.popular && (
                  <div className="absolute -top-5 left-1/2 -translate-x-1/2 rounded-full bg-gradient-to-r from-amber-400 to-amber-600 px-6 py-1.5 text-[11px] font-black uppercase tracking-[0.25em] text-slate-950 shadow-xl">
                    Recommended
                  </div>
                )}

                <div className="mb-10 flex items-center justify-between">
                  <div className="flex flex-col gap-2">
                    <span className="text-xs font-black uppercase tracking-[0.3em] text-slate-500">
                      {plan.name}
                    </span>
                    <div className="flex items-baseline gap-2">
                      <span className="text-5xl font-bold text-white tracking-tighter">{plan.id === 'unlimited' ? '$19.99' : plan.price}</span>
                      <span className="text-sm font-bold text-slate-500">/mo</span>
                    </div>
                  </div>
                  <div className="h-14 w-14 rounded-2xl bg-white/5 border border-white/5 flex items-center justify-center">
                    {plan.icon}
                  </div>
                </div>

                <p className="mb-10 text-base text-slate-400 leading-relaxed">
                  {plan.description}
                </p>

                <ul className="mb-12 flex-1 space-y-5">
                  {plan.features.map((feature, fIdx) => (
                    <li key={fIdx} className="flex items-start gap-4 text-sm text-slate-300 group">
                      <div className="mt-0.5 flex h-5 w-5 shrink-0 items-center justify-center rounded-full bg-amber-400/10 text-amber-400 group-hover:scale-110 transition-transform">
                        <Check className="h-3 w-3" />
                      </div>
                      <span className="group-hover:text-white transition-colors">{feature}</span>
                    </li>
                  ))}
                </ul>

                <Link
                  href={`/auth?next=/app/billing&plan=${plan.id}`}
                  className={cn(
                    "flex h-16 items-center justify-center rounded-3xl text-lg font-bold transition-all active:scale-95",
                    plan.popular
                      ? "bg-amber-400 text-slate-950 hover:bg-amber-300 shadow-[0_15px_30px_rgba(251,191,36,0.2)]"
                      : "bg-white/5 text-white hover:bg-white/10 border border-white/10"
                  )}
                >
                  Start with {plan.name}
                </Link>
              </motion.div>
            ))}
          </div>
        </div>
      </section>

      {/* Extended Context Section */}
      <section className="bg-slate-950/30 py-32 border-y border-white/5">
        <div className="mx-auto max-w-7xl px-6 md:px-12 grid lg:grid-cols-2 gap-20 items-center">
           <div>
              <h2 className="font-display text-4xl font-bold text-white mb-8 tracking-tight md:text-6xl">
                 Administrative brilliance, <br />
                 <span className="text-cyan-400">zero desktop bloat.</span>
              </h2>
              <div className="space-y-10">
                 <div className="flex gap-6">
                    <div className="h-14 w-14 shrink-0 rounded-2xl bg-cyan-400/5 border border-cyan-400/10 flex items-center justify-center text-cyan-400">
                       <Zap className="h-7 w-7" />
                    </div>
                    <div>
                       <h4 className="text-xl font-bold text-white mb-2">Supabase-Backed Profiling</h4>
                       <p className="text-slate-400 leading-relaxed">Your professional context is safely stored and synchronized across all your devices via our secure cloud layer.</p>
                    </div>
                 </div>
                 <div className="flex gap-6">
                    <div className="h-14 w-14 shrink-0 rounded-2xl bg-amber-400/5 border border-amber-400/10 flex items-center justify-center text-amber-400">
                       <ShieldCheck className="h-7 w-7" />
                    </div>
                    <div>
                       <h4 className="text-xl font-bold text-white mb-2">Stripe Managed Billing</h4>
                       <p className="text-slate-400 leading-relaxed">Change plans, update cards, or view invoices through the industry-standard Stripe Customer Portal with one click.</p>
                    </div>
                 </div>
              </div>
           </div>
           <div className="relative rounded-[3rem] border border-white/10 bg-[#0a0f18] p-10 shadow-halo">
              <div className="space-y-6">
                 {setupHighlights.slice(0, 3).map((item, i) => (
                    <div key={i} className="flex items-center gap-4 p-5 rounded-2xl border border-white/5 bg-white/[0.02] hover:bg-white/[0.04] transition-colors">
                       <div className="h-10 w-10 rounded-xl bg-amber-400/10 flex items-center justify-center text-amber-400 font-bold">
                          {i+1}
                       </div>
                       <span className="text-slate-200 font-medium">{item}</span>
                    </div>
                 ))}
              </div>
           </div>
        </div>
      </section>

      {/* FAQ */}
      <section className="py-32">
        <div className="mx-auto max-w-4xl px-6 text-center mb-16">
           <h2 className="font-display text-4xl font-bold text-white mb-4 tracking-tight">Frequently Asked Questions</h2>
           <p className="text-slate-400">Everything you need to know about Meeting Flow's billing and feature set.</p>
        </div>
        <div className="mx-auto max-w-3xl px-6 grid gap-4">
          {pricingFaq.map((item, i) => (
            <details key={i} className="group rounded-3xl border border-white/5 bg-white/[0.02] p-6 transition-all hover:bg-white/[0.04] [&_summary::-webkit-details-marker]:hidden">
              <summary className="flex cursor-pointer items-center justify-between gap-4 font-bold text-white">
                <span className="text-lg">{item.question}</span>
                <ChevronRight className="h-5 w-5 text-slate-500 transition-transform group-open:rotate-90" />
              </summary>
              <p className="mt-4 text-slate-400 leading-relaxed">
                {item.answer}
              </p>
            </details>
          ))}
        </div>
      </section>

      {/* Footer */}
      <footer className="border-t border-white/5 bg-slate-950/60 py-20">
        <div className="mx-auto max-w-7xl px-6 md:px-12 flex flex-col md:flex-row justify-between items-start gap-12">
          <div className="space-y-6">
            <Link href="/" className="flex items-center gap-2 font-display text-2xl font-bold text-white">
              <div className="h-8 w-8 rounded-lg bg-gradient-to-br from-amber-400 to-amber-600 flex items-center justify-center shadow-lg">
                <span className="text-graphite text-base font-black">M</span>
              </div>
              Meeting Flow
            </Link>
            <p className="max-w-xs text-slate-500 text-sm leading-relaxed">
              Premium intelligence for professionals who refuse to leave any conversation to chance.
            </p>
          </div>
          
          <div className="grid grid-cols-2 sm:grid-cols-3 gap-16 md:gap-24">
             <div className="space-y-4">
                <p className="text-xs font-black uppercase tracking-[0.2em] text-white">Product</p>
                <ul className="space-y-2 text-sm text-slate-500">
                   <li><Link href="/app" className="hover:text-amber-400 transition-colors">Dashboard</Link></li>
                   <li><Link href="/pricing" className="hover:text-amber-400 transition-colors">Pricing</Link></li>
                   <li><Link href={appConfig.downloads.mac} className="hover:text-amber-400 transition-colors">Download</Link></li>
                </ul>
             </div>
             <div className="space-y-4">
                <p className="text-xs font-black uppercase tracking-[0.2em] text-white">Legal</p>
                <ul className="space-y-2 text-sm text-slate-500">
                   <li><Link href="/terms" className="hover:text-amber-400 transition-colors">Terms</Link></li>
                   <li><Link href="/privacy" className="hover:text-amber-400 transition-colors">Privacy</Link></li>
                </ul>
             </div>
          </div>
        </div>
        <div className="mx-auto max-w-7xl px-6 md:px-12 mt-20 pt-8 border-t border-white/5 flex flex-col sm:flex-row justify-between items-center gap-4">
           <p className="text-xs text-slate-600">© 2026 Meeting Flow. All rights reserved. Designed for Excellence.</p>
           <div className="flex gap-4">
             <div className="h-8 w-8 rounded-full bg-white/5 border border-white/5 flex items-center justify-center text-slate-500 hover:text-white transition-colors cursor-pointer">
               <Globe className="h-4 w-4" />
             </div>
           </div>
        </div>
      </footer>
    </div>
  );
}

function FeatureCard({ icon, title, description }: { icon: React.ReactNode, title: string, description: string }) {
  return (
    <motion.div 
      whileHover={{ y: -5 }}
      className="group p-8 rounded-[2.5rem] border border-white/5 bg-white/[0.02] hover:bg-white/[0.04] hover:border-white/10 transition-all duration-300 shadow-panel"
    >
      <div className="mb-6 flex h-14 w-14 items-center justify-center rounded-2xl border border-white/5 bg-white/5 text-amber-400 group-hover:bg-amber-400/10 group-hover:border-amber-400/20 transition-all">
        {icon}
      </div>
      <h3 className="mb-3 text-xl font-bold text-white tracking-tight">{title}</h3>
      <p className="text-slate-400 leading-relaxed text-sm">
        {description}
      </p>
    </motion.div>
  );
}
