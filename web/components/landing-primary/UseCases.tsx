"use client";

import { useState } from "react";
import { motion } from "framer-motion";
import {
  Briefcase,
  Check,
  Code2,
  FileText,
  Headphones,
  Mic,
  Presentation,
  Shield,
  Sparkles,
  TrendingUp,
} from "lucide-react";
import { SectionBadge } from "./SectionBadge";
import {
  GoogleMeetIcon,
  TeamsIcon,
  ZoomIcon,
} from "@/components/ui/platform-icons";

/* ────────────────────────────────────────────────────────────────────────────
   Realistic Scenarios Data
   ──────────────────────────────────────────────────────────────────────────── */

interface ScenarioData {
  id: string;
  tabLabel: string;
  badge: string;
  title: string;
  subtitle: string;
  platform: "zoom" | "meet" | "teams";
  meetingTitle: string;
  meetingDuration: string;
  speaker: {
    name: string;
    role: string;
    initials: string;
  };
  question: string;
  contextDoc: string;
  contextNote: string;
  talkingPoints: string[];
  actionPills: string[];
}

const SCENARIOS: ScenarioData[] = [
  {
    id: "interview",
    tabLabel: "Technical Interview",
    badge: "Engineering & Architecture",
    title: "System Design & Technical Interviews",
    subtitle:
      "Recalls your actual past system trade-offs, architecture decisions, and metrics rather than generic boilerplate.",
    platform: "zoom",
    meetingTitle: "Platform Lead — Final Round Interview",
    meetingDuration: "28:14",
    speaker: {
      name: "Marcus Vance",
      role: "Principal Infrastructure Engineer",
      initials: "MV",
    },
    question:
      "How did you approach dual-write consistency and zero-downtime cutover during your high-volume billing migration?",
    contextDoc: "Staff_Engineer_Resume.pdf",
    contextNote: "Cited from Northwind Platform Migration",
    talkingPoints: [
      "Implemented idempotent Kafka event consumers with shadow validation in staging before live switch.",
      "Maintained zero downtime across 42M transactions using a dual-write sync with automated reconciliation.",
      "Reduced settlement lag from 4 days to under 6 hours while adhering to strict financial auditability.",
    ],
    actionPills: ["Elaborate on Kafka Lag", "Quote Latency Benchmarks", "Rollback Strategy"],
  },
  {
    id: "sales",
    tabLabel: "Sales Discovery",
    badge: "Enterprise Revenue",
    title: "Enterprise Discovery & Objection Handling",
    subtitle:
      "Surfaces SOC2 guarantees, competitor differentiators, and enterprise pricing models while the prospect is still speaking.",
    platform: "zoom",
    meetingTitle: "Enterprise Security Review — Acme Corp",
    meetingDuration: "14:52",
    speaker: {
      name: "Elena Rostova",
      role: "VP of Enterprise Infrastructure",
      initials: "ER",
    },
    question:
      "Our compliance team has strict policies. How do you guarantee our meeting audio and sensitive data are never used for AI training?",
    contextDoc: "Enterprise_Security_Whitepaper.pdf",
    contextNote: "Cited from SOC2 Type II & DPA",
    talkingPoints: [
      "Operates with a strict zero-retention architecture — audio is processed in memory and immediately discarded.",
      "Optional on-device Whisper transcription ensures zero meeting audio ever leaves local hardware.",
      "Enterprise agreements include an explicit non-training warranty and audited SOC2 Type II compliance.",
    ],
    actionPills: ["Send Security Whitepaper", "Explain On-Device Mode", "SOC2 Scope"],
  },
  {
    id: "client",
    tabLabel: "Client Review",
    badge: "Account Management",
    title: "Executive SLA Reviews & Escalations",
    subtitle:
      "Turns complex post-mortems and delivery timelines into clear, calm explanations with exact dates and MTTR data.",
    platform: "meet",
    meetingTitle: "Q3 Operations & SLA Review",
    meetingDuration: "36:40",
    speaker: {
      name: "David Sterling",
      role: "Head of Technical Operations",
      initials: "DS",
    },
    question:
      "Can you walk us through why the reporting ingestion pipeline stalled last Tuesday and what safeguards were deployed?",
    contextDoc: "Incident_PostMortem_Q3.md",
    contextNote: "Cited from Incident #4928 Resolution",
    talkingPoints: [
      "Root cause was third-party webhook rate-limiting during the 09:30 UTC batch peak.",
      "Engineers deployed dynamic backoff and multi-queue partitioning within 38 minutes (MTTR).",
      "Permanent mitigation: automated circuit breaker and secondary failover ingestion stream added.",
    ],
    actionPills: ["Review 38m MTTR", "Circuit Breaker Spec", "Data Integrity Proof"],
  },
  {
    id: "investor",
    tabLabel: "Investor Pitch",
    badge: "Executive & Board",
    title: "Investor Pitches & Board Meetings",
    subtitle:
      "Keeps your cohort retention, unit economics, and growth metrics right in front of you so numbers stay consistent across calls.",
    platform: "teams",
    meetingTitle: "Series B Due Diligence — Partner Sync",
    meetingDuration: "42:10",
    speaker: {
      name: "Rachel Chen",
      role: "General Partner, Horizon Ventures",
      initials: "RC",
    },
    question:
      "What are your unit economics at scale, and how does your customer acquisition cost trend as you move upmarket?",
    contextDoc: "Financial_Model_Q3.xlsx",
    contextNote: "Cited from Cohort Retention & Unit Economics",
    talkingPoints: [
      "Blended CAC is $1,240 with an average enterprise ACV of $18,500 across current cohorts.",
      "Net Revenue Retention stands at 134%, driven by seat expansion across product and engineering teams.",
      "LTV/CAC ratio expands from 4.2x to 7.8x in enterprise tiers due to sub-1% annual logo churn.",
    ],
    actionPills: ["Break Down 134% NRR", "Payback Period (5.2mo)", "Enterprise Cohorts"],
  },
  {
    id: "architecture",
    tabLabel: "Architecture Sync",
    badge: "Engineering Lead",
    title: "Architecture Reviews & RFC Standups",
    subtitle:
      "Pulls p99 latency targets, partition schemes, and query access patterns directly from your team design RFCs.",
    platform: "zoom",
    meetingTitle: "High-Throughput Ingestion RFC Review",
    meetingDuration: "19:05",
    speaker: {
      name: "Tariq Mansour",
      role: "Lead Infrastructure Architect",
      initials: "TM",
    },
    question:
      "Why are we choosing DynamoDB single-table design over PostgreSQL for this specific high-throughput event stream?",
    contextDoc: "RFC_SingleTable_Architecture.md",
    contextNote: "Cited from Section 3: Latency & Scaling Limits",
    talkingPoints: [
      "Guarantees predictable single-digit millisecond p99 latency under 80,000 writes/second peak load.",
      "Eliminates relational join overhead and connection pool exhaustion on unbounded burst traffic.",
      "Primary query patterns are pre-indexed by GSI partition keys matching our 4 core access workflows.",
    ],
    actionPills: ["p99 Latency SLA", "GSI Key Schema", "Cost Comparison"],
  },
];

// Lead the visible tabs with general meeting workflows. Interview mode remains
// available, but it should not define the first impression of the product.
const DISPLAY_SCENARIOS = [...SCENARIOS.slice(1), SCENARIOS[0]];

/* ────────────────────────────────────────────────────────────────────────────
   UseCases Component
   ──────────────────────────────────────────────────────────────────────────── */

export function UseCases() {
  const [activeId, setActiveId] = useState<string>("sales");

  const current = SCENARIOS.find((s) => s.id === activeId) || SCENARIOS[0];

  return (
    <section
      id="use-cases"
      className="mf-seam relative isolate scroll-mt-24 border-b border-white/[0.06] bg-[#07070a] px-6 py-24 md:px-10 lg:py-28"
    >
      {/* Subtle ambient lighting */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
        <div className="absolute top-1/3 left-1/2 -translate-x-1/2 size-[650px] rounded-full bg-[radial-gradient(circle,rgba(255,85,0,0.04),transparent_70%)] blur-3xl" />
        <div className="absolute inset-0 bg-lattice opacity-20" />
      </div>

      <div className="mx-auto max-w-content">
        {/* ── Section Header ─────────────────────────────────────────────── */}
        <div className="mf-enter flex flex-col justify-between gap-6 md:flex-row md:items-end">
          <div className="max-w-2xl">
            <SectionBadge className="mb-4">Use Cases</SectionBadge>

            <h2 className="font-display text-[clamp(2.2rem,4.5vw,3.4rem)] font-extrabold leading-[1.04] tracking-[-0.035em] text-[#f5f5f7]">
              One invisible AI assistant for{" "}
              <span className="text-gradient-brand">
                every meeting
              </span>
            </h2>
            <p className="mt-4 text-[15px] leading-relaxed text-[#98989f]">
              Use Meeting Flow for sales discovery, client reviews, architecture
              discussions, board pitches, team syncs, presentations, and job
              interviews — without changing tools or inviting a bot.
            </p>
          </div>
        </div>

        {/* ── Tab Switcher ───────────────────────────────────────────────── */}
        <div className="mf-enter mt-12 flex items-center justify-start gap-2 overflow-x-auto border-b border-white/[0.06] pb-4 scrollbar-none">
          {DISPLAY_SCENARIOS.map((item) => {
            const isActive = activeId === item.id;
            return (
              <button
                key={item.id}
                type="button"
                onClick={() => setActiveId(item.id)}
                className={`relative flex shrink-0 items-center gap-2 rounded-full px-4 py-2 text-[13px] font-medium transition-colors duration-200 cursor-pointer select-none ${
                  isActive
                    ? "text-[#f5f5f7] font-semibold"
                    : "text-[#8e8e93] hover:text-[#ded9cf]"
                }`}
              >
                {isActive && (
                  <motion.div
                    layoutId="activeUseCaseTabPill"
                    className="absolute inset-0 rounded-full border border-white/[0.16] bg-white/[0.08] shadow-[0_2px_10px_rgba(0,0,0,0.5)]"
                    transition={{
                      type: "spring",
                      stiffness: 500,
                      damping: 35,
                      mass: 0.8,
                    }}
                  />
                )}
                <span className="relative z-10 flex items-center gap-2">
                  {item.id === "interview" && <Code2 className="size-3.5" />}
                  {item.id === "sales" && <TrendingUp className="size-3.5" />}
                  {item.id === "client" && <Headphones className="size-3.5" />}
                  {item.id === "investor" && <Presentation className="size-3.5" />}
                  {item.id === "architecture" && <Briefcase className="size-3.5" />}
                  <span>{item.tabLabel}</span>
                </span>
              </button>
            );
          })}
        </div>

        {/* ── Main Realistic Stage ────────────────────────────────────────── */}
        <div className="mf-cascade mt-8 overflow-hidden rounded-[20px] border border-white/[0.08] bg-[#0c0c10] shadow-[0_24px_60px_-15px_rgba(0,0,0,0.9)]">
          {/* macOS Window Chrome Header */}
          <div className="flex items-center justify-between border-b border-white/[0.06] bg-[#111116] px-4 py-3">
            <div className="flex items-center gap-2">
              <span className="size-3 rounded-full bg-[#ff5f57]/80" />
              <span className="size-3 rounded-full bg-[#febc2e]/80" />
              <span className="size-3 rounded-full bg-[#28c840]/80" />
              <span className="ml-3 font-mono text-[11px] text-ink-faint">
                {current.meetingTitle}
              </span>
            </div>

            <div className="flex items-center gap-3">
              <span className="flex items-center gap-1.5 font-mono text-[11px] text-[#8e8e93]">
                <span className="size-1.5 rounded-full bg-ok animate-pulse" />
                {current.meetingDuration}
              </span>
              <span className="hidden sm:inline-flex items-center gap-1 rounded bg-white/[0.04] px-2 py-0.5 font-mono text-[10px] text-[#8e8e93]">
                <Shield className="size-2.5 text-brand-300" />
                On-Device Audio
              </span>
            </div>
          </div>

          {/* Realistic Split Layout */}
          <div className="grid grid-cols-1 gap-6 p-5 sm:p-6 lg:grid-cols-12 lg:gap-8 lg:p-8">
            {/* ── Left Column: Realistic Meeting Participant & Speech (5 cols) ── */}
            <div className="flex flex-col justify-between space-y-5 lg:col-span-5">
              {/* Speaker Video Feed Card */}
              <div className="relative overflow-hidden rounded-xl border border-white/[0.06] bg-gradient-to-b from-[#181820] to-[#101015] p-4">
                <div className="flex items-start justify-between">
                  <div className="flex items-center gap-3">
                    <span className="flex size-11 items-center justify-center rounded-xl bg-[#242430] font-display text-[15px] font-bold text-[#f5f5f7]">
                      {current.speaker.initials}
                    </span>
                    <div>
                      <p className="text-[13.5px] font-semibold text-[#f5f5f7]">
                        {current.speaker.name}
                      </p>
                      <p className="text-[11.5px] text-[#8e8e93]">
                        {current.speaker.role}
                      </p>
                    </div>
                  </div>

                  <div className="flex items-center gap-1 rounded-full bg-white/[0.06] px-2 py-1">
                    <Mic className="size-3 text-brand-300" />
                    <span className="size-1 rounded-full bg-brand-300 animate-ping" />
                  </div>
                </div>

                {/* Platform Badge */}
                <div className="mt-3.5 flex items-center gap-1.5 font-mono text-[10.5px] text-ink-faint">
                  {current.platform === "zoom" && <ZoomIcon size={13} />}
                  {current.platform === "meet" && <GoogleMeetIcon size={13} />}
                  {current.platform === "teams" && <TeamsIcon size={13} />}
                  <span>Connected via {current.platform.toUpperCase()}</span>
                </div>
              </div>

              {/* Transcribed Question Box */}
              <div className="rounded-xl border border-white/[0.06] bg-[#121218] p-4">
                <div className="flex items-center justify-between pb-2">
                  <span className="font-mono text-[10px] font-semibold uppercase tracking-wider text-[#8e8e93]">
                    Heard Live on Call
                  </span>
                  <span className="font-mono text-[10px] text-ink-faint">
                    VAD Sub-second
                  </span>
                </div>
                <p className="text-[13.5px] font-medium leading-snug text-[#ded9cf]">
                  &ldquo;{current.question}&rdquo;
                </p>
              </div>

              {/* Context Grounding Citation */}
              <div className="flex items-center justify-between rounded-lg border border-white/[0.05] bg-white/[0.02] px-3.5 py-2">
                <div className="flex items-center gap-2 truncate text-[11.5px] text-[#8e8e93]">
                  <FileText className="size-3.5 shrink-0 text-brand-300" />
                  <span className="truncate font-mono">{current.contextDoc}</span>
                </div>
                <span className="flex items-center gap-1 font-mono text-[10px] font-medium text-ok">
                  <Check className="size-3" />
                  Grounded
                </span>
              </div>
            </div>

            {/* ── Right Column: Realistic Floating Ghost HUD (7 cols) ─────────── */}
            <div className="flex flex-col justify-between rounded-xl border border-white/[0.12] bg-[#14141c]/95 p-5 shadow-[0_16px_40px_rgba(0,0,0,0.7)] backdrop-blur-xl lg:col-span-7">
              <div>
                {/* HUD Header Bar */}
                <div className="flex items-center justify-between border-b border-white/[0.06] pb-3">
                  <div className="flex items-center gap-2">
                    <span className="size-2 rounded-full bg-brand-400 shadow-[0_0_8px_rgba(255,85,0,0.8)]" />
                    <span className="text-[13px] font-semibold text-[#f5f5f7]">
                      Meeting Flow &mdash; Live Teleprompter
                    </span>
                  </div>
                  <span className="rounded bg-white/[0.06] px-2 py-0.5 font-mono text-[10px] text-[#8e8e93]">
                    ⌥ Space to Toggle
                  </span>
                </div>

                {/* Grounding Context Info */}
                <div className="mt-3 flex items-center gap-1.5 text-[11px] text-[#8e8e93]">
                  <Sparkles className="size-3 text-brand-300" />
                  <span>{current.contextNote}</span>
                </div>

                {/* Structured Talking Points */}
                <div className="mt-4 space-y-2.5">
                  {current.talkingPoints.map((point, index) => (
                    <div
                      key={index}
                      className="flex items-start gap-3 rounded-lg border border-white/[0.04] bg-white/[0.02] p-3 text-[13px] leading-relaxed text-[#f5f5f7] transition-colors hover:border-white/[0.08]"
                    >
                      <span className="font-mono text-[11px] font-semibold text-brand-300">
                        0{index + 1}
                      </span>
                      <p className="flex-1 text-[#ded9cf]">{point}</p>
                    </div>
                  ))}
                </div>
              </div>

              {/* Action Buttons & Privacy Footer */}
              <div className="mt-5 pt-4 border-t border-white/[0.06]">
                <div className="flex flex-wrap items-center gap-2">
                  {current.actionPills.map((pill) => (
                    <span
                      key={pill}
                      className="inline-flex items-center gap-1 rounded-md border border-white/[0.08] bg-white/[0.04] px-2.5 py-1 text-[11.5px] text-[#ded9cf] transition-colors hover:bg-white/[0.08]"
                    >
                      {pill}
                    </span>
                  ))}
                </div>

                <div className="mt-3 flex items-center justify-between font-mono text-[10px] text-ink-faint">
                  <span className="flex items-center gap-1">
                    <Shield className="size-3 text-ok" />
                    Invisible on screen share &bull; Zero bots
                  </span>
                  <span className="text-brand-300">Streaming live</span>
                </div>
              </div>
            </div>
          </div>
        </div>

        {/* ── 4 Clean Domain Pillars ──────────────────────────────────────── */}
        <div className="mf-cascade mt-8 grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-4">
          <div className="rounded-xl border border-white/[0.06] bg-[#0c0c10] p-5 transition-all duration-200 hover:border-white/[0.12]">
            <div className="flex size-9 items-center justify-center rounded-lg border border-white/[0.08] bg-white/[0.03] text-brand-300">
              <TrendingUp className="size-4" />
            </div>
            <h3 className="mt-3 text-[14px] font-semibold text-[#f5f5f7]">
              Enterprise Sales
            </h3>
            <p className="mt-1 text-[12px] leading-relaxed text-[#8e8e93]">
              Answers pricing and competitor objections directly from your uploaded sales battlecards.
            </p>
          </div>

          <div className="rounded-xl border border-white/[0.06] bg-[#0c0c10] p-5 transition-all duration-200 hover:border-white/[0.12]">
            <div className="flex size-9 items-center justify-center rounded-lg border border-white/[0.08] bg-white/[0.03] text-brand-300">
              <Code2 className="size-4" />
            </div>
            <h3 className="mt-3 text-[14px] font-semibold text-[#f5f5f7]">
              Technical Interviews
            </h3>
            <p className="mt-1 text-[12px] leading-relaxed text-[#8e8e93]">
              Cites your real projects, past metrics, and architecture trade-offs with zero hesitation.
            </p>
          </div>

          <div className="rounded-xl border border-white/[0.06] bg-[#0c0c10] p-5 transition-all duration-200 hover:border-white/[0.12]">
            <div className="flex size-9 items-center justify-center rounded-lg border border-white/[0.08] bg-white/[0.03] text-brand-300">
              <Presentation className="size-4" />
            </div>
            <h3 className="mt-3 text-[14px] font-semibold text-[#f5f5f7]">
              Investor Pitches
            </h3>
            <p className="mt-1 text-[12px] leading-relaxed text-[#8e8e93]">
              Keeps exact unit economics, cohort retention, and growth figures right on your screen.
            </p>
          </div>

          <div className="rounded-xl border border-white/[0.06] bg-[#0c0c10] p-5 transition-all duration-200 hover:border-white/[0.12]">
            <div className="flex size-9 items-center justify-center rounded-lg border border-white/[0.08] bg-white/[0.03] text-brand-300">
              <Headphones className="size-4" />
            </div>
            <h3 className="mt-3 text-[14px] font-semibold text-[#f5f5f7]">
              Client &amp; SLA Reviews
            </h3>
            <p className="mt-1 text-[12px] leading-relaxed text-[#8e8e93]">
              Explains incident post-mortems and SLA timelines calmly with verified resolution dates.
            </p>
          </div>
        </div>
      </div>
    </section>
  );
}
