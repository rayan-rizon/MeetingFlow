import Image from "next/image";
import {
  ArrowRight,
  Check,
  EyeOff,
  Lock,
  MessageSquare,
  Mic,
  Monitor,
  MonitorUp,
  MoreHorizontal,
  PhoneOff,
  ScreenShare,
  ShieldCheck,
  Sparkles,
  Video,
  LayoutGrid,
  X,
  type LucideIcon,
} from "lucide-react";
import { SectionBadge } from "./SectionBadge";

/* ────────────────────────────────────────────────────────────────────────────
   Participant tile with high-res real photographic portraits
   ──────────────────────────────────────────────────────────────────────────── */

type Participant = {
  id: string;
  label: string;
  room: "interviewer" | "you";
  speaking?: boolean;
};

function ParticipantVideo({ room }: { room: Participant["room"] }) {
  const isInterviewer = room === "interviewer";

  return (
    <div className="relative size-full overflow-hidden bg-[#15141c]">
      <Image
        src={
          isInterviewer
            ? "/landing/interviewer-portrait.jpg"
            : "/landing/user-portrait.jpg"
        }
        alt={isInterviewer ? "Interviewer" : "You"}
        fill
        sizes="(max-width: 768px) 50vw, 360px"
        className="object-cover object-center transition-transform duration-700 hover:scale-105"
        priority
      />
      {/* Subtle vignette for realistic webcam screen lighting */}
      <div className="pointer-events-none absolute inset-0 bg-gradient-to-t from-black/60 via-transparent to-black/20" />
      <div className="pointer-events-none absolute inset-0 shadow-[inset_0_0_24px_rgba(0,0,0,0.5)]" />
    </div>
  );
}

/** Audio wave signal indicator for active speaking participant */
function SignalBars() {
  return (
    <span className="flex h-3.5 items-end gap-[2px]" aria-hidden="true">
      {[5, 11, 14, 9].map((h, i) => (
        <span
          key={i}
          className="w-[2.5px] rounded-[1px] bg-[#34d399] shadow-[0_0_8px_rgba(52,211,153,0.9)]"
          style={{
            height: `${h}px`,
            animation: `mf-hero-bounce 0.9s ease-in-out infinite ${i * 0.15}s`,
          }}
        />
      ))}
    </span>
  );
}

function Tile({ person }: { person: Participant }) {
  return (
    <div className="group relative aspect-[16/10] overflow-hidden rounded-xl border border-white/[0.1] bg-[#0c0c10] shadow-[0_4px_16px_rgba(0,0,0,0.6),0_1px_0_rgba(255,255,255,0.06)_inset]">
      <ParticipantVideo room={person.room} />

      {/* Realistic frosted glass name badge */}
      <span className="absolute bottom-2.5 left-2.5 flex items-center gap-1.5 rounded-lg border border-white/[0.1] bg-[#000000]/75 px-2.5 py-1 text-[11px] font-medium text-[#f5f5f7] shadow-sm backdrop-blur-md">
        {person.label}
      </span>

      {/* Live speaking audio indicator */}
      {person.speaking ? (
        <span className="absolute bottom-2.5 right-2.5 flex items-center justify-center rounded-lg border border-white/[0.08] bg-[#000000]/75 px-2 py-1 shadow-sm backdrop-blur-md">
          <SignalBars />
        </span>
      ) : null}
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   The floating AI Response overlay card matching reference images
   ──────────────────────────────────────────────────────────────────────────── */

function AnswerOverlay() {
  return (
    <div className="relative flex min-h-[174px] flex-col justify-between overflow-hidden rounded-xl border border-brand-400/30 bg-gradient-to-b from-[#181822]/98 via-[#111116]/98 to-[#0b0b0e] p-4 shadow-[0_16px_40px_rgba(0,0,0,0.85),0_0_24px_rgba(255,85,0,0.08),0_1px_0_rgba(255,255,255,0.08)_inset] backdrop-blur-2xl">
      {/* Top subtle golden specular sheen */}
      <div
        aria-hidden="true"
        className="pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-transparent via-brand-400/50 to-transparent"
      />

      <div>
        <div className="flex items-center justify-between">
          <div className="flex items-center gap-2">
            <span className="flex size-5.5 items-center justify-center rounded-lg border border-brand-400/30 bg-brand-400/15 text-brand-300 shadow-[0_0_10px_rgba(255,85,0,0.2)]">
              <Sparkles className="size-3 text-brand-300 animate-spin" style={{ animationDuration: "8s" }} />
            </span>
            <span className="font-display text-[13.5px] font-bold tracking-tight text-ink">
              AI Response
            </span>
            <span className="inline-flex items-center gap-1 rounded-full border border-brand-400/25 bg-brand-400/[0.08] px-2 py-0.5 font-badge text-[9.5px] font-semibold text-brand-300">
              <span className="size-1 rounded-full bg-brand-400 animate-pulse" />
              Live HUD
            </span>
          </div>
          <button
            type="button"
            aria-label="Close response"
            className="flex size-5 items-center justify-center rounded-md text-ink-tertiary transition-colors hover:bg-white/10 hover:text-ink"
          >
            <X className="size-3.5" />
          </button>
        </div>

        <p className="mt-2.5 text-[12.5px] leading-[1.65] text-ink-secondary">
          At Northwind, I led the migration of our billing system to a modern
          architecture. I coordinated across finance, engineering, and operations
          to ensure a smooth rollout with zero disruption.
          <span className="mf-caret ml-1 inline-block h-3.5 w-0.5 bg-brand-300 align-middle shadow-[0_0_8px_rgba(255,85,0,0.9)]" />
        </p>
      </div>

      {/* Realistic action modifier chips */}
      <div className="mt-3.5 flex flex-wrap items-center gap-2">
        <button
          type="button"
          className="inline-flex cursor-pointer items-center gap-1.5 rounded-lg border border-white/[0.04] bg-white/[0.025] px-3 py-1.5 text-[11px] font-medium text-ink shadow-sm transition-all hover:bg-white/[0.06] hover:border-white/[0.1] active:scale-95"
        >
          <Sparkles className="size-3 text-brand-300" />
          Elaborate
        </button>
        <button
          type="button"
          className="inline-flex cursor-pointer items-center gap-1.5 rounded-lg border border-white/[0.04] bg-white/[0.025] px-3 py-1.5 text-[11px] font-medium text-ink-secondary shadow-sm transition-all hover:bg-white/[0.06] hover:border-white/[0.1] hover:text-ink active:scale-95"
        >
          <MessageSquare className="size-3 text-ink-tertiary" />
          Give example
        </button>
        <button
          type="button"
          className="inline-flex cursor-pointer items-center gap-1.5 rounded-lg border border-white/[0.04] bg-white/[0.025] px-3 py-1.5 text-[11px] font-medium text-ink-secondary shadow-sm transition-all hover:bg-white/[0.06] hover:border-white/[0.1] hover:text-ink active:scale-95"
        >
          <ArrowRight className="size-3 text-ink-tertiary" />
          Next point
        </button>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Enhanced Excluded View in Shared Screen Window (High-Tech Ghost Frame)
   ──────────────────────────────────────────────────────────────────────────── */

function ExcludedOverlaySlot() {
  return (
    <div className="relative flex min-h-[174px] flex-col justify-between overflow-hidden rounded-xl border border-dashed border-white/[0.12] bg-gradient-to-b from-white/[0.02] to-transparent p-4 backdrop-blur-md shadow-inner">
      {/* Top Header of Excluded Ghost Frame */}
      <div className="flex items-center justify-between border-b border-white/[0.06] pb-2">
        <div className="flex items-center gap-2">
          <div className="relative flex size-2">
            <span className="absolute inline-flex size-full animate-ping rounded-full bg-ok opacity-75" />
            <span className="relative inline-flex size-2 rounded-full bg-ok shadow-[0_0_6px_rgba(52,211,153,0.8)]" />
          </div>
          <span className="font-mono text-[11px] font-semibold text-ink-secondary">
            Capture-Excluded Zone
          </span>
        </div>
        <span className="inline-flex items-center gap-1 rounded-md border border-ok/30 bg-ok/10 px-2 py-0.5 font-mono text-[10px] font-bold text-ok shadow-sm">
          <Check className="size-2.5" />
          100% Invisible to call
        </span>
      </div>

      {/* Center Visual Callout */}
      <div className="flex flex-col items-center justify-center py-2 text-center">
        <div className="relative mb-2 flex size-12 items-center justify-center rounded-2xl border border-white/[0.12] bg-gradient-to-b from-[#181820] to-[#0e0e14] text-ink-secondary shadow-[0_8px_20px_rgba(0,0,0,0.6)]">
          {/* Subtle radar ripple */}
          <span className="absolute inset-0 animate-ping rounded-2xl border border-white/[0.06] opacity-30" style={{ animationDuration: "3s" }} />
          <EyeOff className="size-5 text-ink-secondary" />
        </div>
        <p className="text-[13px] font-semibold tracking-tight text-ink">
          Overlay omitted from capture stream
        </p>
        <p className="mt-0.5 max-w-[260px] text-[11.5px] leading-tight text-ink-tertiary">
          Excluded by the OS window compositor before conferencing software encodes the video
        </p>
      </div>

      {/* Bottom Telemetry Verification */}
      <div className="flex items-center justify-between border-t border-white/[0.06] pt-2 font-mono text-[10px] text-ink-tertiary">
        <span className="flex items-center gap-1.5">
          <Lock className="size-2.5 text-ok" />
          Private to your display only
        </span>
        <span className="text-ink-faint">Zero bots present</span>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   The meeting window replica
   ──────────────────────────────────────────────────────────────────────────── */

const PEOPLE: Participant[] = [
  { id: "interviewer", label: "Interviewer", room: "interviewer" },
  { id: "you", label: "You", room: "you", speaking: true },
];

function MeetingWindow({
  slot,
  lit,
}: {
  slot: React.ReactNode;
  lit: boolean;
}) {
  return (
    <div
      className={`overflow-hidden rounded-[22px] border bg-[#0b0b0f] transition-all duration-300 ${
        lit
          ? "border-white/[0.14] shadow-[0_28px_65px_-18px_rgba(0,0,0,0.95),0_1px_0_rgba(255,255,255,0.06)_inset]"
          : "border-white/[0.08] shadow-[0_24px_60px_-20px_rgba(0,0,0,0.9),0_1px_0_rgba(255,255,255,0.04)_inset]"
      }`}
    >
      {/* ── Meeting Top Chrome ────────────────────────────────────────────── */}
      <div className="flex items-center gap-2 border-b border-white/[0.06] bg-white/[0.02] px-4 py-2.5">
        <div className="flex items-center gap-1.5">
          <ShieldCheck
            className={`size-3.5 shrink-0 ${lit ? "text-ok" : "text-ink-tertiary"}`}
          />
          <span
            aria-hidden="true"
            className={`size-1.5 shrink-0 rounded-full ${
              lit ? "bg-ok shadow-[0_0_6px_rgba(52,211,153,0.9)] animate-pulse" : "bg-ok/60"
            }`}
          />
        </div>
        <span className="truncate text-[12px] font-medium text-ink-secondary">
          Product Strategy Interview
        </span>
        <span className="tabular ml-auto shrink-0 font-mono text-[11px] text-ink-tertiary">
          22:47
        </span>
        <span className="flex shrink-0 items-center gap-1 text-ink-tertiary">
          <button type="button" aria-label="Chat" className="flex size-6 items-center justify-center rounded-md hover:bg-white/[0.08] hover:text-ink transition-colors">
            <MessageSquare className="size-3.5" />
          </button>
          <button type="button" aria-label="View grid" className="flex size-6 items-center justify-center rounded-md hover:bg-white/[0.08] hover:text-ink transition-colors">
            <LayoutGrid className="size-3.5" />
          </button>
          <button type="button" aria-label="More options" className="flex size-6 items-center justify-center rounded-md hover:bg-white/[0.08] hover:text-ink transition-colors">
            <MoreHorizontal className="size-3.5" />
          </button>
        </span>
      </div>

      {/* ── Video Stage ──────────────────────────────────────────────────── */}
      <div className="p-3 sm:p-3.5">
        <div className="grid grid-cols-2 gap-2.5">
          {PEOPLE.map((person) => (
            <Tile key={person.id} person={person} />
          ))}
        </div>

        {/* Floating AI Overlay or Enhanced Excluded Slot */}
        <div className="mt-3 flex min-h-[174px] flex-col justify-center">
          {slot}
        </div>
      </div>

      {/* ── Bottom Control Bar ───────────────────────────────────────────── */}
      <div className="flex items-center justify-between border-t border-white/[0.06] bg-[#07070a] px-3.5 py-2 text-ink-secondary">
        <div className="flex items-center gap-1 sm:gap-1.5 text-[11px]">
          <button
            type="button"
            className="inline-flex shrink-0 items-center gap-1.5 whitespace-nowrap rounded-lg px-2.5 py-1.5 text-ink-secondary transition-all hover:bg-white/[0.08] hover:text-ink"
          >
            <Mic className="size-3.5 shrink-0" />
            <span>Mute</span>
          </button>
          <button
            type="button"
            className="inline-flex shrink-0 items-center gap-1.5 whitespace-nowrap rounded-lg px-2.5 py-1.5 text-ink-secondary transition-all hover:bg-white/[0.08] hover:text-ink"
          >
            <Video className="size-3.5 shrink-0" />
            <span>Stop Video</span>
          </button>
          <button
            type="button"
            className="inline-flex shrink-0 items-center gap-1.5 whitespace-nowrap rounded-lg px-2.5 py-1.5 text-ink-secondary transition-all hover:bg-white/[0.08] hover:text-ink"
          >
            <ScreenShare className="size-3.5 shrink-0" />
            <span>Share</span>
          </button>
          <button
            type="button"
            className="inline-flex shrink-0 items-center gap-1.5 whitespace-nowrap rounded-lg px-2.5 py-1.5 text-ink-secondary transition-all hover:bg-white/[0.08] hover:text-ink"
          >
            <MoreHorizontal className="size-3.5 shrink-0" />
            <span>More</span>
          </button>
        </div>
        <button
          type="button"
          className="inline-flex shrink-0 items-center gap-1.5 whitespace-nowrap rounded-full bg-gradient-to-r from-red-600 to-rose-600 px-3.5 py-1 text-[11px] font-semibold text-white shadow-[0_2px_12px_rgba(225,29,72,0.4)] transition-all hover:brightness-110 active:scale-95"
        >
          <PhoneOff className="size-3 shrink-0" />
          <span>Leave</span>
        </button>
      </div>
    </div>
  );
}

function ScreenLabel({
  icon: Icon,
  title,
  status,
  lit,
}: {
  icon: LucideIcon;
  title: string;
  status: string;
  lit: boolean;
}) {
  return (
    <figcaption className="mb-4 flex flex-wrap items-center justify-between gap-3">
      <div className="flex items-center gap-3">
        <span
          className={`flex size-10 shrink-0 items-center justify-center rounded-xl border transition-all duration-300 ${
            lit
              ? "border-brand-400/35 bg-brand-400/10 text-brand-300 shadow-[0_0_20px_rgba(255,85,0,0.18)]"
              : "border-white/[0.1] bg-white/[0.04] text-ink-secondary"
          }`}
        >
          <Icon className="size-4.5" />
        </span>
        <span className="font-display text-[17px] font-bold tracking-tight text-ink">
          {title}
        </span>
      </div>

      <span
        className={`inline-flex items-center gap-1.5 rounded-full border px-3 py-1 text-[11.5px] font-semibold backdrop-blur-md transition-colors ${
          lit
            ? "border-brand-400/35 bg-brand-400/[0.08] text-brand-300 shadow-[0_0_12px_rgba(255,85,0,0.1)]"
            : "border-white/[0.1] bg-white/[0.03] text-ink-tertiary"
        }`}
      >
        <span
          className={`size-1.5 rounded-full ${
            lit ? "bg-brand-400 shadow-[0_0_6px_rgba(255,85,0,0.9)] animate-pulse" : "bg-ink-tertiary"
          }`}
        />
        {status}
      </span>
    </figcaption>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Animated Exclusion Medallion (High Fidelity Motion & Optics)
   ──────────────────────────────────────────────────────────────────────────── */

function AnimatedExclusionMedallion() {
  return (
    <div
      aria-hidden="true"
      className="flex flex-col items-center justify-center gap-4 lg:pt-36 select-none"
    >
      <div className="flex items-center gap-3 lg:flex-row">
        {/* Left Animated Traveling Stream Line */}
        <div className="relative hidden w-20 sm:block overflow-hidden">
          <div className="flex items-center justify-between text-brand-400/40 text-xs font-mono select-none tracking-widest">
            <span>&larr;</span>
            <span>&middot;&middot;&middot;&middot;&middot;&middot;</span>
          </div>
          {/* Traveling glow particle */}
          <span className="absolute top-1/2 -translate-y-1/2 size-1.5 rounded-full bg-brand-300 shadow-[0_0_8px_rgba(255,85,0,0.9)] animate-flow-left" />
        </div>

        {/* Center Glowing Shield with Concentric Radar Pulse Rings */}
        <div className="relative group flex size-20 items-center justify-center">
          {/* Animated Pulse Waves */}
          <span
            className="absolute inset-0 rounded-full border border-brand-400/30 bg-brand-400/[0.06] opacity-75 animate-pulse"
          />
          <span
            className="absolute -inset-2 rounded-full border border-brand-400/15 bg-brand-400/[0.02] animate-pulse"
            style={{ animationDuration: "3s" }}
          />

          {/* Rotating Dashed Perimeter Ring */}
          <div
            className="absolute -inset-1 rounded-full border border-dashed border-brand-400/35 animate-orbit"
          />

          {/* Core Shield Circular Glass Disc */}
          <div className="relative flex size-16 items-center justify-center rounded-full border border-brand-400/50 bg-gradient-to-b from-[#1e1710] via-[#130f0a] to-[#0a0805] shadow-[0_0_28px_rgba(255,85,0,0.25)] transition-transform duration-300 group-hover:scale-105">
            <ShieldCheck className="size-7 text-brand-400 drop-shadow-[0_0_10px_rgba(255,85,0,0.6)]" />
          </div>
        </div>

        {/* Right Animated Traveling Stream Line */}
        <div className="relative hidden w-20 sm:block overflow-hidden">
          <div className="flex items-center justify-between text-brand-400/40 text-xs font-mono select-none tracking-widest">
            <span>&middot;&middot;&middot;&middot;&middot;&middot;</span>
            <span>&rarr;</span>
          </div>
          {/* Traveling glow particle */}
          <span className="absolute top-1/2 -translate-y-1/2 size-1.5 rounded-full bg-brand-300 shadow-[0_0_8px_rgba(255,85,0,0.9)] animate-flow-right" />
        </div>
      </div>

      <div className="max-w-[13rem] text-center">
        <p className="font-display text-[14.5px] font-bold leading-tight text-brand-300 drop-shadow-[0_0_10px_rgba(255,85,0,0.25)]">
          Capture-excluded overlay
        </p>
        <p className="mt-1 font-mono text-[11px] uppercase tracking-wider text-ink-tertiary">
          Removed before sharing
        </p>
      </div>
    </div>
  );
}

export function Stealth() {
  return (
    <section
      id="stealth"
      className="relative isolate scroll-mt-24 overflow-hidden border-b border-white/[0.06] bg-[#07070a] px-6 py-24 md:px-10"
    >
      {/* ── Subtle Ambient Background Lighting ────────────────────────────── */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="absolute left-1/2 top-0 h-[400px] w-[800px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.03),transparent_70%)]" />
        <div className="absolute inset-0 bg-lattice opacity-20" />
      </div>

      <div className="mx-auto max-w-content">
        {/* ── Header ──────────────────────────────────────────────────────── */}
        <div className="mf-enter mx-auto max-w-2xl text-center">
          <SectionBadge className="mb-4">Stealth Mode</SectionBadge>

          <h2 className="font-display text-[clamp(2.2rem,4.5vw,3.4rem)] font-extrabold leading-[1.04] tracking-[-0.035em] text-[#f5f5f7]">
            The same screen,{" "}
            <span className="bg-gradient-to-r from-[#ff8a65] via-[#ff7043] to-[#f4511e] bg-clip-text text-transparent">
              twice
            </span>
          </h2>
          <p className="mx-auto mt-4 max-w-lg text-[15px] leading-relaxed text-[#98989f]">
            The AI overlay appears on your display, but is excluded from screen shares
            and recordings at the operating-system level.
          </p>
        </div>

        {/* ── The Side-by-Side Visual Comparison ──────────────────────────── */}
        <div className="mf-cascade mt-14 grid items-start gap-8 lg:grid-cols-[minmax(0,1fr)_auto_minmax(0,1fr)] lg:gap-6">
          {/* 01: Your display (Visible to you) */}
          <figure>
            <ScreenLabel
              icon={Monitor}
              title="Your display"
              status="Overlay visible to you"
              lit
            />
            <MeetingWindow lit slot={<AnswerOverlay />} />
          </figure>

          {/* 02: Center Animated Exclusion Medallion */}
          <AnimatedExclusionMedallion />

          {/* 03: Shared screen / recording (Enhanced Excluded UI) */}
          <figure>
            <ScreenLabel
              icon={MonitorUp}
              title="Shared screen / recording"
              status="Overlay removed"
              lit={false}
            />
            <MeetingWindow
              lit={false}
              slot={<ExcludedOverlaySlot />}
            />
          </figure>
        </div>
      </div>
    </section>
  );
}
