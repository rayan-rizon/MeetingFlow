"use client";

import Image from "next/image";
import {
  ArrowRight,
  AudioLines,
  BarChart3,
  CheckCircle2,
  Clock,
  EyeOff,
  Gauge,
  HelpCircle,
  Layers,
  Lightbulb,
  Mic,
  Radio,
  Settings,
  ShieldCheck,
  Sliders,
  Smartphone,
  Sparkles,
  Volume2,
  Wifi,
  X,
} from "lucide-react";
import { ThinkingOrb } from "thinking-orbs";
import { SectionBadge } from "./SectionBadge";

/* ────────────────────────────────────────────────────────────────────────────
   Platform Brand SVGs (Circular Backgrounds)
   ──────────────────────────────────────────────────────────────────────────── */

function ZoomLogo({ className = "size-5" }: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" className={className} fill="none">
      <circle cx="12" cy="12" r="12" fill="#2D8CFF" />
      <path
        d="M6 8.5A1.5 1.5 0 0 1 7.5 7h5A1.5 1.5 0 0 1 14 8.5v7a1.5 1.5 0 0 1-1.5 1.5h-5A1.5 1.5 0 0 1 6 15.5v-7z"
        fill="white"
      />
      <path
        d="M14 10.8l3.2-2a.4.4 0 0 1 .6.35v5.7a.4.4 0 0 1-.6.35L14 13.2v-2.4z"
        fill="white"
      />
    </svg>
  );
}

function GoogleMeetLogo({ className = "size-5" }: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" className={className} fill="none">
      <circle cx="12" cy="12" r="12" fill="#08080a" />
      <path d="M13.5 12l4-3v6l-4-3z" fill="#00832d" />
      <path d="M6.5 8A1.5 1.5 0 0 1 8 6.5h4.5v11H8A1.5 1.5 0 0 1 6.5 16V8z" fill="#0066da" />
      <path d="M12.5 6.5h1.2a1.5 1.5 0 0 1 1.5 1.5v2.2h-2.7V6.5z" fill="#e53935" />
      <path d="M12.5 13.8h2.7v2.2a1.5 1.5 0 0 1-1.5 1.5h-1.2v-3.7z" fill="#ffb700" />
    </svg>
  );
}

function TeamsLogo({ className = "size-5" }: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" className={className} fill="none">
      <circle cx="12" cy="12" r="12" fill="#08080a" />
      <path d="M14.5 8.5h2.8a1.2 1.2 0 0 1 1.2 1.2v4.6a1.2 1.2 0 0 1-1.2 1.2h-2.8V8.5z" fill="#5059C9" />
      <circle cx="15.8" cy="6.2" r="1.3" fill="#5059C9" />
      <path d="M5.5 9A1.5 1.5 0 0 1 7 7.5h5.5A1.5 1.5 0 0 1 14 9v6a1.5 1.5 0 0 1-1.5 1.5H7A1.5 1.5 0 0 1 5.5 15V9z" fill="#7B83EB" />
      <circle cx="9.5" cy="5.5" r="1.8" fill="#7B83EB" />
      <path d="M8.2 10.5h2.6v1H9.8v4h-1v-4H8.2v-1z" fill="#fff" />
    </svg>
  );
}

function SlackLogo({ className = "size-5" }: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" className={className} fill="none">
      <circle cx="12" cy="12" r="12" fill="#08080a" />
      <path d="M7 10.8a1.1 1.1 0 0 1-1.1-1.1V7.2a1.1 1.1 0 1 1 2.2 0v2.5A1.1 1.1 0 0 1 7 10.8z" fill="#E01E5A" />
      <path d="M10.8 7a1.1 1.1 0 0 1 1.1-1.1h2.5a1.1 1.1 0 1 1 0 2.2h-2.5A1.1 1.1 0 0 1 10.8 7z" fill="#36C5F0" />
      <path d="M17 13.2a1.1 1.1 0 0 1 1.1 1.1v2.5a1.1 1.1 0 1 1-2.2 0v-2.5a1.1 1.1 0 0 1 1.1-1.1z" fill="#2EB67D" />
      <path d="M13.2 17a1.1 1.1 0 0 1-1.1 1.1H9.6a1.1 1.1 0 1 1 0-2.2h2.5a1.1 1.1 0 0 1 1.1 1.1z" fill="#ECB22E" />
    </svg>
  );
}

function DiscordLogo({ className = "size-5" }: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" className={className} fill="none">
      <circle cx="12" cy="12" r="12" fill="#5865F2" />
      <path
        d="M17.2 7.5a12 12 0 0 0-2.8-.8 8.5 8.5 0 0 0-.4.9 11 11 0 0 0-3.8 0 8.5 8.5 0 0 0-.4-.9 12 12 0 0 0-2.8.8C5.2 10.6 4.8 13.5 5 16.5a12.2 12.2 0 0 0 3.7 1.9c.3-.4.6-.9.8-1.3a7.8 7.8 0 0 1-1.2-.6c.1-.1.2-.2.3-.2a8.7 8.7 0 0 0 7.4 0c.1.1.2.2.3.2-.4.2-.8.4-1.2.6.2.4.5.9.8 1.3a12.2 12.2 0 0 0 3.7-1.9c.3-3.3-.5-6.2-1.8-9zM9.8 14.5c-.7 0-1.3-.6-1.3-1.4s.6-1.4 1.3-1.4c.7 0 1.3.6 1.3 1.4s-.6 1.4-1.3 1.4zm4.4 0c-.7 0-1.3-.6-1.3-1.4s.6-1.4 1.3-1.4c.7 0 1.3.6 1.3 1.4s-.6 1.4-1.3 1.4z"
        fill="white"
      />
    </svg>
  );
}

function WebexLogo({ className = "size-5" }: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" className={className} fill="none">
      <circle cx="12" cy="12" r="12" fill="#002B49" />
      <circle cx="12" cy="12" r="5.5" stroke="#00BCD4" strokeWidth="2.2" />
      <circle cx="12" cy="12" r="2" fill="#00BCD4" />
    </svg>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Card 1 Visual: Meeting Flow in Center + Orbiting Circular Platform Badges
   ──────────────────────────────────────────────────────────────────────────── */

function OrbitingPlatformsVisual() {
  const platforms = [
    { name: "Zoom", Logo: ZoomLogo, angle: 0 },
    { name: "Google Meet", Logo: GoogleMeetLogo, angle: 60 },
    { name: "Teams", Logo: TeamsLogo, angle: 120 },
    { name: "Slack", Logo: SlackLogo, angle: 180 },
    { name: "Discord", Logo: DiscordLogo, angle: 240 },
    { name: "Webex", Logo: WebexLogo, angle: 300 },
  ];

  const radius = 78; // Increased orbit radius for generous height

  return (
    <div className="relative flex min-h-[225px] w-full items-center justify-center overflow-hidden rounded-2xl border border-white/[0.05] bg-[#000000] p-6 shadow-[inset_0_1px_0_rgba(255,255,255,0.025),inset_0_2px_8px_rgba(0,0,0,0.8)]">
      {/* Concentric Circular Dashed Radar Rings */}
      <div className="pointer-events-none absolute size-[156px] rounded-full border border-dashed border-white/[0.08] animate-pulse" />
      <div className="pointer-events-none absolute size-[196px] rounded-full border border-dashed border-white/[0.05]" />

      {/* Central Meeting Flow Logo Medallion (Circular Disc) */}
      <div className="relative z-10 flex size-14 items-center justify-center rounded-full border border-zinc-800 bg-gradient-to-b from-[#18181b] to-[#09090b] p-2 shadow-[0_4px_16px_rgba(0,0,0,0.4)]">
        <Image
          src="/logo.svg"
          alt="Meeting Flow Logo"
          width={40}
          height={40}
          unoptimized
          className="size-8.5 rounded-full object-contain"
        />
        {/* Subtle circular breathing glow */}
        <span className="pointer-events-none absolute inset-0 -z-10 rounded-full bg-brand-400/25 blur-lg animate-pulse" />
      </div>

      {/* Orbiting Rotating Container */}
      <div className="pointer-events-none absolute size-[156px] animate-orbit">
        {platforms.map(({ name, Logo, angle }) => {
          const rad = (angle * Math.PI) / 180;
          const x = Number((radius + Math.cos(rad) * radius).toFixed(2));
          const y = Number((radius + Math.sin(rad) * radius).toFixed(2));

          return (
            <div
              key={name}
              className="absolute flex size-9 -translate-x-1/2 -translate-y-1/2 items-center justify-center rounded-full border border-white/[0.06] bg-[#08080a] shadow-md transition-transform"
              style={{
                left: `${x}px`,
                top: `${y}px`,
              }}
            >
              {/* Counter-rotate icon so it stays upright */}
              <div className="animate-orbit-reverse flex items-center justify-center">
                <Logo className="size-5" />
              </div>
            </div>
          );
        })}
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Card 2 Visual: Hybrid Speech-to-Text (Live Scrolling Teleprompter Stream)
   ──────────────────────────────────────────────────────────────────────────── */

function HybridSTTVisual() {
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

function RealTimeCoachingVisual() {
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

function InvisibleOverlayVisual() {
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
   Card 5 Visual: Response Actions (Compact Action Chips)
   ──────────────────────────────────────────────────────────────────────────── */

function ResponseActionsVisual() {
  return (
    <div className="flex flex-col justify-center gap-2 rounded-2xl border border-white/[0.05] bg-[#000000] p-3 shadow-[inset_0_1px_0_rgba(255,255,255,0.025),inset_0_2px_8px_rgba(0,0,0,0.8)]">
      <div className="grid grid-cols-2 gap-2">
        <button
          type="button"
          className="inline-flex cursor-pointer items-center justify-center gap-1.5 rounded-lg border border-white/[0.08] bg-[#08080a] px-2.5 py-2 text-[11px] font-medium text-ink-secondary transition-all hover:bg-white/[0.06] hover:border-white/[0.08] hover:text-white active:scale-95"
        >
          <Sparkles className="size-3 text-brand-300 shrink-0" />
          Elaborate
        </button>

        <button
          type="button"
          className="inline-flex cursor-pointer items-center justify-center gap-1.5 rounded-lg border border-white/[0.08] bg-[#08080a] px-2.5 py-2 text-[11px] font-medium text-ink-secondary transition-all hover:bg-white/[0.06] hover:border-white/[0.08] hover:text-white active:scale-95"
        >
          <Lightbulb className="size-3 text-blue-400 shrink-0" />
          Give Example
        </button>
      </div>

      <button
        type="button"
        className="w-full inline-flex cursor-pointer items-center justify-center gap-1.5 rounded-lg border border-white/[0.08] bg-[#08080a] px-3 py-2 text-[11px] font-medium text-ink-secondary transition-all hover:bg-white/[0.06] hover:border-white/[0.08] hover:text-white active:scale-95"
      >
        <ArrowRight className="size-3 text-emerald-400 shrink-0" />
        Next Point
      </button>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Card 6 Visual: Session Reports & Local History (Compact Telemetry Grid)
   ──────────────────────────────────────────────────────────────────────────── */

function SessionReportsVisual() {
  return (
    <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 rounded-2xl border border-white/[0.05] bg-[#000000] p-3.5 shadow-[inset_0_1px_0_rgba(255,255,255,0.025),inset_0_2px_8px_rgba(0,0,0,0.8)]">
      {/* Left: 4 Metric Badges */}
      <div className="space-y-1.5">
        <div className="text-[9.5px] font-mono text-ink-tertiary pb-0.5">
          Session report &bull; Aug 20, 2026 at 11:28 PM
        </div>
        <div className="space-y-1">
          <div className="flex items-center justify-between rounded-lg border border-white/[0.08] bg-white/[0.03] px-2.5 py-1">
            <span className="flex items-center gap-1.5 text-[10.5px] font-bold text-white">
              <Clock className="size-3 text-brand-300" /> 3m 39s
            </span>
            <span className="text-[9px] text-ink-secondary">Duration</span>
          </div>
          <div className="flex items-center justify-between rounded-lg border border-white/[0.08] bg-white/[0.03] px-2.5 py-1">
            <span className="flex items-center gap-1.5 text-[10.5px] font-bold text-[#f97316]">
              <HelpCircle className="size-3 text-[#f97316]" /> 1
            </span>
            <span className="text-[9px] text-ink-secondary">Questions</span>
          </div>
          <div className="flex items-center justify-between rounded-lg border border-white/[0.08] bg-white/[0.03] px-2.5 py-1">
            <span className="flex items-center gap-1.5 text-[10.5px] font-bold text-amber-300">
              <Volume2 className="size-3 text-amber-400" /> 19%
            </span>
            <span className="text-[9px] text-ink-secondary">You spoke</span>
          </div>
          <div className="flex items-center justify-between rounded-lg border border-white/[0.08] bg-white/[0.03] px-2.5 py-1">
            <span className="flex items-center gap-1.5 text-[10.5px] font-bold text-emerald-400">
              <Gauge className="size-3 text-emerald-400" /> 150
            </span>
            <span className="text-[9px] text-ink-secondary">Words/min</span>
          </div>
        </div>
      </div>

      {/* Right: Talk Balance Gauge & Full Report Button */}
      <div className="flex flex-col justify-between rounded-xl border border-white/[0.08] bg-white/[0.025] p-2.5">
        <div>
          <div className="flex items-center justify-between text-[10.5px]">
            <span className="font-semibold text-white">Talk Balance</span>
            <span className="font-mono text-[9.5px] text-blue-400 font-semibold">61% You / 39% Others</span>
          </div>
          {/* Progress Split Bar */}
          <div className="mt-2 flex h-2 w-full overflow-hidden rounded-full bg-white/10">
            <div className="h-full w-[61%] rounded-l-full bg-blue-500 shadow-[0_0_8px_rgba(59,130,246,0.6)]" />
            <div className="h-full w-[39%] rounded-r-full bg-white/30" />
          </div>
          <div className="mt-1.5 flex items-center justify-between text-[9.5px] text-ink-secondary">
            <span className="flex items-center gap-1">
              <span className="size-1.5 rounded-full bg-blue-500" />
              You 61%
            </span>
            <span className="flex items-center gap-1">
              <span className="size-1.5 rounded-full bg-white/40" />
              Others 39%
            </span>
          </div>
        </div>

        <button
          type="button"
          className="mt-2.5 flex w-full items-center justify-center gap-1.5 rounded-lg border border-white/[0.06] bg-white/[0.04] py-1 text-[10.5px] font-semibold text-white transition-all hover:bg-white/[0.08] hover:border-white/[0.1]"
        >
          View full report &rarr;
        </button>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Card 7 Visual: Mobile Sync (LAN) (Desktop macOS Window + iPhone Overlap)
   ──────────────────────────────────────────────────────────────────────────── */

function MobileSyncVisual() {
  return (
    <div className="relative flex items-center justify-between min-h-[210px] w-full rounded-2xl border border-white/[0.05] bg-[#000000] p-3 sm:p-3.5 shadow-[inset_0_1px_0_rgba(255,255,255,0.025),inset_0_2px_8px_rgba(0,0,0,0.8)] overflow-hidden">
      {/* Ambient background glow */}
      <div className="pointer-events-none absolute -left-10 top-1/2 size-40 -translate-y-1/2 rounded-full bg-brand-500/10 blur-3xl" />
      <div className="pointer-events-none absolute -right-10 top-1/2 size-40 -translate-y-1/2 rounded-full bg-blue-500/10 blur-3xl" />

      {/* Left: macOS Desktop Window */}
      <div className="relative z-10 w-[52%] rounded-xl border border-white/[0.08] bg-gradient-to-b from-[#0e0e12] to-[#040406] p-2.5 shadow-2xl transition-all duration-300 hover:border-white/[0.12]">
        {/* macOS Window Controls */}
        <div className="flex items-center justify-between pb-1.5 border-b border-white/[0.08]">
          <div className="flex items-center gap-1">
            <span className="size-1.5 rounded-full bg-[#ef4444]" />
            <span className="size-1.5 rounded-full bg-[#f59e0b]" />
            <span className="size-1.5 rounded-full bg-[#10b981]" />
          </div>
          <span className="font-mono text-[7.5px] text-ink-tertiary">Desktop HUD</span>
        </div>

        {/* Floating AI Response Card */}
        <div className="mt-2 rounded-lg border border-white/[0.06] bg-gradient-to-b from-[#0f0e14] to-[#050507] p-2 shadow-md">
          <div className="flex items-center justify-between pb-0.5">
            <div className="flex items-center gap-1 text-[8.5px] font-bold text-brand-300">
              <Sparkles className="size-2.5 text-brand-400 animate-spin" style={{ animationDuration: "8s" }} />
              Live Coaching
            </div>
            <span className="flex items-center gap-1 font-mono text-[7px] text-ok">
              <span className="size-1 rounded-full bg-ok animate-pulse" />
              Direct Audio
            </span>
          </div>
          <p className="mt-1 text-[9.5px] leading-snug text-ink font-medium">
            &ldquo;I led the migration, cutting latency by 85%...&rdquo;
            <span className="mf-caret ml-0.5 inline-block h-2 w-0.5 bg-brand-400 align-middle shadow-[0_0_6px_rgba(255,85,0,0.8)]" />
          </p>
        </div>
      </div>

      {/* Center: Glowing Animated Wi-Fi Data Bridge */}
      <div className="relative z-20 flex flex-col items-center justify-center shrink-0 mx-1">
        {/* Animated Wi-Fi Pulsing Ring */}
        <div className="relative flex size-8 items-center justify-center rounded-full border border-blue-400/50 bg-blue-600 text-white shadow-[0_0_20px_rgba(59,130,246,0.9)]">
          <div className="pointer-events-none absolute inset-0 rounded-full bg-blue-400/40 animate-ping" style={{ animationDuration: "3s" }} />
          <Wifi className="size-3.5 relative z-10" />
        </div>
        
        {/* Sub-ms badge */}
        <span className="mt-1 rounded-full border border-blue-400/35 bg-blue-500/15 px-1.5 py-0.5 font-mono text-[7px] font-bold text-blue-300 shadow-sm whitespace-nowrap">
          &lt; 1ms LAN
        </span>
      </div>

      {/* Right: Discreet iPhone Mockup */}
      <div className="relative z-10 w-[40%] rounded-[18px] border-[2px] border-white/[0.1] bg-[#000000] p-2 shadow-[0_6px_20px_rgba(0,0,0,0.35)]">
        {/* Dynamic Island / Time Notch */}
        <div className="flex items-center justify-between px-1 text-[7px] font-mono text-ink-tertiary">
          <span>1:01</span>
          <div className="h-1 w-5 rounded-full bg-white/30" />
          <span className="opacity-0">1:01</span>
        </div>

        {/* App Title Bar */}
        <div className="mt-1 flex items-center justify-between text-[8px] font-semibold text-ink-secondary pb-1 border-b border-white/[0.08]">
          <span className="flex items-center gap-0.5">
            <span className="text-ink-tertiary">‹</span>
            <span>Companion</span>
          </span>
          <span className="size-1 rounded-full bg-ok shadow-[0_0_4px_rgba(52,211,153,0.9)] animate-pulse" />
        </div>

        {/* Floating Mirror AI Card */}
        <div className="rounded-lg border border-white/[0.06] bg-[#08080a] p-1.5 mt-1 shadow-sm">
          <div className="flex items-center justify-between pb-0.5">
            <div className="flex items-center gap-1 text-[7.5px] font-bold text-brand-300">
              <Sparkles className="size-2 text-brand-400" />
              Synced HUD
            </div>
          </div>
          <p className="mt-0.5 text-[8.5px] leading-tight text-ink font-medium">
            &ldquo;...down to 6h.&rdquo;
          </p>
        </div>

        {/* Bottom Status */}
        <div className="mt-1.5 text-center">
          <div className="inline-flex items-center justify-center gap-1 rounded-full border border-ok/25 bg-ok/15 px-1.5 py-0.5 text-[7px] font-bold text-ok">
            <span className="size-1 rounded-full bg-ok animate-pulse" />
            192.168.1.42
          </div>
        </div>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Card 8 Visual: Privacy-First Architecture (Glowing Neon Shield with Lock)
   ──────────────────────────────────────────────────────────────────────────── */

function PrivacyArchitectureVisual() {
  return (
    <div className="flex flex-col justify-between min-h-[210px] w-full rounded-2xl border border-white/[0.05] bg-[#000000] p-3 sm:p-3.5 shadow-[inset_0_1px_0_rgba(255,255,255,0.025),inset_0_2px_8px_rgba(0,0,0,0.8)]">
      {/* 3-Node Architecture Flow */}
      <div className="flex items-center justify-between gap-1.5 sm:gap-3 pt-1">
        {/* Node 1: Your Device */}
        <div className="flex flex-1 flex-col items-center justify-center text-center">
          {/* Laptop SVG Outline with Live Screen */}
          <div className="relative">
            <svg viewBox="0 0 48 40" className="size-9.5 sm:size-10 text-white" fill="none" stroke="currentColor">
              <rect x="7" y="4" width="34" height="22" rx="2.5" strokeWidth="2" fill="#050507" />
              <rect x="9.5" y="6.5" width="29" height="17" rx="1" strokeWidth="1" strokeOpacity="0.4" fill="#000000" />
              <path d="M2 30C2 28.5 3.5 28 5 28H43C44.5 28 46 28.5 46 30V32C46 33 45 34 43 34H5C3 34 2 33 2 32V30Z" strokeWidth="2" fill="#08080a" />
              <path d="M21 28H27" strokeWidth="2" strokeLinecap="round" stroke="#ffffff" />
            </svg>
            <span className="absolute right-1 top-1 size-1.5 rounded-full bg-ok shadow-[0_0_6px_rgba(52,211,153,0.9)] animate-pulse" />
          </div>
          <span className="mt-1.5 text-[11px] font-bold text-white">Your Device</span>
          <span className="text-[8.5px] text-ink-secondary">Local Audio</span>
          <span className="mt-1 rounded-full border border-ok/25 bg-ok/15 px-1.5 py-0.5 font-mono text-[7.5px] font-bold text-ok">
            On-Device
          </span>
        </div>

        {/* Direction Arrow with Moving Pulse Particle */}
        <div className="relative flex items-center justify-center shrink-0">
          <ArrowRight className="size-3.5 text-blue-400" />
          <span className="absolute size-1 rounded-full bg-blue-400 shadow-[0_0_8px_rgba(59,130,246,0.9)] animate-pulse" />
        </div>

        {/* Node 2: Glowing Neon Shield with Lock */}
        <div className="relative flex flex-1 flex-col items-center justify-center text-center">
          {/* Intense Radial Glow Aura */}
          <div className="pointer-events-none absolute inset-0 rounded-full bg-blue-500/30 blur-xl animate-pulse" />
          <svg
            viewBox="0 0 64 74"
            className="size-12 drop-shadow-[0_0_20px_rgba(59,130,246,0.9)] transition-transform duration-300 hover:scale-105"
            fill="none"
          >
            {/* Shield Outer Path */}
            <path
              d="M32 3L6 14.5V36C6 54.5 17.5 68 32 72C46.5 68 58 54.5 58 36V14.5L32 3Z"
              stroke="#3B82F6"
              strokeWidth="3"
              fill="#091226"
            />
            {/* Inner glow border */}
            <path
              d="M32 8L11 17.5V36C11 51 20 62.5 32 66C44 62.5 53 51 53 36V17.5L32 8Z"
              stroke="#60A5FA"
              strokeWidth="1.2"
              strokeOpacity="0.5"
            />
            {/* Center Lock Shackle & Body */}
            <path
              d="M26 34V29C26 25.7 28.7 23 32 23C35.3 23 38 25.7 38 29V34"
              stroke="#93C5FD"
              strokeWidth="3"
              strokeLinecap="round"
            />
            <rect
              x="23"
              y="34"
              width="18"
              height="14"
              rx="3"
              fill="#3B82F6"
              stroke="#93C5FD"
              strokeWidth="1.5"
            />
            <circle cx="32" cy="40" r="1.8" fill="#070b19" />
            <path d="M32 41.8V44.5" stroke="#070b19" strokeWidth="1.5" strokeLinecap="round" />
          </svg>
          <span className="mt-1 font-mono text-[7.5px] font-bold uppercase tracking-wider text-blue-300">
            E2EE
          </span>
        </div>

        {/* Direction Arrow with Moving Pulse Particle */}
        <div className="relative flex items-center justify-center shrink-0">
          <ArrowRight className="size-3.5 text-blue-400" />
          <span className="absolute size-1 rounded-full bg-blue-400 shadow-[0_0_8px_rgba(59,130,246,0.9)] animate-pulse" />
        </div>

        {/* Node 3: Secure Proxy Server Rack */}
        <div className="flex flex-1 flex-col items-center justify-center text-center">
          {/* Server Rack SVG */}
          <div className="relative">
            <svg viewBox="0 0 44 40" className="size-9.5 sm:size-10 text-white" fill="none" stroke="currentColor">
              <rect x="4" y="5" width="36" height="13" rx="2.5" strokeWidth="2" fill="#08080a" />
              <circle cx="32" cy="11.5" r="1.5" fill="#3B82F6" stroke="none" className="animate-pulse" />
              <circle cx="36" cy="11.5" r="1.5" fill="#10B981" stroke="none" className="animate-pulse" />
              <line x1="8" y1="11.5" x2="26" y2="11.5" strokeWidth="1.8" strokeLinecap="round" strokeOpacity="0.4" />

              <rect x="4" y="22" width="36" height="13" rx="2.5" strokeWidth="2" fill="#08080a" />
              <circle cx="32" cy="28.5" r="1.5" fill="#3B82F6" stroke="none" />
              <circle cx="36" cy="28.5" r="1.5" fill="#10B981" stroke="none" />
              <line x1="8" y1="28.5" x2="26" y2="28.5" strokeWidth="1.8" strokeLinecap="round" strokeOpacity="0.4" />
            </svg>
          </div>
          <span className="mt-1.5 text-[11px] font-bold text-white">Secure Proxy</span>
          <span className="text-[8.5px] text-ink-secondary">Key Vault</span>
          <span className="mt-1 rounded-full border border-blue-400/25 bg-blue-500/15 px-1.5 py-0.5 font-mono text-[7.5px] font-bold text-blue-300">
            No Logs
          </span>
        </div>
      </div>

      {/* Bottom Assurance Guarantee Pill */}
      <div className="mt-2.5 flex items-center justify-center gap-1.5 rounded-full border border-blue-500/35 bg-blue-500/[0.08] py-1.5 px-3 text-[10.5px] font-medium text-blue-200 shadow-sm">
        <CheckCircle2 className="size-3 text-blue-400 shrink-0" />
        <span>Failed run? Automatic refund guarantee.</span>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Bento Card Container
   ──────────────────────────────────────────────────────────────────────────── */

interface BentoCardProps {
  className?: string;
  icon: React.ComponentType<{ className?: string }>;
  iconClass: string;
  title: string;
  description: string;
  children: React.ReactNode;
  layout?: "split" | "stacked" | "cockpit" | "reports" | "split-mobile";
}

function BentoCard({
  className = "lg:col-span-6",
  icon: Icon,
  iconClass,
  title,
  description,
  children,
  layout = "split",
}: BentoCardProps) {
  const getLayoutClass = () => {
    switch (layout) {
      case "cockpit":
        return "grid grid-cols-1 gap-5 lg:grid-cols-[1fr_2.5fr] items-stretch";
      case "reports":
        return "grid grid-cols-1 gap-5 lg:grid-cols-[1fr_2.2fr] items-start";
      case "split-mobile":
        return "grid grid-cols-1 gap-4.5 sm:grid-cols-[1fr_1.35fr] items-center";
      default:
        return "grid grid-cols-1 gap-4 sm:grid-cols-2 items-center";
    }
  };

  const isWideHeader = layout === "cockpit" || layout === "reports";

  return (
    <article
      className={`group relative flex flex-col justify-between overflow-hidden rounded-[24px] border border-white/[0.05] bg-[#08080a] p-6 shadow-[0_4px_20px_-2px_rgba(0,0,0,0.3),inset_0_1px_0_0_rgba(255,255,255,0.025)] backdrop-blur-xl transition-all duration-300 hover:-translate-y-1 hover:border-white/[0.08] hover:shadow-[0_10px_30px_-4px_rgba(0,0,0,0.45),inset_0_1px_0_0_rgba(255,255,255,0.04)] ${className}`}
    >
      {layout === "stacked" ? (
        <>
          <div>
            <span className={`flex size-8 items-center justify-center rounded-xl border shadow-sm ${iconClass}`}>
              <Icon className="size-4.5" />
            </span>
            <h3 className="mt-3 font-display text-[18px] font-bold tracking-[-0.02em] text-white transition-colors group-hover:text-white">
              {title}
            </h3>
            <p className="mt-2 text-sm leading-[1.55] text-ink-secondary text-pretty">
              {description}
            </p>
          </div>
          <div className="mt-5">{children}</div>
        </>
      ) : (
        <div className={getLayoutClass()}>
          <div>
            <span className={`flex size-8 items-center justify-center rounded-xl border shadow-sm ${iconClass}`}>
              <Icon className="size-4.5" />
            </span>
            <h3
              className={`font-display font-bold tracking-[-0.02em] text-white transition-colors group-hover:text-white ${
                isWideHeader
                  ? "mt-3 text-[19px]"
                  : "mt-3.5 text-[18px] leading-snug"
              }`}
            >
              {title}
            </h3>
            <p className="mt-2 text-sm leading-[1.55] text-ink-secondary text-pretty">
              {description}
            </p>
          </div>
          {layout === "split-mobile" ? (
            <div className="w-full">{children}</div>
          ) : (
            children
          )}
        </div>
      )}
    </article>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Features Section Component
   ──────────────────────────────────────────────────────────────────────────── */

export function Features() {
  return (
    <section
      id="features"
      className="mf-seam relative isolate scroll-mt-24 border-b border-white/[0.035] bg-[#000000] px-6 pt-20 pb-20 md:px-10 md:pt-24 md:pb-24 lg:pt-28 lg:pb-28"
    >
      {/* Ambient Background Gradient Watermark */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
        <span className="absolute left-1/2 top-2 md:top-4 -translate-x-1/2 select-none whitespace-nowrap font-display text-[clamp(5.5rem,14vw,14rem)] font-extrabold uppercase tracking-widest text-white/[0.045] leading-none">
          Features
        </span>
        <div className="absolute top-1/4 left-1/2 size-[650px] -translate-x-1/2 rounded-full bg-[radial-gradient(circle,rgba(255,85,0,0.08),transparent_70%)] blur-3xl" />
        <div className="absolute inset-0 bg-lattice opacity-20" />
      </div>

      <div className="mx-auto max-w-content">
        {/* ── Section Header ─────────────────────────────────────────────── */}
        <div className="mf-enter mx-auto max-w-3xl text-center">
          <SectionBadge className="mb-3">Features</SectionBadge>
          <h2 className="font-display text-[clamp(2.25rem,4.5vw,3.5rem)] font-extrabold leading-[1.08] tracking-[-0.03em] text-[#f5f5f7] text-balance">
            A real-time AI assistant for{" "}
            <span className="text-gradient-brand">
              every meeting
            </span>
          </h2>
          <p className="mx-auto mt-4 max-w-[58ch] text-base leading-[1.6] text-ink-secondary text-pretty">
            From sales calls and team syncs to client reviews and interviews,
            Meeting Flow listens, transcribes, and drafts answers while staying
            hidden from screen share.
          </p>
        </div>

        {/* ── The 8-Card Bento Grid ───────────────────────────────────────── */}
        <div className="mf-cascade mt-14 grid grid-cols-1 gap-4 lg:grid-cols-12">
          <BentoCard
            className="lg:col-span-6"
            icon={Layers}
            iconClass="border-white/[0.08] bg-white/[0.03] text-white"
            title="Universal Platform Support"
            description="Works with Zoom, Google Meet, Microsoft Teams, Slack, Discord, and Webex—no meeting bots or calendar invites required."
          >
            <OrbitingPlatformsVisual />
          </BentoCard>

          <BentoCard
            className="lg:col-span-6"
            icon={AudioLines}
            iconClass="border-blue-500/18 bg-blue-500/10 text-blue-400"
            title="Hybrid Speech-to-Text"
            description="Switch between 100% on-device Whisper for local privacy and low-latency cloud streaming for live multi-speaker calls."
          >
            <HybridSTTVisual />
          </BentoCard>

          <BentoCard
            className="lg:col-span-8"
            icon={Sparkles}
            iconClass="border-amber-500/18 bg-amber-500/10 text-amber-300"
            title="Real-Time AI Responses"
            description="Context-aware answers stream in under a second, grounded in your saved profile, documents, and active screen."
            layout="cockpit"
          >
            <RealTimeCoachingVisual />
          </BentoCard>

          <BentoCard
            className="lg:col-span-4"
            icon={EyeOff}
            iconClass="border-purple-500/18 bg-purple-500/10 text-purple-400"
            title="Invisible Overlay"
            description="A floating response panel excluded from screen share and recordings, with instant global keyboard shortcuts."
            layout="stacked"
          >
            <InvisibleOverlayVisual />
          </BentoCard>

          <BentoCard
            className="lg:col-span-4"
            icon={Sliders}
            iconClass="border-indigo-500/18 bg-indigo-500/10 text-indigo-400"
            title="Response Actions"
            description="Steer every reply with one-click follow-ups like Elaborate, Give Example, and Next Point."
            layout="stacked"
          >
            <ResponseActionsVisual />
          </BentoCard>

          <BentoCard
            className="lg:col-span-8"
            icon={BarChart3}
            iconClass="border-amber-500/18 bg-amber-500/10 text-amber-400"
            title="Session Reports & Local History"
            description="Review talk balance, speaking pace, and action items after every call with full local control over retention."
            layout="reports"
          >
            <SessionReportsVisual />
          </BentoCard>

          <BentoCard
            className="lg:col-span-6"
            icon={Smartphone}
            iconClass="border-purple-500/18 bg-purple-500/10 text-purple-400"
            title="LAN Companion View"
            description="Mirror live hints to your phone or tablet over local Wi-Fi when you want a discreet second screen."
            layout="split-mobile"
          >
            <MobileSyncVisual />
          </BentoCard>

          <BentoCard
            className="lg:col-span-6"
            icon={ShieldCheck}
            iconClass="border-cyan-500/18 bg-cyan-500/10 text-cyan-400"
            title="Privacy-First Architecture"
            description="Run transcription on-device or over an encrypted relay with zero audio storage, server-side key isolation, and automatic refunds on failed runs."
            layout="split-mobile"
          >
            <PrivacyArchitectureVisual />
          </BentoCard>
        </div>
      </div>
    </section>
  );
}
