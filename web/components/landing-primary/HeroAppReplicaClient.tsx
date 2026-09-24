"use client";

import { useState, useSyncExternalStore } from "react";
import {
  AlignLeft,
  ArrowRight,
  AudioLines,
  Camera,
  ChevronDown,
  ChevronRight,
  Copy,
  Eye,
  Lightbulb,
  Play,
  Plus,
  Search,
  Settings,
  Sparkles,
  Trash2,
  User,
  Briefcase,
  TrendingUp,
  type LucideIcon,
} from "lucide-react";
import { BorderBeam } from "border-beam";
import { ThinkingOrb } from "thinking-orbs";

type ScenarioId = "interview" | "sales" | "client";

interface Scenario {
  id: ScenarioId;
  label: string;
  icon: LucideIcon;
  contextTag: string;
  speakerHistory: {
    speaker: string;
    time: string;
    text: string;
    isRecent?: boolean;
  }[];
  question: string;
  responseHtml: string;
  expandedText?: string;
  chips: string[];
}

const SCENARIOS: Scenario[] = [
  {
    id: "interview",
    label: "Job Interview",
    icon: User,
    contextTag: "Technical Leadership",
    speakerHistory: [
      {
        speaker: "Interviewer",
        time: "1m ago",
        text: "Before we discuss architecture — how does this scale compare to your previous workload?",
      },
      {
        speaker: "Interviewer",
        time: "13s ago",
        text: "And what did last quarter's database migration actually cost in terms of downtime?",
        isRecent: true,
      },
    ],
    question: "What did last quarter's database migration actually cost in terms of downtime?",
    responseHtml:
      "Migration ran <strong class='text-white font-semibold'>three weeks over</strong> on a fixed-fee contract, so billing was unchanged. It cut reconciliation from <strong class='text-brand-300 font-semibold'>four days to six hours</strong> and has maintained <strong class='text-emerald-400 font-semibold'>99.97% uptime</strong> since cutover.",
    expandedText:
      "We executed an active-active PostgreSQL replica switchover during off-peak hours with dual writes. Peak query latency dropped by 38% while zero client transactions were lost.",
    chips: ["Elaborate", "Architecture Details", "Give Metric"],
  },
  {
    id: "sales",
    label: "Sales Call",
    icon: TrendingUp,
    contextTag: "Enterprise Prospect",
    speakerHistory: [
      {
        speaker: "Prospect VP",
        time: "45s ago",
        text: "We really like the transcription, but our company has a strict security policy against AI bots joining Zoom.",
      },
      {
        speaker: "Prospect VP",
        time: "10s ago",
        text: "How does your stealth mode prevent attendees or compliance monitors from seeing the assistant?",
        isRecent: true,
      },
    ],
    question: "How does your stealth mode prevent attendees or compliance monitors from seeing the assistant?",
    responseHtml:
      "Meeting Flow requires <strong class='text-white font-semibold'>zero bots</strong> in your attendee list. Audio is captured directly via system loopback, and the HUD operates as a <strong class='text-brand-300 font-semibold'>hardware-excluded overlay</strong> that native screen sharing (Zoom, Teams, Meet) completely filters out.",
    expandedText:
      "Because no third-party recording bot is injected into the call, no attendee notifications or recording badges appear, preserving full conversational authenticity.",
    chips: ["Security Proof", "Compare to Otter", "On-Device Mode"],
  },
  {
    id: "client",
    label: "Client Sync",
    icon: Briefcase,
    contextTag: "Executive Review",
    speakerHistory: [
      {
        speaker: "Client Director",
        time: "2m ago",
        text: "We are reviewing our Q4 vendor allocations and need a status check on deliverable deadlines.",
      },
      {
        speaker: "Client Director",
        time: "18s ago",
        text: "Can we guarantee delivery before November 15 if the security audit takes two extra weeks?",
        isRecent: true,
      },
    ],
    question: "Can we guarantee delivery before November 15 if the security audit takes two extra weeks?",
    responseHtml:
      "Yes — our engineering sprints include an allocated <strong class='text-brand-300 font-semibold'>two-week security buffer</strong>. Current team velocity is <strong class='text-emerald-400 font-semibold'>14% ahead of schedule</strong>, ensuring deployment remains on track for <strong class='text-white font-semibold'>November 10</strong>.",
    expandedText:
      "Core milestones for authentication and data encryption were completed in sprint 3, meaning the auditor can test in staging without blocking the production pipeline.",
    chips: ["Show Timeline", "Risk Buffer", "Next Deliverables"],
  },
];

function KeyChip({ children }: { children: string }) {
  return <span className="mf-kbd">{children}</span>;
}

function OverlayIconButton({
  icon: Icon,
  hideOnMobile = false,
}: {
  icon: LucideIcon;
  hideOnMobile?: boolean;
}) {
  return (
    <span
      className={`${
        hideOnMobile ? "hidden sm:flex" : "flex"
      } size-8 items-center justify-center rounded-full bg-white/[0.06] text-ink-tertiary transition-colors hover:bg-white/[0.12] hover:text-ink cursor-pointer`}
    >
      <Icon className="size-[13px]" />
    </span>
  );
}

const emptySubscribe = () => () => {};

export function HeroAppReplicaClient() {
  const mounted = useSyncExternalStore(
    emptySubscribe,
    () => true,
    () => false
  );
  const [isElaborated, setIsElaborated] = useState(false);

  const scenario = SCENARIOS[0];

  const overlayPanelContent = (
    <div className="relative overflow-hidden rounded-[24px] border border-white/[0.05] bg-[#08080a] shadow-[0_8px_36px_-4px_rgba(0,0,0,0.4)] backdrop-blur-2xl">
      {/* Top Window Chrome */}
      <div className="flex items-center justify-between border-b border-white/[0.035] bg-white/[0.015] px-5 py-3.5">
        <div className="flex items-center gap-2.5">
          <span className="relative flex size-2.5">
            <span className="absolute inline-flex size-full animate-ping rounded-full bg-emerald-400 opacity-75" />
            <span className="relative inline-flex size-2.5 rounded-full bg-emerald-400 shadow-[0_0_8px_rgba(52,211,153,0.9)]" />
          </span>
          <span className="text-[13.5px] font-semibold text-ink">
            Listening to meeting
          </span>
          <span className="ml-2 hidden rounded-md border border-white/[0.04] bg-white/[0.02] px-2 py-0.5 font-mono text-[10.5px] text-ink-tertiary sm:inline-block">
            {scenario.contextTag}
          </span>
        </div>

        <div className="flex items-center gap-1.5" aria-hidden="true">
          <OverlayIconButton icon={Eye} />
          <OverlayIconButton icon={Search} />
          <OverlayIconButton icon={Trash2} hideOnMobile />
          <OverlayIconButton icon={Copy} hideOnMobile />
          <OverlayIconButton icon={Camera} hideOnMobile />
        </div>
      </div>

      <div className="flex min-h-[340px] flex-col gap-5 p-5 md:flex-row md:p-6">
        {/* ── Left Side: Live Meeting Transcript ───────────────────────── */}
        <div className="flex flex-1 flex-col justify-between">
          <div className="flex-1 space-y-3.5">
            {scenario.speakerHistory.map((message) => (
              <div
                key={message.text}
                className="flex flex-col items-start gap-1.5 transition-all duration-300"
              >
                <span className="flex items-center gap-1.5 pl-1 font-mono text-[10px] font-bold uppercase tracking-[0.14em] text-info">
                  <span className="flex size-4 items-center justify-center rounded-full bg-info/20">
                    <User className="size-2.5 text-info" />
                  </span>
                  {message.speaker}
                  <span className="font-sans font-medium normal-case tracking-normal text-ink-faint">
                    {message.time}
                  </span>
                </span>
                <p
                  className={`max-w-[95%] rounded-2xl border px-4 py-3 text-sm leading-relaxed transition-all duration-300 ${
                    message.isRecent
                      ? "border-info/20 bg-info/[0.06] text-ink shadow-[0_0_15px_rgba(56,189,248,0.04)]"
                      : "border-white/[0.04] bg-white/[0.015] text-ink-secondary"
                  }`}
                >
                  {message.text}
                </p>
              </div>
            ))}
          </div>

          {/* Transcribing state with ThinkingOrb */}
          <div className="mt-4 flex flex-wrap items-center justify-between gap-2 border-t border-white/[0.035] pt-3 pl-1">
            <div className="flex items-center gap-2.5 shrink-0">
              {mounted ? (
                <ThinkingOrb state="listening" size={20} theme="dark" />
              ) : (
                <span className="size-2 rounded-full bg-brand-400 animate-pulse" />
              )}
              <span className="font-mono text-xs font-medium text-brand-300 whitespace-nowrap">
                Transcribing speech in real-time…
              </span>
            </div>
            <span className="hidden font-mono text-[10.5px] text-ink-faint sm:inline truncate">
              Zero audio sent to unencrypted relays
            </span>
          </div>
        </div>

        {/* ── Right Side: Live AI Response HUD ─────────────────────────── */}
        <div className="w-full md:w-[48%]">
          <div className="relative flex h-full flex-col justify-between overflow-hidden rounded-2xl border border-white/[0.05] bg-[#050507] p-4.5 shadow-[0_4px_20px_-2px_rgba(0,0,0,0.3)] backdrop-blur-xl">
            <div>
              {/* HUD Header */}
              <div className="mb-3 flex items-center justify-between">
                <div className="flex items-center gap-2">
                  <Sparkles className="size-3.5 text-brand-400" />
                  <span className="font-badge text-[12px] font-bold text-white">
                    AI Copilot
                  </span>
                </div>
                <div className="inline-flex items-center gap-1.5 rounded-full border border-white/[0.08] bg-white/[0.03] px-2.5 py-0.5 font-badge text-[10px] font-semibold text-white">
                  {mounted ? (
                    <ThinkingOrb state="composing" size={20} theme="dark" />
                  ) : (
                    <span className="size-1.5 rounded-full bg-brand-400 animate-pulse" />
                  )}
                  <span>Streaming Live</span>
                </div>
              </div>

              {/* Context Question Box */}
              <div className="mb-3 rounded-xl border border-white/[0.04] bg-[#000000] px-3.5 py-2.5">
                <p className="text-xs leading-relaxed text-ink-secondary">
                  <span className="font-bold text-brand-400">Q:</span>{" "}
                  {scenario.question}
                </p>
              </div>

              {/* Streaming Answer Container */}
              <div className="rounded-xl border border-white/[0.04] bg-[#000000] p-3.5 shadow-inner">
                <div
                  className="text-[13.5px] leading-[1.68] text-ink/90"
                  dangerouslySetInnerHTML={{ __html: scenario.responseHtml }}
                />
                {isElaborated && scenario.expandedText && (
                  <div className="mt-2.5 border-t border-white/[0.035] pt-2 text-[12.5px] leading-relaxed text-ink-secondary animate-fade">
                    <strong className="text-brand-300 font-medium">Deep Dive: </strong>
                    {scenario.expandedText}
                  </div>
                )}
                <span className="mf-caret ml-1 inline-block h-3.5 w-0.5 bg-brand-400 align-middle shadow-[0_0_8px_rgba(255,85,0,1)]" />
              </div>
            </div>

            {/* Interactive Action Chips */}
            <div className="mt-3.5 flex flex-wrap gap-2">
              {scenario.chips.map((chipLabel, i) => (
                <button
                  key={chipLabel}
                  type="button"
                  onClick={() => {
                    if (i === 0) setIsElaborated(!isElaborated);
                  }}
                  className={`flex items-center gap-1.5 rounded-full border px-3 py-1.5 text-[11px] font-semibold transition-all duration-200 cursor-pointer ${
                    i === 0 && isElaborated
                      ? "border-white/[0.08] bg-white/[0.06] text-white"
                      : "border-hairline bg-white/[0.02] text-ink-secondary hover:border-hairline-strong hover:bg-white/[0.04] hover:text-ink"
                  }`}
                >
                  {i === 0 ? (
                    <AlignLeft className="size-3 text-brand-400" />
                  ) : i === 1 ? (
                    <Lightbulb className="size-3 text-amber-400" />
                  ) : (
                    <ArrowRight className="size-3 text-emerald-400" />
                  )}
                  <span>{chipLabel}</span>
                </button>
              ))}
            </div>
          </div>
        </div>
      </div>

      {/* ── Status Bar ───────────────────────────────────────────────── */}
      <div className="flex items-center justify-between gap-3 border-t border-white/[0.035] bg-[#040405] px-5 py-2.5">
        <div className="flex min-w-0 items-center gap-4">
          <span className="flex shrink-0 items-center gap-1.5">
            <span
              aria-hidden="true"
              className="size-2 rounded-full bg-emerald-400 shadow-[0_0_6px_rgba(52,211,153,0.8)]"
            />
            <span className="font-mono text-[11px] text-ink-secondary">
              Streaming STT · Sub-300ms latency · On-device mode available
            </span>
          </span>
          <span className="hidden truncate font-mono text-[11px] text-ink-faint sm:block">
            Filtered from screen recording &amp; screen share
          </span>
        </div>
        <span className="mf-animate-subtle-pulse shrink-0 rounded-full border border-white/[0.08] bg-white/[0.03] px-3 py-1 font-mono text-[10.5px] font-bold text-white shadow-sm">
          Active Session
        </span>
      </div>
    </div>
  );

  return (
    <div
      className="animate-rise relative mx-auto mt-10 max-w-[1040px] md:mt-16"
      style={{ animationDelay: "460ms" }}
    >
      {/* Ambient floor bloom */}
      <div
        aria-hidden="true"
        className="mf-animate-subtle-pulse absolute -bottom-10 left-1/2 h-36 w-3/4 -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.32),transparent_70%)] blur-[80px]"
      />


      {/* ── Toolbar Replica ────────────────────────────────────────────── */}
      <div
        aria-hidden="true"
        className="relative z-10 mx-auto mb-4 flex w-fit max-w-full select-none items-center gap-2 overflow-x-auto rounded-full border border-white/[0.05] bg-[#08080a]/95 px-2.5 py-2 shadow-[0_4px_20px_-2px_rgba(0,0,0,0.3)] backdrop-blur-2xl"
      >
        <span className="flex size-9 shrink-0 items-center justify-center rounded-full bg-brand-400 shadow-[0_0_14px_rgba(255,85,0,0.6)]">
          <AudioLines className="size-4 text-brand-fg" strokeWidth={2.75} />
        </span>

        <span className="group/btn relative flex shrink-0 cursor-pointer items-center gap-2.5 overflow-hidden rounded-full bg-gradient-to-b from-[#ff6014] via-[#ff5500] to-[#e63900] py-2 pl-2.5 pr-5 font-bold text-brand-fg shadow-btn-3d transition-all duration-200 hover:bg-brand-hover hover:shadow-btn-3d-hover hover:scale-[1.02] active:scale-[0.98] active:shadow-btn-3d-active">
          <span
            aria-hidden="true"
            className="pointer-events-none absolute inset-0 -translate-x-full rounded-full bg-gradient-to-r from-transparent via-white/30 to-transparent transition-transform duration-700 group-hover/btn:translate-x-full"
          />
          <span className="flex size-5.5 items-center justify-center rounded-full bg-white shadow-sm shrink-0">
            <Play className="ml-0.5 size-2.5 fill-brand-400 text-brand-400" />
          </span>
          <span className="text-sm font-extrabold tracking-tight text-white drop-shadow-[0_1px_1px_rgba(0,0,0,0.15)]">
            Start Meeting
          </span>
        </span>

        <span className="hidden shrink-0 cursor-pointer items-center gap-2.5 rounded-full border border-white/[0.04] bg-white/[0.02] px-3 py-2 transition-colors hover:border-white/[0.06] hover:bg-white/[0.04] sm:flex">
          <span className="flex size-5 items-center justify-center rounded-full bg-white/90">
            <Plus className="size-[11px] text-surface-base" strokeWidth={3} />
          </span>
          <span className="text-sm font-bold text-ink">New Session</span>
          <span className="flex items-center gap-1">
            <KeyChip>⌘</KeyChip>
            <KeyChip>N</KeyChip>
          </span>
        </span>

        <span className="hidden shrink-0 cursor-pointer items-center gap-2.5 rounded-full border border-white/[0.04] bg-white/[0.02] py-2 pl-3.5 pr-3 transition-colors hover:border-white/[0.06] hover:bg-white/[0.04] md:flex">
          <span className="text-sm font-bold text-ink">Show/Hide</span>
          <span className="flex items-center gap-1">
            <KeyChip>⌥</KeyChip>
            <KeyChip>Space</KeyChip>
          </span>
        </span>

        <span className="hidden shrink-0 cursor-pointer items-center gap-2 rounded-full border border-white/[0.04] bg-white/[0.02] px-3.5 py-2 transition-colors hover:border-white/[0.06] hover:bg-white/[0.04] lg:flex">
          <span className="flex size-5 items-center justify-center rounded-full bg-white/15">
            <User className="size-[11px] text-ink" />
          </span>
          <span className="text-sm font-bold text-ink">{scenario.contextTag}</span>
          <ChevronDown className="size-3.5 text-ink-tertiary" />
        </span>

        <Settings className="mx-1 hidden size-4 shrink-0 text-ink-tertiary transition-transform duration-300 hover:rotate-90 sm:block cursor-pointer" />
        <ChevronRight className="mr-1 size-[15px] shrink-0 text-ink-tertiary" />
      </div>

      {/* ── Live Overlay Panel (OUTER CARD ANIMATION) ─────────────────── */}
      {mounted ? (
        <BorderBeam
          size="md"
          colorVariant="sunset"
          theme="dark"
          borderRadius={24}
          duration={8}
          strength={0.85}
          glowSize={1.2}
          saturation={1.3}
          brightness={1.2}
          className="rounded-[24px]"
        >
          {overlayPanelContent}
        </BorderBeam>
      ) : (
        overlayPanelContent
      )}
    </div>
  );
}
