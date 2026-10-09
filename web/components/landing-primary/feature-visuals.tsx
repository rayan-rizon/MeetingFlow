/**
 * The product vignettes drawn on the landing page. Each one is a small,
 * static replica of a real screen in the app, kept separate from the section
 * layouts so the feature story and the grid can place them independently.
 */

import {
  Check,
  CheckCircle2,
  Lightbulb,
  Mic,
  Radio,
  Settings,
  Sparkles,
  Wifi,
  X,
} from "lucide-react";
import { ThinkingOrb } from "@/components/ui/landing-effects";

/* ────────────────────────────────────────────────────────────────────────────
   Card 2 Visual: Hybrid Speech-to-Text (Live Scrolling Teleprompter Stream)
   ──────────────────────────────────────────────────────────────────────────── */

export function HybridSTTVisual() {
  const turns = [
    {
      time: "00:12",
      speaker: "Speaker",
      text: "Can you walk me through a time you led a cross-functional team?",
      active: false,
    },
    {
      time: "00:15",
      speaker: "You",
      text: "Sure. I led our Q2 product launch from planning to execution...",
      active: true,
    },
    {
      time: "00:19",
      speaker: "Speaker",
      text: "We aligned engineering, design, and marketing with zero downtime.",
      active: false,
    },
    {
      time: "00:23",
      speaker: "Speaker",
      text: "What was the largest architectural bottleneck you resolved?",
      active: false,
    },
    {
      time: "00:27",
      speaker: "You",
      text: "We sharded Redis clusters to handle 25,000 requests per second.",
      active: true,
    },
  ];

  return (
    <div className="flex flex-col justify-between min-h-[225px] h-full rounded-2xl border border-white/[0.06] bg-[#000000] p-4 shadow-[inset_0_1px_0_rgba(255,255,255,0.04),inset_0_2px_8px_rgba(0,0,0,0.8)]">
      {/* Auto-scrolling transcript feed with top & bottom fade mask */}
      <div className="relative h-[126px] overflow-hidden [mask-image:linear-gradient(to_bottom,transparent_0%,black_15%,black_85%,transparent_100%)]">
        <div className="animate-transcript-scroll space-y-2.5">
          {/* Double mapped array for seamless continuous infinite scroll */}
          {[...turns, ...turns].map((turn, i) => (
            <div key={i} className="flex items-start gap-2.5 text-[11px] leading-snug">
              <span
                className={`font-mono shrink-0 text-[10px] pt-0.5 ${
                  turn.active ? "text-brand-300 font-bold" : "text-ink-tertiary"
                }`}
              >
                {turn.time}
              </span>
              <div className="min-w-0 flex-1">
                <span
                  className={`font-semibold mr-1.5 text-[10px] ${
                    turn.active ? "text-emerald-400" : "text-blue-400"
                  }`}
                >
                  {turn.speaker}:
                </span>
                <span
                  className={
                    turn.active
                      ? "text-white font-medium"
                      : "text-ink-secondary"
                  }
                >
                  {turn.text}
                </span>
              </div>
            </div>
          ))}
        </div>
      </div>

      {/* Cloud AI Refinement Status Bar (Compact, perfectly fitting) */}
      <div className="mt-2.5 rounded-lg border border-blue-500/25 bg-blue-500/[0.06] px-2.5 py-1.5">
        <div className="flex items-center justify-between gap-1.5 whitespace-nowrap text-[10px]">
          <span className="flex items-center gap-1.5 font-medium text-blue-200 truncate">
            <ThinkingOrb state="searching" size={20} theme="dark" />
            Cloud AI Refinement
          </span>
          <span className="font-mono text-[9px] font-bold text-cyan-400 shrink-0">
            99.8% acc
          </span>
        </div>
        {/* Animated Progress Bar */}
        <div className="mt-1.5 h-1 w-full overflow-hidden rounded-full bg-blue-950/80">
          <div className="h-full w-full origin-left rounded-full bg-gradient-to-r from-blue-500 to-cyan-400 shadow-[0_0_8px_rgba(59,130,246,0.8)] animate-progress-shimmer" />
        </div>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Card 3 Visual: Real-Time AI Responses (Live Meeting App Cockpit)
   ──────────────────────────────────────────────────────────────────────────── */

export function RealTimeCoachingVisual() {
  return (
    <div className="flex flex-col justify-between h-full overflow-hidden rounded-2xl border border-white/[0.08] bg-[#000000] shadow-[0_4px_20px_rgba(0,0,0,0.35),inset_0_1px_0_0_rgba(255,255,255,0.025)]">
      {/* Top Application Window Bar */}
      <div className="flex flex-wrap items-center justify-between gap-2 border-b border-white/[0.08] bg-white/[0.02] px-3.5 py-2 text-[11px]">
        <div className="flex items-center gap-2">
          {/* App Icon */}
          <div className="flex size-4 items-center justify-center rounded-full bg-[#ef4444] text-white">
            <Radio className="size-2.5" />
          </div>
          {/* Stop Meeting Pill */}
          <span className="inline-flex items-center gap-1 rounded-full bg-[#ef4444] px-2.5 py-0.5 text-[10px] font-bold text-white shadow-sm">
            <span className="size-1.5 rounded-full bg-white animate-ping" />
            Stop Meeting
          </span>
          <span className="font-mono text-white font-medium text-[10.5px]">02:42</span>
          <span className="text-ink-tertiary hover:text-white cursor-pointer text-[10.5px]">+ New Session</span>
          <span className="text-ink-tertiary hover:text-white cursor-pointer text-[10.5px] hidden sm:inline">Hide Transcript</span>
        </div>
        <div className="flex items-center gap-2 text-ink-tertiary">
          <span className="flex items-center gap-1 hover:text-white cursor-pointer text-[10.5px]">
            Default Profile ▾
            <Settings className="size-3" />
          </span>
        </div>
      </div>

      {/* 2-Column Stage */}
      <div className="grid grid-cols-1 gap-3 p-3.5 md:grid-cols-2 flex-1">
        {/* Left Column: Meeting Transcript */}
        <div className="flex flex-col justify-between space-y-2">
          <div className="flex items-center gap-1.5 text-[10.5px] text-emerald-400 font-mono">
            <span className="size-1.5 rounded-full bg-emerald-400 animate-pulse" />
            Listening to meeting
          </div>

          <div className="rounded-xl border border-white/[0.08] bg-white/[0.025] p-2.5 text-[11px]">
            <div className="flex items-center justify-between pb-1 text-[9.5px] text-ink-tertiary">
              <span>2m ago</span>
              <span className="font-semibold text-emerald-400 flex items-center gap-1">
                You <Mic className="size-2.5" />
              </span>
            </div>
            <p className="text-white font-medium">Hi, can you hear me properly?</p>
          </div>

          <div className="rounded-xl border border-white/[0.08] bg-white/[0.025] p-2.5 text-[11px]">
            <div className="flex items-center justify-between pb-1 text-[9.5px] text-ink-tertiary">
              <span className="flex items-center gap-1 text-blue-400 font-medium">
                <Mic className="size-2.5" />
                Speaker
              </span>
            </div>
            <p className="text-ink-secondary leading-relaxed">
              What drew you to this product role, and how do you approach owning a feature from ideation through launch?
            </p>
          </div>
        </div>

        {/* Right Column: AI Response HUD */}
        <div className="relative flex flex-col justify-between rounded-xl border border-white/[0.08] bg-[#08080a] p-3 shadow-[0_4px_16px_rgba(0,0,0,0.3),inset_0_1px_0_0_rgba(255,255,255,0.025)] backdrop-blur-xl h-full">
          <div className="pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-transparent via-white/[0.08] to-transparent" />
          <div>
            <div className="flex items-center gap-1.5 font-display text-[11.5px] font-bold tracking-wider text-brand-300">
              <ThinkingOrb state="composing" size={20} theme="dark" />
              AI RESPONSE
            </div>
            <p className="mt-2 text-[11px] leading-[1.65] text-ink font-medium">
              I&rsquo;m looking for a role where I can own the product lifecycle from ideation through launch and iteration, and this opportunity aligns perfectly with that ambition. The chance to deeply understand customer needs and translate them into impactful solutions is what drives me.
            </p>
          </div>

          {/* Action Chips */}
          <div className="mt-3 flex flex-wrap items-center gap-1.5">
            <span className="inline-flex cursor-pointer items-center gap-1 rounded-md border border-white/[0.08] bg-white/[0.03] px-2 py-1 text-[9.5px] font-medium text-ink-secondary transition-all hover:bg-white/[0.06] hover:border-white/[0.08] hover:text-white">
              <Sparkles className="size-2.5 text-brand-300" />
              Elaborate
            </span>
            <span className="inline-flex cursor-pointer items-center gap-1 rounded-md border border-white/[0.08] bg-white/[0.03] px-2 py-1 text-[9.5px] font-medium text-ink-secondary transition-all hover:bg-white/[0.06] hover:border-white/[0.08] hover:text-white">
              <Lightbulb className="size-2.5 text-blue-400" />
              Give Example
            </span>
            <span className="inline-flex cursor-pointer items-center gap-1 rounded-md border border-white/[0.08] bg-white/[0.03] px-2 py-1 text-[9.5px] font-medium text-ink-secondary transition-all hover:bg-white/[0.06] hover:border-white/[0.08] hover:text-white">
              ➔ Next Point
            </span>
          </div>
        </div>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Card 4 Visual: Invisible Overlay
   ──────────────────────────────────────────────────────────────────────────── */

export function InvisibleOverlayVisual() {
  return (
    <div className="flex flex-col justify-between h-full rounded-2xl border border-white/[0.05] bg-[#000000] p-3.5 shadow-[inset_0_1px_0_rgba(255,255,255,0.025),inset_0_2px_8px_rgba(0,0,0,0.8)]">
      {/* Floating Mini Response HUD */}
      <div className="relative rounded-xl border border-white/[0.08] bg-[#08080a] p-3 shadow-[0_8px_24px_rgba(0,0,0,0.8)]">
        <div className="flex items-center justify-between pb-1.5 border-b border-white/[0.08]">
          <span className="flex items-center gap-1.5 font-display text-[11px] font-bold text-white">
            <Sparkles className="size-3 text-brand-400" />
            AI Response
          </span>
          <X className="size-3 text-ink-tertiary cursor-pointer hover:text-white" />
        </div>
        <div className="mt-2.5 space-y-1.5">
          <div className="h-2 w-3/4 rounded-full bg-white/10 animate-pulse" />
          <div className="h-2 w-1/2 rounded-full bg-white/10 animate-pulse" />
        </div>
      </div>

      {/* Hotkey Trigger Tiles */}
      <div className="mt-3 grid grid-cols-2 gap-2">
        <div className="rounded-xl border border-white/[0.08] bg-[#08080a] p-2.5 text-center transition-all hover:border-white/[0.08] hover:bg-white/[0.04]">
          <span className="font-mono text-[13px] font-bold text-white">⌥ Space</span>
          <span className="block font-mono text-[9.5px] text-ink-tertiary mt-0.5">Show / Hide</span>
        </div>
        <div className="rounded-xl border border-white/[0.08] bg-[#08080a] p-2.5 text-center transition-all hover:border-white/[0.08] hover:bg-white/[0.04]">
          <span className="font-mono text-[13px] font-bold text-white">⌘ N</span>
          <span className="block font-mono text-[9.5px] text-ink-tertiary mt-0.5">New Session</span>
        </div>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Post-call report — the same Acme renewal call as the How it works story
   ──────────────────────────────────────────────────────────────────────────── */

const REPORT_STATS = [
  { label: "Duration", value: "32m" },
  { label: "Questions", value: "7" },
  { label: "Pace", value: "142", unit: "wpm" },
];

const REPORT_ACTIONS = [
  { text: "Send revised pricing to Sarah", done: true },
  { text: "Book the security review", done: false },
  { text: "Share the onboarding case study", done: false },
];

export function SessionReportsVisual() {
  return (
    <div className="w-full rounded-2xl border border-white/[0.08] bg-[#0c0c0f] p-4 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.05)] sm:p-5">
      {/* Header */}
      <div className="flex items-start justify-between gap-3">
        <div>
          <p className="text-[15px] font-semibold text-ink">Acme renewal call</p>
          <p className="mt-0.5 text-[12px] text-ink-tertiary">Today · 11:28 AM · Zoom</p>
        </div>
        <span className="inline-flex shrink-0 items-center gap-1.5 rounded-full bg-ok/10 px-2.5 py-1 text-[11px] font-semibold text-ok">
          <CheckCircle2 className="size-3" />
          Summary ready
        </span>
      </div>

      {/* Key numbers */}
      <div className="mt-4 grid grid-cols-3 gap-2">
        {REPORT_STATS.map((stat) => (
          <div
            key={stat.label}
            className="rounded-xl border border-white/[0.06] bg-white/[0.025] px-3 py-2.5"
          >
            <p className="text-[11px] text-ink-tertiary">{stat.label}</p>
            <p className="mt-0.5 font-display text-[20px] font-bold text-ink tabular">
              {stat.value}
              {stat.unit ? (
                <span className="ml-1 text-[11px] font-medium text-ink-tertiary">{stat.unit}</span>
              ) : null}
            </p>
          </div>
        ))}
      </div>

      {/* Talk time */}
      <div className="mt-4">
        <div className="flex items-center justify-between text-[12px]">
          <span className="font-medium text-ink">Talk time</span>
          <span className="text-ink-secondary">
            <span className="text-brand-300">You 42%</span>
            <span className="mx-1.5 text-white/20">·</span>
            <span className="text-sky-400">Others 58%</span>
          </span>
        </div>
        <div className="mt-2 flex h-2 gap-0.5 overflow-hidden rounded-full">
          <div className="h-full w-[42%] rounded-l-full bg-brand-400" />
          <div className="h-full flex-1 rounded-r-full bg-sky-500/70" />
        </div>
      </div>

      {/* Action items */}
      <div className="mt-4 border-t border-white/[0.06] pt-3.5">
        <p className="text-[12px] font-medium text-ink">Action items</p>
        <ul className="mt-2 space-y-1.5">
          {REPORT_ACTIONS.map((item) => (
            <li key={item.text} className="flex items-center gap-2.5 text-[12.5px]">
              <span
                className={`flex size-4 shrink-0 items-center justify-center rounded-[5px] border ${
                  item.done
                    ? "border-brand-400 bg-brand-400 text-white"
                    : "border-white/20"
                }`}
              >
                {item.done ? <Check className="size-2.5" strokeWidth={3} /> : null}
              </span>
              <span className={item.done ? "text-ink-tertiary line-through" : "text-ink-secondary"}>
                {item.text}
              </span>
            </li>
          ))}
        </ul>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Supporting capabilities
   ──────────────────────────────────────────────────────────────────────────── */

/** Reads what's on screen: a shared slide, its question picked up as context. */
export function ScreenContextVisual() {
  const bars = ["h-[38%]", "h-[55%]", "h-[47%]", "h-[72%]"];
  return (
    <div className="relative w-full max-w-[290px]">
      <div className="overflow-hidden rounded-2xl border border-white/[0.08] bg-[#0e0e11] shadow-[0_18px_40px_-16px_rgba(0,0,0,0.95)]">
        <div className="flex items-center justify-between border-b border-white/[0.06] px-3.5 py-2">
          <span className="text-[12px] font-semibold text-ink">Q3 pipeline review</span>
          <span className="text-[10.5px] text-ink-tertiary">Slide 4 of 12</span>
        </div>
        <div className="relative flex h-[86px] items-end gap-2.5 px-4 pb-3 pt-2">
          {bars.map((h, i) => (
            <span
              key={i}
              className={`flex-1 rounded-t-md ${h} ${i === 3 ? "bg-brand-400/70" : "bg-white/[0.1]"}`}
            />
          ))}
          {/* Scan line passing over the slide */}
          <span className="animate-scan-sweep pointer-events-none absolute inset-y-0 left-0 w-1/3 -skew-x-12 bg-gradient-to-r from-transparent via-brand-400/15 to-transparent motion-reduce:hidden" />
        </div>
      </div>
      <div className="-mt-3 ml-auto mr-2 w-fit rounded-full border border-brand-400/30 bg-[#140c07] px-3 py-1.5 text-[11.5px] font-medium text-brand-200 shadow-[0_8px_24px_-10px_rgba(255,85,0,0.6)]">
        <Sparkles className="mr-1 inline size-3 -translate-y-px text-brand-300" />
        Slide added to the answer&rsquo;s context
      </div>
    </div>
  );
}

/** The answer mirrored on a phone propped beside the laptop. */
export function CompanionVisual() {
  return (
    <div className="flex items-center gap-4">
      <div className="w-[150px] rounded-[26px] border-[3px] border-[#26262b] bg-black p-2.5 shadow-[0_20px_40px_-14px_rgba(0,0,0,0.95)]">
        <div className="mx-auto mb-2.5 h-1.5 w-12 rounded-full bg-white/15" />
        <p className="flex items-center gap-1 text-[10px] font-semibold text-brand-300">
          <Sparkles className="size-2.5" />
          Suggested answer
        </p>
        <p className="mt-1.5 text-[11.5px] leading-snug text-ink">
          Point to the three seats added at no cost &mdash; it&rsquo;s 12% lower per seat.
        </p>
        <div className="mt-3 flex items-center justify-center gap-1 rounded-full bg-ok/10 py-1 text-[9.5px] font-semibold text-ok">
          <span className="size-1 animate-pulse rounded-full bg-ok" />
          Synced
        </div>
      </div>
      <div className="flex flex-col items-center gap-1.5 text-ink-tertiary">
        <Wifi className="size-5 text-sky-400" />
        <span className="text-[10.5px] font-medium">Same Wi&#8209;Fi</span>
      </div>
    </div>
  );
}

/** What happens to each kind of data, in plain words. */
export function PrivacyVisual() {
  const rows = [
    { label: "Call audio", value: "Never stored" },
    { label: "Transcription", value: "On-device option" },
    { label: "Your profiles", value: "Encrypted on device" },
    { label: "Failed answers", value: "Credits refunded" },
  ];
  return (
    <div className="w-full max-w-[290px] divide-y divide-white/[0.06] rounded-2xl border border-white/[0.08] bg-[#0e0e11] px-3.5 shadow-[0_18px_40px_-16px_rgba(0,0,0,0.95)]">
      {rows.map((row) => (
        <div key={row.label} className="flex items-center justify-between py-2.5 text-[12.5px]">
          <span className="text-ink-secondary">{row.label}</span>
          <span className="flex items-center gap-1.5 font-medium text-ink">
            <CheckCircle2 className="size-3.5 text-ok" />
            {row.value}
          </span>
        </div>
      ))}
    </div>
  );
}
