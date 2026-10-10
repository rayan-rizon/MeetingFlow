"use client";

import { useState } from "react";
import { AlignLeft, ArrowRight, AudioLines, Check, Lightbulb, Sparkles } from "lucide-react";

const DETAILS = [
  { label: "Elaborate", icon: AlignLeft, text: "We executed an active-active PostgreSQL replica switchover during off-peak hours with dual writes. Peak query latency dropped by 38% while zero client transactions were lost." },
  { label: "Architecture", icon: Lightbulb, text: "Active-active PostgreSQL replicas, an off-peak switchover, and dual writes kept client transactions intact." },
  { label: "Key metrics", icon: ArrowRight, text: "Reconciliation: four days → six hours. Uptime since cutover: 99.97%. Peak query latency: down 38%." },
];

export function HeroAppReplicaClient() {
  const [active, setActive] = useState<number | null>(null);

  return (
    <div data-hero-preview className="relative mx-auto mt-10 max-w-[1040px] sm:mt-14">
      <div className="overflow-hidden rounded-2xl border border-white/10 bg-[#09090b] shadow-[0_24px_60px_-24px_rgba(0,0,0,0.8)] sm:rounded-3xl">
        <div className="flex items-center justify-between gap-3 border-b border-white/[0.07] px-4 py-3 sm:px-6 sm:py-4">
          <div className="flex min-w-0 items-center gap-2.5">
            <AudioLines className="size-5 shrink-0 text-brand-400" aria-hidden="true" />
            <span className="text-sm font-semibold text-white">Meeting Flow</span>
            <span className="hidden text-xs text-ink-secondary sm:inline">Live session</span>
          </div>
          <span className="inline-flex shrink-0 items-center gap-1.5 text-xs text-ink-secondary"><span className="size-1.5 rounded-full bg-emerald-400" />Listening</span>
        </div>

        <div className="grid sm:grid-cols-[minmax(0,0.85fr)_minmax(0,1.15fr)]">
          <div className="min-w-0 border-b border-white/[0.07] p-4 sm:border-r sm:border-b-0 sm:p-6">
            <div className="mb-4 flex items-center justify-between text-xs text-ink-secondary"><span>Live transcript</span><span>13s ago</span></div>
            <p className="hidden border-b border-white/[0.07] pb-5 text-sm leading-relaxed text-ink-secondary sm:block">Before we discuss architecture — how does this scale compare to your previous workload?</p>
            <div className="sm:mt-5">
              <p className="mb-2 text-xs font-medium text-info">Interviewer</p>
              <p className="text-[15px] leading-relaxed text-white">And what did last quarter’s database migration actually cost in terms of downtime?</p>
            </div>
            <div className="mt-5 hidden items-center gap-2 text-xs text-ink-secondary sm:flex"><AudioLines className="size-4 text-brand-400" />Transcribing in real time</div>
          </div>

          <div className="min-w-0 p-4 sm:p-6">
            <div className="mb-4 flex items-center justify-between gap-3">
              <span className="flex items-center gap-2 text-sm font-semibold text-white"><Sparkles className="size-4 text-brand-400" />AI Copilot</span>
              <span className="text-xs text-ink-secondary">Suggested answer</span>
            </div>
            <p className="text-[15px] leading-[1.7] text-ink-secondary">Migration ran <strong className="font-semibold text-white">three weeks over</strong> on a fixed-fee contract, so billing was unchanged. It cut reconciliation from <strong className="font-semibold text-brand-300">four days to six hours</strong> and has maintained <strong className="font-semibold text-emerald-400">99.97% uptime</strong> since cutover.</p>
            <div className="mt-5 flex flex-wrap gap-2">
              {DETAILS.map(({ label, icon: Icon }, i) => (
                <button key={label} type="button" aria-pressed={active === i} onClick={() => setActive(active === i ? null : i)} className={`inline-flex min-h-11 items-center gap-1.5 rounded-lg border px-3 text-xs font-medium transition-colors ${active === i ? "border-brand-400/40 bg-brand-400/10 text-brand-300" : "border-white/10 text-ink-secondary hover:bg-white/5 hover:text-white"}`}>
                  <Icon className="size-3.5" aria-hidden="true" />{label}
                </button>
              ))}
            </div>
            {active !== null && <p aria-live="polite" className="mt-4 border-t border-white/10 pt-4 text-sm leading-relaxed text-ink-secondary">{DETAILS[active].text}</p>}
          </div>
        </div>
        <div className="flex flex-wrap items-center justify-between gap-x-4 gap-y-2 border-t border-white/[0.07] px-4 py-3 text-xs text-ink-secondary sm:px-6">
          <span className="inline-flex items-center gap-1.5"><Check className="size-3.5 text-emerald-400" />Hidden from screen share</span>
          <span>Illustrative session</span>
        </div>
      </div>
    </div>
  );
}
