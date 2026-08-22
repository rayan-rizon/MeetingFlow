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
      <circle cx="12" cy="12" r="12" fill="#181820" />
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
      <circle cx="12" cy="12" r="12" fill="#181820" />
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
      <circle cx="12" cy="12" r="12" fill="#181820" />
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
    <div className="relative flex min-h-[225px] w-full items-center justify-center overflow-hidden rounded-2xl border border-white/[0.06] bg-[#09090e] p-6 shadow-inner">
      {/* Concentric Circular Dashed Radar Rings */}
      <div className="pointer-events-none absolute size-[156px] rounded-full border border-dashed border-brand-400/25 animate-pulse" />
      <div className="pointer-events-none absolute size-[196px] rounded-full border border-dashed border-white/[0.08]" />

      {/* Central Meeting Flow Logo Medallion (Circular Disc) */}
      <div className="relative z-10 flex size-14 items-center justify-center rounded-full border border-brand-400/70 bg-gradient-to-b from-[#221410] to-[#0c0705] p-2 shadow-[0_0_30px_rgba(255,85,0,0.45)]">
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
          const x = Math.cos(rad) * radius;
          const y = Math.sin(rad) * radius;

          return (
            <div
              key={name}
              className="absolute flex size-9 -translate-x-1/2 -translate-y-1/2 items-center justify-center rounded-full border border-white/[0.14] bg-[#121218] shadow-md transition-transform"
              style={{
                left: `calc(50% + ${x}px)`,
                top: `calc(50% + ${y}px)`,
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
    <div className="flex flex-col justify-between min-h-[225px] h-full rounded-2xl border border-white/[0.06] bg-[#09090e] p-4 shadow-inner">
      {/* Auto-scrolling transcript feed with top & bottom fade mask */}
      <div className="relative h-[126px] overflow-hidden [mask-image:linear-gradient(to_bottom,transparent_0%,black_15%,black_85%,transparent_100%)]">
        <div className="animate-transcript-scroll space-y-2.5">
          {/* Double mapped array for seamless continuous infinite scroll */}
          {[...turns, ...turns].map((turn, i) => (
            <div key={i} className="flex items-start gap-2.5 text-[11px] leading-snug">
              <span
                className={`font-mono shrink-0 text-[10px] pt-0.5 ${
                  turn.active ? "text-brand-300 font-bold" : "text-[#8e8e93]"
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
                      ? "text-[#f5f5f7] font-medium"
                      : "text-[#a1a1aa]"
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
      <div className="mt-2.5 rounded-lg border border-blue-500/25 bg-blue-500/[0.06] px-2.5 py-2">
        <div className="flex items-center justify-between gap-1.5 whitespace-nowrap text-[10px]">
          <span className="flex items-center gap-1.5 font-medium text-blue-200 truncate">
            <Sparkles className="size-2.5 text-blue-400 shrink-0 animate-spin" style={{ animationDuration: "6s" }} />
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
    <div className="flex flex-col justify-between h-full overflow-hidden rounded-2xl border border-white/[0.08] bg-[#0b0b10] shadow-[0_16px_40px_rgba(0,0,0,0.8)]">
      {/* Top Application Window Bar */}
      <div className="flex flex-wrap items-center justify-between gap-2 border-b border-white/[0.06] bg-white/[0.02] px-3.5 py-2 text-[11px]">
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
          <span className="font-mono text-[#ded9cf] font-medium text-[10.5px]">02:42</span>
          <span className="text-[#8e8e93] hover:text-white cursor-pointer text-[10.5px]">+ New Session</span>
          <span className="text-[#8e8e93] hover:text-white cursor-pointer text-[10.5px] hidden sm:inline">Hide Transcript</span>
        </div>
        <div className="flex items-center gap-2 text-[#8e8e93]">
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

          <div className="rounded-xl border border-white/[0.06] bg-white/[0.02] p-2.5 text-[11px]">
            <div className="flex items-center justify-between pb-1 text-[9.5px] text-[#8e8e93]">
              <span>2m ago</span>
              <span className="font-semibold text-emerald-400 flex items-center gap-1">
                You <Mic className="size-2.5" />
              </span>
            </div>
            <p className="text-[#ded9cf]">Hi, can you hear me properly?</p>
          </div>

          <div className="rounded-xl border border-white/[0.06] bg-white/[0.02] p-2.5 text-[11px]">
            <div className="flex items-center justify-between pb-1 text-[9.5px] text-[#8e8e93]">
              <span className="flex items-center gap-1 text-blue-400 font-medium">
                <Mic className="size-2.5" />
                Speaker
              </span>
            </div>
            <p className="text-[#ded9cf] leading-relaxed">
              Interview question number two is why do you want this job? Here&rsquo;s a great quick answer. I want this job because it is a role
            </p>
          </div>
        </div>

        {/* Right Column: AI Response HUD */}
        <div className="relative flex flex-col justify-between rounded-xl border border-white/[0.08] bg-gradient-to-b from-[#18161e]/98 via-[#100e14]/98 to-[#09080b] p-3 shadow-[0_8px_24px_rgba(0,0,0,0.6)] backdrop-blur-xl">
          <div className="pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-transparent via-brand-400/30 to-transparent" />
          <div>
            <div className="flex items-center gap-1.5 font-display text-[11.5px] font-bold tracking-wider text-brand-300">
              <Sparkles className="size-3 text-brand-400 animate-spin" style={{ animationDuration: "7s" }} />
              AI RESPONSE
            </div>
            <p className="mt-2 text-[11px] leading-[1.65] text-[#ded9cf]">
              I&rsquo;m looking for a role where I can own the product lifecycle from ideation through launch and iteration, and this opportunity aligns perfectly with that ambition. The chance to deeply understand customer needs and translate them into impactful solutions is what drives me.
            </p>
          </div>

          {/* Action Chips */}
          <div className="mt-3 flex flex-wrap items-center gap-1.5">
            <span className="inline-flex cursor-pointer items-center gap-1 rounded-md border border-white/[0.04] bg-white/[0.02] px-2 py-1 text-[9.5px] font-medium text-ink-secondary transition-all hover:bg-white/[0.06] hover:text-ink">
              <Sparkles className="size-2.5 text-brand-300" />
              Elaborate
            </span>
            <span className="inline-flex cursor-pointer items-center gap-1 rounded-md border border-white/[0.04] bg-white/[0.02] px-2 py-1 text-[9.5px] font-medium text-ink-secondary transition-all hover:bg-white/[0.06] hover:text-ink">
              <Lightbulb className="size-2.5 text-blue-400" />
              Give Example
            </span>
            <span className="inline-flex cursor-pointer items-center gap-1 rounded-md border border-white/[0.04] bg-white/[0.02] px-2 py-1 text-[9.5px] font-medium text-ink-secondary transition-all hover:bg-white/[0.06] hover:text-ink">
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
    <div className="flex flex-col justify-between h-full rounded-2xl border border-white/[0.06] bg-[#09090e] p-3.5 shadow-inner">
      {/* Floating Mini Response HUD */}
      <div className="relative rounded-xl border border-purple-500/25 bg-gradient-to-b from-[#181224] to-[#0d0914] p-3 shadow-[0_8px_24px_rgba(168,85,247,0.15)]">
        <div className="flex items-center justify-between pb-1.5 border-b border-white/[0.06]">
          <span className="flex items-center gap-1.5 font-display text-[11px] font-bold text-purple-300">
            <Sparkles className="size-3 text-purple-400" />
            AI Response
          </span>
          <X className="size-3 text-[#8e8e93] cursor-pointer hover:text-white" />
        </div>
        <div className="mt-2.5 space-y-1.5">
          <div className="h-2 w-3/4 rounded-full bg-purple-400/20 animate-pulse" />
          <div className="h-2 w-1/2 rounded-full bg-purple-400/15 animate-pulse" />
        </div>
      </div>

      {/* Hotkey Trigger Tiles */}
      <div className="mt-3 grid grid-cols-2 gap-2">
        <div className="rounded-xl border border-white/[0.06] bg-white/[0.025] p-2.5 text-center transition-colors hover:border-purple-400/30">
          <span className="font-mono text-[13px] font-bold text-[#f5f5f7]">⌥ Space</span>
          <span className="block font-mono text-[9.5px] text-[#8e8e93] mt-0.5">Show / Hide</span>
        </div>
        <div className="rounded-xl border border-white/[0.06] bg-white/[0.025] p-2.5 text-center transition-colors hover:border-purple-400/30">
          <span className="font-mono text-[13px] font-bold text-[#f5f5f7]">⌘ N</span>
          <span className="block font-mono text-[9.5px] text-[#8e8e93] mt-0.5">New Session</span>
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
    <div className="flex flex-col justify-center gap-2 rounded-2xl border border-white/[0.04] bg-[#09090e] p-3 shadow-inner">
      <div className="grid grid-cols-2 gap-2">
        <button
          type="button"
          className="inline-flex cursor-pointer items-center justify-center gap-1.5 rounded-lg border border-white/[0.04] bg-white/[0.02] px-2.5 py-2 text-[11px] font-medium text-ink-secondary transition-all hover:bg-white/[0.05] hover:border-white/[0.08] hover:text-ink active:scale-95"
        >
          <Sparkles className="size-3 text-brand-300 shrink-0" />
          Elaborate
        </button>

        <button
          type="button"
          className="inline-flex cursor-pointer items-center justify-center gap-1.5 rounded-lg border border-white/[0.04] bg-white/[0.02] px-2.5 py-2 text-[11px] font-medium text-ink-secondary transition-all hover:bg-white/[0.05] hover:border-white/[0.08] hover:text-ink active:scale-95"
        >
          <Lightbulb className="size-3 text-blue-400 shrink-0" />
          Give Example
        </button>
      </div>

      <button
        type="button"
        className="w-full inline-flex cursor-pointer items-center justify-center gap-1.5 rounded-lg border border-white/[0.04] bg-white/[0.02] px-3 py-2 text-[11px] font-medium text-ink-secondary transition-all hover:bg-white/[0.05] hover:border-white/[0.08] hover:text-ink active:scale-95"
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
    <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 rounded-2xl border border-white/[0.06] bg-[#09090e] p-3.5 shadow-inner">
      {/* Left: 4 Metric Badges */}
      <div className="space-y-1.5">
        <div className="text-[9.5px] font-mono text-[#8e8e93] pb-0.5">
          Session report &bull; Aug 20, 2026 at 11:28 PM
        </div>
        <div className="space-y-1">
          <div className="flex items-center justify-between rounded-lg border border-white/[0.06] bg-white/[0.025] px-2.5 py-1">
            <span className="flex items-center gap-1.5 text-[10.5px] font-bold text-[#f5f5f7]">
              <Clock className="size-3 text-brand-300" /> 3m 39s
            </span>
            <span className="text-[9px] text-[#8e8e93]">Duration</span>
          </div>
          <div className="flex items-center justify-between rounded-lg border border-white/[0.06] bg-white/[0.025] px-2.5 py-1">
            <span className="flex items-center gap-1.5 text-[10.5px] font-bold text-[#f97316]">
              <HelpCircle className="size-3 text-[#f97316]" /> 1
            </span>
            <span className="text-[9px] text-[#8e8e93]">Questions</span>
          </div>
          <div className="flex items-center justify-between rounded-lg border border-white/[0.06] bg-white/[0.025] px-2.5 py-1">
            <span className="flex items-center gap-1.5 text-[10.5px] font-bold text-amber-300">
              <Volume2 className="size-3 text-amber-400" /> 19%
            </span>
            <span className="text-[9px] text-[#8e8e93]">You spoke</span>
          </div>
          <div className="flex items-center justify-between rounded-lg border border-white/[0.06] bg-white/[0.025] px-2.5 py-1">
            <span className="flex items-center gap-1.5 text-[10.5px] font-bold text-emerald-400">
              <Gauge className="size-3 text-emerald-400" /> 150
            </span>
            <span className="text-[9px] text-[#8e8e93]">Words/min</span>
          </div>
        </div>
      </div>

      {/* Right: Talk Balance Gauge & Full Report Button */}
      <div className="flex flex-col justify-between rounded-xl border border-white/[0.06] bg-white/[0.02] p-2.5">
        <div>
          <div className="flex items-center justify-between text-[10.5px]">
            <span className="font-semibold text-[#f5f5f7]">Talk Balance</span>
            <span className="font-mono text-[9.5px] text-blue-400">61% You / 39% Others</span>
          </div>
          {/* Progress Split Bar */}
          <div className="mt-2 flex h-2 w-full overflow-hidden rounded-full bg-white/10">
            <div className="h-full w-[61%] rounded-l-full bg-blue-500 shadow-[0_0_8px_rgba(59,130,246,0.6)]" />
            <div className="h-full w-[39%] rounded-r-full bg-white/30" />
          </div>
          <div className="mt-1.5 flex items-center justify-between text-[9.5px] text-[#8e8e93]">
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
          className="mt-2.5 flex w-full items-center justify-center gap-1.5 rounded-lg border border-white/[0.08] bg-white/[0.03] py-1 text-[10.5px] font-semibold text-[#f5f5f7] transition-all hover:bg-white/[0.06]"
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
    <div className="relative flex items-center justify-between min-h-[210px] w-full rounded-2xl border border-white/[0.06] bg-[#09090e] p-3 sm:p-3.5 shadow-inner overflow-hidden">
      {/* Ambient background glow */}
      <div className="pointer-events-none absolute -left-10 top-1/2 size-40 -translate-y-1/2 rounded-full bg-purple-500/10 blur-3xl" />
      <div className="pointer-events-none absolute -right-10 top-1/2 size-40 -translate-y-1/2 rounded-full bg-blue-500/10 blur-3xl" />

      {/* Left: macOS Desktop Window */}
      <div className="relative z-10 w-[52%] rounded-xl border border-white/[0.1] bg-[#121218] p-2.5 shadow-2xl transition-all duration-300 hover:border-white/20">
        {/* macOS Window Controls */}
        <div className="flex items-center justify-between pb-1.5 border-b border-white/[0.06]">
          <div className="flex items-center gap-1">
            <span className="size-1.5 rounded-full bg-[#ef4444]" />
            <span className="size-1.5 rounded-full bg-[#f59e0b]" />
            <span className="size-1.5 rounded-full bg-[#10b981]" />
          </div>
          <span className="font-mono text-[7.5px] text-ink-tertiary">Desktop HUD</span>
        </div>

        {/* Floating AI Response Card */}
        <div className="mt-2 rounded-lg border border-purple-500/30 bg-gradient-to-b from-[#181326] to-[#0f0c18] p-2 shadow-md">
          <div className="flex items-center justify-between pb-0.5">
            <div className="flex items-center gap-1 text-[8.5px] font-bold text-purple-300">
              <Sparkles className="size-2.5 text-purple-400 animate-spin" style={{ animationDuration: "8s" }} />
              Live Coaching
            </div>
            <span className="flex items-center gap-1 font-mono text-[7px] text-ok">
              <span className="size-1 rounded-full bg-ok animate-pulse" />
              Direct Audio
            </span>
          </div>
          <p className="mt-1 text-[9.5px] leading-snug text-ink font-medium">
            &ldquo;I led the migration, cutting latency by 85%...&rdquo;
            <span className="mf-caret ml-0.5 inline-block h-2 w-0.5 bg-purple-400 align-middle shadow-[0_0_6px_rgba(168,85,247,0.8)]" />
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
        <span className="mt-1 rounded-full border border-blue-400/30 bg-blue-500/10 px-1.5 py-0.5 font-mono text-[7px] font-bold text-blue-300 shadow-sm whitespace-nowrap">
          &lt; 1ms LAN
        </span>
      </div>

      {/* Right: Discreet iPhone Mockup */}
      <div className="relative z-10 w-[40%] rounded-[18px] border-[2px] border-white/[0.18] bg-[#07070a] p-2 shadow-[0_16px_36px_rgba(0,0,0,0.85)]">
        {/* Dynamic Island / Time Notch */}
        <div className="flex items-center justify-between px-1 text-[7px] font-mono text-ink-tertiary">
          <span>1:01</span>
          <div className="h-1 w-5 rounded-full bg-white/30" />
          <span className="opacity-0">1:01</span>
        </div>

        {/* App Title Bar */}
        <div className="mt-1 flex items-center justify-between text-[8px] font-semibold text-ink-secondary pb-1 border-b border-white/[0.04]">
          <span className="flex items-center gap-0.5">
            <span className="text-ink-faint">‹</span>
            <span>Companion</span>
          </span>
          <span className="size-1 rounded-full bg-ok shadow-[0_0_4px_rgba(52,211,153,0.9)] animate-pulse" />
        </div>

        {/* Floating Mirror AI Card */}
        <div className="rounded-lg border border-purple-500/25 bg-[#171322] p-1.5 mt-1 shadow-sm">
          <div className="flex items-center justify-between pb-0.5">
            <div className="flex items-center gap-1 text-[7.5px] font-bold text-purple-300">
              <Sparkles className="size-2 text-purple-400" />
              Synced HUD
            </div>
          </div>
          <p className="mt-0.5 text-[8.5px] leading-tight text-ink font-medium">
            &ldquo;...down to 6h.&rdquo;
          </p>
        </div>

        {/* Bottom Status */}
        <div className="mt-1.5 text-center">
          <div className="inline-flex items-center justify-center gap-1 rounded-full border border-ok/20 bg-ok/10 px-1.5 py-0.5 text-[7px] font-bold text-ok">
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
    <div className="flex flex-col justify-between min-h-[210px] w-full rounded-2xl border border-white/[0.06] bg-[#09090e] p-3 sm:p-3.5 shadow-inner">
      {/* 3-Node Architecture Flow */}
      <div className="flex items-center justify-between gap-1.5 sm:gap-3 pt-1">
        {/* Node 1: Your Device */}
        <div className="flex flex-1 flex-col items-center justify-center text-center">
          {/* Laptop SVG Outline with Live Screen */}
          <div className="relative">
            <svg viewBox="0 0 48 40" className="size-9.5 sm:size-10 text-[#d1d1d6]" fill="none" stroke="currentColor">
              <rect x="7" y="4" width="34" height="22" rx="2.5" strokeWidth="2" fill="#141419" />
              <rect x="9.5" y="6.5" width="29" height="17" rx="1" strokeWidth="1" strokeOpacity="0.3" fill="#0b0b12" />
              <path d="M2 30C2 28.5 3.5 28 5 28H43C44.5 28 46 28.5 46 30V32C46 33 45 34 43 34H5C3 34 2 33 2 32V30Z" strokeWidth="2" fill="#1e1e24" />
              <path d="M21 28H27" strokeWidth="2" strokeLinecap="round" stroke="#ded9cf" />
            </svg>
            <span className="absolute right-1 top-1 size-1.5 rounded-full bg-ok shadow-[0_0_6px_rgba(52,211,153,0.9)] animate-pulse" />
          </div>
          <span className="mt-1.5 text-[11px] font-bold text-[#f5f5f7]">Your Device</span>
          <span className="text-[8.5px] text-ink-tertiary">Local Audio</span>
          <span className="mt-1 rounded-full border border-ok/20 bg-ok/10 px-1.5 py-0.5 font-mono text-[7.5px] font-bold text-ok">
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
            <svg viewBox="0 0 44 40" className="size-9.5 sm:size-10 text-[#d1d1d6]" fill="none" stroke="currentColor">
              <rect x="4" y="5" width="36" height="13" rx="2.5" strokeWidth="2" fill="#141419" />
              <circle cx="32" cy="11.5" r="1.5" fill="#3B82F6" stroke="none" className="animate-pulse" />
              <circle cx="36" cy="11.5" r="1.5" fill="#10B981" stroke="none" className="animate-pulse" />
              <line x1="8" y1="11.5" x2="26" y2="11.5" strokeWidth="1.8" strokeLinecap="round" strokeOpacity="0.4" />

              <rect x="4" y="22" width="36" height="13" rx="2.5" strokeWidth="2" fill="#141419" />
              <circle cx="32" cy="28.5" r="1.5" fill="#3B82F6" stroke="none" />
              <circle cx="36" cy="28.5" r="1.5" fill="#10B981" stroke="none" />
              <line x1="8" y1="28.5" x2="26" y2="28.5" strokeWidth="1.8" strokeLinecap="round" strokeOpacity="0.4" />
            </svg>
          </div>
          <span className="mt-1.5 text-[11px] font-bold text-[#f5f5f7]">Secure Proxy</span>
          <span className="text-[8.5px] text-ink-tertiary">Key Vault</span>
          <span className="mt-1 rounded-full border border-blue-400/20 bg-blue-500/10 px-1.5 py-0.5 font-mono text-[7.5px] font-bold text-blue-300">
            No Logs
          </span>
        </div>
      </div>

      {/* Bottom Assurance Guarantee Pill */}
      <div className="mt-2.5 flex items-center justify-center gap-1.5 rounded-full border border-blue-500/25 bg-blue-500/[0.05] py-1.5 px-3 text-[10.5px] font-medium text-blue-200 shadow-sm">
        <CheckCircle2 className="size-3 text-blue-400 shrink-0" />
        <span>Failed run? Automatic refund guarantee.</span>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Features Section Component
   ──────────────────────────────────────────────────────────────────────────── */

export function Features() {
  return (
    <section
      id="features"
      className="mf-seam relative isolate scroll-mt-24 border-b border-white/[0.06] bg-[#07070a] px-6 pt-32 pb-20 md:px-10 md:pt-40 md:pb-24 lg:pt-44 lg:pb-28"
    >
      {/* Ambient Background Gradient Watermark */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
        <span className="absolute left-1/2 top-4 md:top-6 -translate-x-1/2 select-none whitespace-nowrap font-display text-[clamp(5.5rem,14vw,14rem)] font-extrabold uppercase tracking-widest text-white/[0.045] leading-none">
          Features
        </span>
        <div className="absolute top-1/4 left-1/2 size-[650px] -translate-x-1/2 rounded-full bg-[radial-gradient(circle,rgba(255,85,0,0.035),transparent_70%)] blur-3xl" />
        <div className="absolute inset-0 bg-lattice opacity-20" />
      </div>

      <div className="mx-auto max-w-content">
        {/* ── Section Header ─────────────────────────────────────────────── */}
        <div className="mf-enter mx-auto max-w-3xl text-center">
          <SectionBadge className="mb-4">Features</SectionBadge>
          <h2 className="font-display text-[clamp(2.4rem,5vw,3.8rem)] font-extrabold leading-[1.06] tracking-[-0.035em] text-[#f5f5f7]">
            Your private AI copilot for{" "}
            <span className="bg-gradient-to-r from-[#ffb37a] via-[#ff5500] to-[#e63900] bg-clip-text text-transparent">
              interviews and meetings
            </span>
          </h2>
          <p className="mx-auto mt-4 max-w-xl text-[15px] leading-relaxed text-[#a1a1aa]">
            Meeting Flow listens, transcribes, and drafts answers in real time &mdash;
            while staying private and hidden from screen share.
          </p>
        </div>

        {/* ── The 8-Card Bento Grid ───────────────────────────────────────── */}
        <div className="mf-cascade mt-14 grid grid-cols-1 gap-4 lg:grid-cols-12">
          {/* Card 1: Universal Platform Compatibility (Col 1-6) */}
          <article className="group relative flex flex-col justify-between overflow-hidden rounded-[22px] border border-white/[0.06] bg-[#0c0c10] p-6 shadow-[0_16px_40px_rgba(0,0,0,0.7)] transition-all duration-300 hover:border-white/15 hover:bg-[#0e0e14] lg:col-span-6">
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 items-center">
              <div>
                <span className="flex size-8 items-center justify-center rounded-xl border border-brand-400/25 bg-brand-400/10 text-brand-300 shadow-sm">
                  <Layers className="size-4.5" />
                </span>
                <h3 className="mt-3.5 font-display text-[18px] font-bold leading-snug tracking-tight text-[#f5f5f7]">
                  Universal Platform Support
                </h3>
                <p className="mt-2 text-[12.5px] leading-relaxed text-[#98989f]">
                  Works seamlessly with Zoom, Google Meet, Teams, Slack, Discord, and Webex without bots.
                </p>
              </div>
              <OrbitingPlatformsVisual />
            </div>
          </article>

          {/* Card 2: Hybrid Speech-to-Text (Col 7-12) */}
          <article className="group relative flex flex-col justify-between overflow-hidden rounded-[22px] border border-white/[0.06] bg-[#0c0c10] p-6 shadow-[0_16px_40px_rgba(0,0,0,0.7)] transition-all duration-300 hover:border-white/15 hover:bg-[#0e0e14] lg:col-span-6">
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 items-center">
              <div>
                <span className="flex size-8 items-center justify-center rounded-xl border border-blue-500/25 bg-blue-500/10 text-blue-400 shadow-sm">
                  <AudioLines className="size-4.5" />
                </span>
                <h3 className="mt-3.5 font-display text-[18px] font-bold leading-snug tracking-tight text-[#f5f5f7]">
                  Hybrid Speech-to-Text
                </h3>
                <p className="mt-2 text-[12.5px] leading-relaxed text-[#98989f]">
                  Fast on-device transcription with cloud refinement for self-correcting transcripts.
                </p>
              </div>
              <HybridSTTVisual />
            </div>
          </article>

          {/* Card 3: Real-Time AI Responses (Col 1-8, Large Cockpit) */}
          <article className="group relative flex flex-col justify-between overflow-hidden rounded-[22px] border border-white/[0.06] bg-[#0c0c10] p-6 shadow-[0_16px_40px_rgba(0,0,0,0.7)] transition-all duration-300 hover:border-white/15 hover:bg-[#0e0e14] lg:col-span-8">
            <div className="grid grid-cols-1 gap-5 lg:grid-cols-[1fr_2.5fr] items-stretch">
              <div>
                <span className="flex size-8 items-center justify-center rounded-xl border border-amber-500/25 bg-amber-500/10 text-amber-300 shadow-sm">
                  <Sparkles className="size-4.5" />
                </span>
                <h3 className="mt-3 font-display text-[19px] font-bold tracking-tight text-[#f5f5f7]">
                  Real-Time AI Responses
                </h3>
                <p className="mt-2 text-[12.5px] leading-relaxed text-[#98989f]">
                  Tailored answer suggestions stream in seconds using your role, résumé, and live context.
                </p>
              </div>
              <RealTimeCoachingVisual />
            </div>
          </article>

          {/* Card 4: Invisible Overlay (Col 9-12) */}
          <article className="group relative flex flex-col justify-between overflow-hidden rounded-[22px] border border-white/[0.06] bg-[#0c0c10] p-6 shadow-[0_16px_40px_rgba(0,0,0,0.7)] transition-all duration-300 hover:border-white/15 hover:bg-[#0e0e14] lg:col-span-4">
            <div>
              <span className="flex size-8 items-center justify-center rounded-xl border border-purple-500/25 bg-purple-500/10 text-purple-400 shadow-sm">
                <EyeOff className="size-4.5" />
              </span>
              <h3 className="mt-3 font-display text-[18px] font-bold tracking-tight text-[#f5f5f7]">
                Invisible Overlay
              </h3>
              <p className="mt-2 text-[12.5px] leading-relaxed text-[#98989f]">
                A floating response panel hidden from screen share, with keyboard shortcuts for instant control.
              </p>
            </div>
            <div className="mt-5">
              <InvisibleOverlayVisual />
            </div>
          </article>

          {/* Card 5: Response Actions (Col 1-4) */}
          <article className="group relative flex flex-col justify-between overflow-hidden rounded-[22px] border border-white/[0.06] bg-[#0c0c10] p-6 shadow-[0_16px_40px_rgba(0,0,0,0.7)] transition-all duration-300 hover:border-white/15 hover:bg-[#0e0e14] lg:col-span-4">
            <div>
              <span className="flex size-8 items-center justify-center rounded-xl border border-indigo-500/25 bg-indigo-500/10 text-indigo-400 shadow-sm">
                <Sliders className="size-4.5" />
              </span>
              <h3 className="mt-3 font-display text-[18px] font-bold tracking-tight text-[#f5f5f7]">
                Response Actions
              </h3>
              <p className="mt-2 text-[12.5px] leading-relaxed text-[#98989f]">
                Steer every reply with quick actions like Elaborate, Give Example, and Next Point.
              </p>
            </div>
            <div className="mt-5">
              <ResponseActionsVisual />
            </div>
          </article>

          {/* Card 6: Session Reports & Local History (Col 5-12) */}
          <article className="group relative flex flex-col justify-between overflow-hidden rounded-[22px] border border-white/[0.06] bg-[#0c0c10] p-6 shadow-[0_16px_40px_rgba(0,0,0,0.7)] transition-all duration-300 hover:border-white/15 hover:bg-[#0e0e14] lg:col-span-8">
            <div className="grid grid-cols-1 gap-5 lg:grid-cols-[1fr_2.2fr] items-start">
              <div>
                <span className="flex size-8 items-center justify-center rounded-xl border border-amber-500/25 bg-amber-500/10 text-amber-400 shadow-sm">
                  <BarChart3 className="size-4.5" />
                </span>
                <h3 className="mt-3 font-display text-[19px] font-bold tracking-tight text-[#f5f5f7]">
                  Session Reports &amp; Local History
                </h3>
                <p className="mt-2 text-[12.5px] leading-relaxed text-[#98989f]">
                  Review reports after every session with full control over retention and deletion.
                </p>
              </div>
              <SessionReportsVisual />
            </div>
          </article>

          {/* Card 7: Mobile Sync (LAN) (Col 1-6) */}
          <article className="group relative flex flex-col justify-between overflow-hidden rounded-[22px] border border-white/[0.06] bg-[#0c0c10] p-6 shadow-[0_16px_40px_rgba(0,0,0,0.7)] transition-all duration-300 hover:border-white/15 hover:bg-[#0e0e14] lg:col-span-6">
            <div className="grid grid-cols-1 gap-4.5 sm:grid-cols-[1fr_1.35fr] items-center">
              <div>
                <span className="flex size-8 items-center justify-center rounded-xl border border-purple-500/25 bg-purple-500/10 text-purple-400 shadow-sm">
                  <Smartphone className="size-4.5" />
                </span>
                <h3 className="mt-3.5 font-display text-[18px] font-bold leading-snug tracking-tight text-[#f5f5f7]">
                  Mobile Sync (LAN)
                </h3>
                <p className="mt-2 text-[12.5px] leading-relaxed text-[#98989f]">
                  Mirror hints to your phone over your local network for a more discreet second screen.
                </p>
              </div>
              <div className="w-full">
                <MobileSyncVisual />
              </div>
            </div>
          </article>

          {/* Card 8: Privacy-First Architecture (Col 7-12) */}
          <article className="group relative flex flex-col justify-between overflow-hidden rounded-[22px] border border-white/[0.06] bg-[#0c0c10] p-6 shadow-[0_16px_40px_rgba(0,0,0,0.7)] transition-all duration-300 hover:border-white/15 hover:bg-[#0e0e14] lg:col-span-6">
            <div className="grid grid-cols-1 gap-4.5 sm:grid-cols-[1fr_1.35fr] items-center">
              <div>
                <span className="flex size-8 items-center justify-center rounded-xl border border-cyan-500/25 bg-cyan-500/10 text-cyan-400 shadow-sm">
                  <ShieldCheck className="size-4.5" />
                </span>
                <h3 className="mt-3.5 font-display text-[18px] font-bold leading-snug tracking-tight text-[#f5f5f7]">
                  Privacy-First Architecture
                </h3>
                <p className="mt-2 text-[12.5px] leading-relaxed text-[#98989f]">
                  Audio stays local by default, provider keys never live on the client, and failed AI runs are refunded automatically.
                </p>
              </div>
              <div className="w-full">
                <PrivacyArchitectureVisual />
              </div>
            </div>
          </article>
        </div>
      </div>
    </section>
  );
}
