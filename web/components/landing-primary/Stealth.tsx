import interviewerPortrait from "@/public/landing/interviewer-portrait.jpg";
import userPortrait from "@/public/landing/user-portrait.jpg";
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
import { SectionHeading } from "./SectionHeading";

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
    <div className="relative size-full overflow-hidden bg-[#000000]">
      <Image
        src={
          isInterviewer
            ? interviewerPortrait
            : userPortrait
        }
        alt={isInterviewer ? "Meeting host" : "You"}
        fill
        sizes="(max-width: 768px) 50vw, 360px"
        className="object-cover object-center transition-transform duration-700 hover:scale-105"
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
            animation: `mf-signal-pulse 0.9s ease-in-out infinite ${i * 0.15}s`,
          }}
        />
      ))}
    </span>
  );
}

function Tile({ person }: { person: Participant }) {
  return (
    <div className="group relative aspect-[16/10] overflow-hidden rounded-xl border border-white/[0.08] bg-[#000000] shadow-[0_8px_24px_rgba(0,0,0,0.8),inset_0_1px_0_rgba(255,255,255,0.03)]">
      <ParticipantVideo room={person.room} />

      {/* Realistic frosted glass name badge */}
      <span className="absolute bottom-2.5 left-2.5 flex items-center gap-1.5 rounded-lg border border-white/[0.08] bg-[#000000]/85 px-2.5 py-1 text-[11px] font-medium text-white shadow-sm backdrop-blur-md">
        {person.label}
      </span>

      {/* Live speaking audio indicator */}
      {person.speaking ? (
        <span className="absolute bottom-2.5 right-2.5 flex items-center justify-center rounded-lg border border-white/[0.05] bg-[#000000]/85 px-2 py-1 shadow-sm backdrop-blur-md">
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
    <div className="relative flex min-h-[174px] flex-col justify-between overflow-hidden rounded-xl border border-white/[0.08] bg-[#08080a] p-4 shadow-[0_4px_20px_-2px_rgba(0,0,0,0.3),inset_0_1px_0_rgba(255,255,255,0.025)] backdrop-blur-2xl">
      {/* Top subtle specular sheen */}
      <div
        aria-hidden="true"
        className="pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-transparent via-white/[0.08] to-transparent"
      />

      <div>
        <div className="flex items-center justify-between">
          <div className="flex items-center gap-2">
            <span className="flex size-5.5 items-center justify-center rounded-lg border border-white/[0.08] bg-white/[0.03] text-white shadow-sm">
              <Sparkles className="size-3 text-brand-300 animate-spin" style={{ animationDuration: "8s" }} />
            </span>
            <span className="font-display text-[13.5px] font-bold tracking-tight text-white">
              AI Response
            </span>
            <span className="inline-flex items-center gap-1 rounded-full border border-white/[0.08] bg-white/[0.03] px-2 py-0.5 font-badge text-[9.5px] font-semibold text-white">
              <span className="size-1 rounded-full bg-brand-400 animate-pulse" />
              Live HUD
            </span>
          </div>
          <button
            type="button"
            aria-label="Close response"
            className="flex size-7 items-center justify-center rounded-md text-ink-tertiary transition-colors hover:bg-white/10 hover:text-white active:scale-[0.96]"
          >
            <X className="size-3.5" />
          </button>
        </div>

        <p className="mt-2.5 text-[12.5px] leading-[1.65] text-ink font-medium text-pretty">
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
          className="inline-flex cursor-pointer items-center gap-1.5 rounded-lg border border-white/[0.08] bg-white/[0.03] px-3 py-1.5 text-[11px] font-medium text-ink-secondary shadow-sm transition-all hover:bg-white/[0.06] hover:border-white/[0.08] hover:text-white active:scale-[0.96]"
        >
          <Sparkles className="size-3 text-brand-300" />
          Elaborate
        </button>
        <button
          type="button"
          className="inline-flex cursor-pointer items-center gap-1.5 rounded-lg border border-white/[0.08] bg-white/[0.03] px-3 py-1.5 text-[11px] font-medium text-ink-secondary shadow-sm transition-all hover:bg-white/[0.06] hover:border-white/[0.08] hover:text-white active:scale-[0.96]"
        >
          <MessageSquare className="size-3 text-ink-tertiary" />
          Give example
        </button>
        <button
          type="button"
          className="inline-flex cursor-pointer items-center gap-1.5 rounded-lg border border-white/[0.08] bg-white/[0.03] px-3 py-1.5 text-[11px] font-medium text-ink-secondary shadow-sm transition-all hover:bg-white/[0.06] hover:border-white/[0.08] hover:text-white active:scale-[0.96]"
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
    <div className="relative flex min-h-[174px] flex-col justify-between overflow-hidden rounded-xl border border-dashed border-white/[0.12] bg-[#000000] p-4 backdrop-blur-md shadow-[inset_0_1px_0_rgba(255,255,255,0.025),inset_0_2px_8px_rgba(0,0,0,0.8)]">
      {/* Top Header of Excluded Ghost Frame */}
      <div className="flex items-center justify-between gap-2 border-b border-white/[0.08] pb-2">
        <div className="flex min-w-0 items-center gap-2">
          <div className="relative flex size-2">
            <span className="absolute inline-flex size-full animate-ping rounded-full bg-ok opacity-75" />
            <span className="relative inline-flex size-2 rounded-full bg-ok shadow-[0_0_6px_rgba(52,211,153,0.8)]" />
          </div>
          <span className="truncate font-mono text-[11px] font-semibold text-white">
            Excluded from capture
          </span>
        </div>
        <span className="inline-flex shrink-0 items-center gap-1 whitespace-nowrap rounded-md border border-ok/35 bg-ok/15 px-2 py-0.5 font-mono text-[10px] font-bold text-ok shadow-sm">
          <Check className="size-2.5" />
          Invisible
        </span>
      </div>

      {/* Center Visual Callout */}
      <div className="flex flex-col items-center justify-center py-2 text-center">
        <div className="relative mb-2 flex size-12 items-center justify-center rounded-2xl border border-white/[0.05] bg-[#0a0a0d] text-white shadow-[0_8px_20px_rgba(0,0,0,0.8)]">
          {/* Subtle radar ripple */}
          <span className="absolute inset-0 animate-ping rounded-2xl border border-white/[0.05] opacity-30" style={{ animationDuration: "3s" }} />
          <EyeOff className="size-5 text-ink-secondary" />
        </div>
        <p className="text-[13px] font-bold tracking-tight text-white">
          Overlay omitted from capture stream
        </p>
        <p className="mt-0.5 max-w-[260px] text-[11.5px] leading-tight text-ink-secondary">
          Excluded by the OS window compositor before conferencing software encodes the video
        </p>
      </div>

      {/* Bottom Telemetry Verification */}
      <div className="flex items-center justify-between gap-2 border-t border-white/[0.08] pt-2 font-mono text-[10px] text-ink-secondary">
        <span className="flex min-w-0 items-center gap-1.5 whitespace-nowrap">
          <Lock className="size-2.5 shrink-0 text-ok" />
          Only on your display
        </span>
        <span className="hidden whitespace-nowrap text-ink-tertiary @[30rem]:inline">No bots in the call</span>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   The meeting window replica
   ──────────────────────────────────────────────────────────────────────────── */

const PEOPLE: Participant[] = [
  { id: "interviewer", label: "Meeting host", room: "interviewer" },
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
      className={`@container overflow-hidden rounded-[22px] border bg-[#08080a] transition-all duration-300 ${
        lit
          ? "border-white/[0.08] shadow-[0_6px_24px_-2px_rgba(0,0,0,0.35),inset_0_1px_0_0_rgba(255,255,255,0.025)]"
          : "border-white/[0.05] shadow-[0_4px_20px_-2px_rgba(0,0,0,0.3),inset_0_1px_0_rgba(255,255,255,0.02)]"
      }`}
    >
      {/* ── Meeting Top Chrome ────────────────────────────────────────────── */}
      <div className="flex items-center gap-2 border-b border-white/[0.035] bg-white/[0.015] px-4 py-2.5">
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
        <span className="truncate text-[12px] font-semibold text-white">
          Product Strategy Interview
        </span>
        <span className="tabular ml-auto shrink-0 font-mono text-[11px] text-ink-secondary">
          22:47
        </span>
        <span className="flex shrink-0 items-center gap-1 text-ink-tertiary">
          <button type="button" aria-label="Chat" className="flex size-6 items-center justify-center rounded-md hover:bg-white/[0.06] hover:text-white transition-colors">
            <MessageSquare className="size-3.5" />
          </button>
          <button type="button" aria-label="View grid" className="flex size-6 items-center justify-center rounded-md hover:bg-white/[0.06] hover:text-white transition-colors">
            <LayoutGrid className="size-3.5" />
          </button>
          <button type="button" aria-label="More options" className="flex size-6 items-center justify-center rounded-md hover:bg-white/[0.06] hover:text-white transition-colors">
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
      <div className="flex items-center justify-between gap-2 border-t border-white/[0.035] bg-[#040406] px-2.5 py-2 text-ink-secondary @[30rem]:px-3.5">
        {/* Labels appear only when the window has room; below that the
            controls collapse to icons so Leave is never pushed out. */}
        <div className="flex min-w-0 items-center gap-0.5 text-[11px] @[30rem]:gap-1">
          <button
            type="button"
            className="inline-flex shrink-0 items-center gap-1.5 whitespace-nowrap rounded-lg px-2 py-1.5 text-ink-secondary transition-colors hover:bg-white/[0.06] hover:text-white @[30rem]:px-2.5"
            aria-label="Mute"
          >
            <Mic className="size-3.5 shrink-0" />
            <span className="hidden @[30rem]:inline">Mute</span>
          </button>
          <button
            type="button"
            className="inline-flex shrink-0 items-center gap-1.5 whitespace-nowrap rounded-lg px-2 py-1.5 text-ink-secondary transition-colors hover:bg-white/[0.06] hover:text-white @[30rem]:px-2.5"
            aria-label="Stop Video"
          >
            <Video className="size-3.5 shrink-0" />
            <span className="hidden @[30rem]:inline">Stop Video</span>
          </button>
          <button
            type="button"
            className="inline-flex shrink-0 items-center gap-1.5 whitespace-nowrap rounded-lg px-2 py-1.5 text-ink-secondary transition-colors hover:bg-white/[0.06] hover:text-white @[30rem]:px-2.5"
            aria-label="Share"
          >
            <ScreenShare className="size-3.5 shrink-0" />
            <span className="hidden @[30rem]:inline">Share</span>
          </button>
          <button
            type="button"
            className="inline-flex shrink-0 items-center gap-1.5 whitespace-nowrap rounded-lg px-2 py-1.5 text-ink-secondary transition-colors hover:bg-white/[0.06] hover:text-white @[30rem]:px-2.5"
            aria-label="More"
          >
            <MoreHorizontal className="size-3.5 shrink-0" />
            <span className="hidden @[30rem]:inline">More</span>
          </button>
        </div>
        <button
          type="button"
          className="inline-flex shrink-0 items-center gap-1.5 whitespace-nowrap rounded-full bg-gradient-to-r from-red-600 to-rose-600 px-3 py-1 text-[11px] font-semibold text-white shadow-[0_2px_12px_rgba(225,29,72,0.4)] transition-all hover:brightness-110 active:scale-[0.96]"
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
              ? "border-white/[0.08] bg-white/[0.04] text-white shadow-sm"
              : "border-white/[0.05] bg-white/[0.02] text-ink-secondary"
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
            ? "border-white/[0.08] bg-white/[0.03] text-white"
            : "border-white/[0.05] bg-white/[0.015] text-ink-tertiary"
        }`}
      >
        <span
          className={`size-1.5 rounded-full ${
            lit ? "bg-ok shadow-[0_0_6px_#34d399] animate-pulse" : "bg-ink-tertiary"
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
            className="absolute inset-0 rounded-full border border-white/[0.08] bg-white/[0.02] opacity-75 animate-pulse"
          />
          <span
            className="absolute -inset-2 rounded-full border border-white/[0.04] bg-white/[0.01] animate-pulse"
            style={{ animationDuration: "3s" }}
          />

          {/* Rotating Dashed Perimeter Ring */}
          <div
            className="absolute -inset-1 rounded-full border border-dashed border-zinc-800/80 animate-orbit"
          />

          {/* Core Shield Circular Glass Disc */}
          <div className="relative flex size-16 items-center justify-center rounded-full border border-zinc-800 bg-gradient-to-b from-[#18181b] to-[#08080a] shadow-[0_4px_16px_rgba(0,0,0,0.35)] transition-transform duration-300 group-hover:scale-105">
            <ShieldCheck className="size-7 text-white drop-shadow-sm" />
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
      className="relative isolate scroll-mt-24 overflow-hidden border-b border-white/[0.035] bg-[#000000] px-6 py-24 md:px-10"
    >
      {/* ── Subtle Ambient Background Lighting ────────────────────────────── */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="absolute left-1/2 top-0 h-[450px] w-[850px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.08),transparent_70%)]" />
        <div className="absolute inset-0 bg-lattice opacity-20" />
      </div>

      <div className="mx-auto max-w-content">
        {/* ── Header ──────────────────────────────────────────────────────── */}
        <SectionHeading
          badge="Stealth mode"
          title="Visible to you."
          accent="Invisible to the call."
          description="The AI overlay stays right in your line of sight on your monitor, while the operating system excludes it from screen shares, window captures, and recordings."
        />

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
              title="What the call sees"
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
