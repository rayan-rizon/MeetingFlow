import {
  FileText,
  AudioLines,
  Sparkles,
  BarChart3,
  CheckCircle2,
  FileCode2,
  Download,
  Check,
  Zap,
} from "lucide-react";
import { SectionBadge } from "./SectionBadge";
import {
  GoogleMeetIcon,
  TeamsIcon,
  ZoomIcon,
} from "@/components/ui/platform-icons";

/* ────────────────────────────────────────────────────────────────────────────
   01 — Step 1: Context Ingestion Art (Vector Embedded Document Parser)
   ──────────────────────────────────────────────────────────────────────────── */
function ContextIngestArt() {
  return (
    <div className="relative flex size-full flex-col justify-center gap-2 overflow-hidden font-mono text-[10px]">
      {/* Scanning light sweep beam */}
      <div className="pointer-events-none absolute inset-x-0 top-0 h-full w-1/3 bg-gradient-to-r from-transparent via-white/[0.06] to-transparent -skew-x-12 animate-scan-sweep" />

      {/* File 1: Resume (Indexed) */}
      <div className="flex items-center justify-between rounded-lg border border-white/[0.06] bg-white/[0.03] px-2.5 py-1.5 shadow-sm transition-all duration-200 hover:border-white/[0.08] hover:bg-white/[0.05]">
        <div className="flex items-center gap-2 min-w-0">
          <div className="flex size-5 shrink-0 items-center justify-center rounded-md border border-white/[0.08] bg-white/[0.04] text-white">
            <FileText className="size-3" />
          </div>
          <div className="min-w-0">
            <p className="truncate text-ink font-medium text-[11px] leading-tight">Client_Brief.pdf</p>
            <p className="text-[10px] text-ink-faint leading-none">142 KB</p>
          </div>
        </div>
        <span className="inline-flex items-center gap-1 rounded-full border border-white/[0.08] bg-white/[0.04] px-2 py-0.5 text-[10px] font-bold text-white shrink-0 ml-2">
          <Check className="size-2 text-white" />
          Indexed
        </span>
      </div>

      {/* File 2: Job Spec / Guidelines (Ready) */}
      <div className="flex items-center justify-between rounded-lg border border-white/[0.05] bg-white/[0.015] px-2.5 py-1.5 text-ink-secondary transition-all duration-200 hover:border-white/[0.06] hover:bg-white/[0.03]">
        <div className="flex items-center gap-2 min-w-0">
          <div className="flex size-5 shrink-0 items-center justify-center rounded-md border border-white/[0.08] bg-white/[0.05] text-ink-tertiary">
            <FileCode2 className="size-3" />
          </div>
          <div className="min-w-0">
            <p className="truncate text-[11px] leading-tight text-ink-secondary">Meeting_Agenda.md</p>
            <p className="text-[10px] text-ink-faint leading-none">18 KB</p>
          </div>
        </div>
        <span className="inline-flex items-center gap-1 rounded-full border border-ok/25 bg-ok/10 px-2 py-0.5 font-mono text-[10px] font-bold text-ok shrink-0 ml-2">
          <span className="size-1 rounded-full bg-ok shadow-[0_0_4px_rgba(52,211,153,0.8)] animate-pulse" />
          Ready
        </span>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   02 — Step 2: Zero-Bot Meeting Join Art (Multi-Platform Audio Equalizer)
   ──────────────────────────────────────────────────────────────────────────── */
function MeetingJoinArt() {
  return (
    <div className="flex size-full flex-col justify-center gap-2.5">
      {/* Platform Badges with Live Waveform Spectrum */}
      <div className="flex items-center justify-between gap-2 px-0.5">
        <div className="flex items-center gap-1.5">
          <div className="flex size-8 items-center justify-center rounded-full border border-white/[0.06] bg-[#0a0a0d] shadow-sm transition-transform duration-200 hover:scale-105">
            <ZoomIcon size={15} />
          </div>
          <div className="flex size-8 items-center justify-center rounded-full border border-white/[0.06] bg-[#0a0a0d] shadow-sm transition-transform duration-200 hover:scale-105">
            <GoogleMeetIcon size={15} />
          </div>
          <div className="flex size-8 items-center justify-center rounded-full border border-white/[0.06] bg-[#0a0a0d] shadow-sm transition-transform duration-200 hover:scale-105">
            <TeamsIcon size={15} />
          </div>
        </div>

        {/* Live Animated Audio Waveform Equalizer */}
        <div className="flex items-center gap-1 h-6 px-2.5 rounded-full border border-white/[0.05] bg-white/[0.02] shadow-sm">
          <span className="w-0.5 h-3.5 origin-bottom rounded-full bg-ok animate-equalizer" style={{ animationDelay: "0s" }} />
          <span className="w-0.5 h-3.5 origin-bottom rounded-full bg-emerald-400 animate-equalizer" style={{ animationDelay: "0.2s" }} />
          <span className="w-0.5 h-3.5 origin-bottom rounded-full bg-teal-300 animate-equalizer" style={{ animationDelay: "0.4s" }} />
          <span className="w-0.5 h-3.5 origin-bottom rounded-full bg-ok animate-equalizer" style={{ animationDelay: "0.1s" }} />
          <span className="w-0.5 h-3.5 origin-bottom rounded-full bg-emerald-400 animate-equalizer" style={{ animationDelay: "0.3s" }} />
        </div>
      </div>

      {/* Telemetry Status Bar */}
      <div className="flex items-center justify-between rounded-full border border-white/[0.025] bg-white/[0.02] py-1 px-3 font-mono text-[10px] text-ink-secondary">
        <span className="flex items-center gap-1.5">
          <span className="size-1.5 rounded-full bg-ok shadow-[0_0_6px_rgba(52,211,153,0.9)] animate-pulse" />
          <span>Direct system audio</span>
        </span>
        <span className="font-semibold text-ink-tertiary">Zero bots</span>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   03 — Step 3: Live Real-Time Teleprompter Art (Streaming HUD Prompt)
   ──────────────────────────────────────────────────────────────────────────── */
function LiveTeleprompterArt() {
  return (
    <div className="relative flex size-full flex-col justify-between overflow-hidden rounded-xl border border-white/[0.03] bg-[#000000] p-2.5 shadow-[0_4px_16px_rgba(0,0,0,0.3)]">
      {/* Top subtle specular sheen */}
      <div className="pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-transparent via-white/[0.08] to-transparent" />

      {/* Live Badge */}
      <div className="flex items-center justify-between pb-1 border-b border-white/[0.025]">
        <span className="flex items-center gap-1.5 font-display text-[11px] font-bold text-ink">
          <Sparkles className="size-2.5 text-brand-400 animate-spin" style={{ animationDuration: "8s" }} />
          Live Suggestion
        </span>
        <span className="inline-flex items-center gap-1 rounded-full border border-white/[0.045] bg-white/[0.03] px-1.5 py-0.5 text-[10px] font-mono font-semibold text-white">
          <span className="size-1 rounded-full bg-brand-400 animate-pulse" />
          HUD
        </span>
      </div>

      {/* Streaming Answer Prose with Caret */}
      <p className="line-clamp-2 text-[11px] leading-snug text-ink font-medium">
        &ldquo;I led our billing migration, cutting reconciliation from 4 days to 6h...&rdquo;
        <span className="mf-caret ml-1 inline-block h-2.5 w-0.5 bg-brand-300 align-middle shadow-[0_0_6px_rgba(255,85,0,0.8)]" />
      </p>

      {/* Grounded tag */}
      <div className="flex items-center gap-1 text-[10px] font-mono text-ink-tertiary">
        <Zap className="size-2.5 text-brand-400" />
        <span>Grounding score 99.8%</span>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   04 — Step 4: Post-Call Intelligence Art (Telemetry Report & Export)
   ──────────────────────────────────────────────────────────────────────────── */
function PostCallArt() {
  return (
    <div className="flex size-full flex-col justify-center gap-2 font-mono text-[10.5px]">
      {/* Talk Ratio Bar */}
      <div>
        <div className="flex items-center justify-between text-[10px] mb-1">
          <span className="text-ink-tertiary">Talk Ratio</span>
          <span className="text-ink font-semibold">You: <strong className="text-brand-300">42%</strong> / Others: 58%</span>
        </div>
        {/* Progress Split Visualizer */}
        <div className="flex h-1.5 w-full overflow-hidden rounded-full bg-white/[0.06]">
          <div className="h-full w-[42%] rounded-l-full bg-brand-400 shadow-[0_0_8px_rgba(255,85,0,0.8)]" />
          <div className="h-full w-[58%] rounded-r-full bg-white/20" />
        </div>
      </div>

      {/* Extracted Takeaways & Export */}
      <div className="flex items-center justify-between pt-1 border-t border-white/[0.025] text-[10px]">
        <span className="flex items-center gap-1 text-ok font-medium">
          <CheckCircle2 className="size-2.5 text-ok" />
          <span>4 Action Items</span>
        </span>
        <span className="inline-flex items-center gap-1 rounded border border-white/[0.025] bg-white/[0.02] px-1.5 py-0.5 font-mono text-[9.5px] text-ink-secondary">
          <Download className="size-2 text-ink-tertiary" />
          PDF &bull; MD
        </span>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Step Definition Data with Consistent, High-End Dark Palette
   ──────────────────────────────────────────────────────────────────────────── */
const steps = [
  {
    icon: FileText,
    art: ContextIngestArt,
    number: "01",
    title: "Add Your Context",
    body: "Save your resume, agenda, or talking points into a reusable profile so every answer reflects your real background.",
  },
  {
    icon: AudioLines,
    art: MeetingJoinArt,
    number: "02",
    title: "Start Any Call",
    body: "Join Zoom, Meet, Teams, or any call app. Meeting Flow captures system audio directly with zero bots or invites.",
  },
  {
    icon: Sparkles,
    art: LiveTeleprompterArt,
    number: "03",
    title: "Get Live Answers",
    body: "Real-time transcription streams tailored answers and follow-ups straight to your private, screen-share-safe HUD.",
  },
  {
    icon: BarChart3,
    art: PostCallArt,
    number: "04",
    title: "Review & Export",
    body: "Check your talk balance, speaking pace, key questions, and session summary right after the call.",
  },
];

/* ────────────────────────────────────────────────────────────────────────────
   HowItWorks Component
   ──────────────────────────────────────────────────────────────────────────── */
export function HowItWorks() {
  return (
    <section
      id="how-it-works"
      className="scroll-mt-24 border-b border-white/[0.035] bg-[#000000] px-6 py-24 md:px-10 lg:py-28"
    >
      <div className="mx-auto max-w-content">
        {/* ── Section Header ─────────────────────────────────────────────── */}
        <div className="mf-enter max-w-2xl">
          <SectionBadge className="mb-4">How It Works</SectionBadge>
          <h2 className="font-display text-[clamp(2.2rem,4.5vw,3.4rem)] font-extrabold leading-[1.08] tracking-[-0.03em] text-ink text-balance">
            Four simple steps.{" "}
            <span className="text-gradient-brand">
              Zero friction on call.
            </span>
          </h2>
          <p className="mt-4 max-w-[60ch] text-base leading-[1.6] text-ink-secondary text-pretty">
            No meeting bots in the attendee list, no calendar invites, and no
            meeting links to paste. Meeting Flow runs on your desktop and
            listens directly to your system audio.
          </p>
        </div>

        {/* ── 4 Step Interactive Timeline Grid ────────────────────────────── */}
        <div className="mf-cascade mt-14 grid gap-4 md:grid-cols-2 lg:grid-cols-4">
          {steps.map((step) => {
            const Icon = step.icon;
            const Art = step.art;

            return (
              <article
                key={step.title}
                className="group relative flex flex-col justify-between overflow-hidden rounded-[22px] border border-white/[0.05] bg-[#08080a] p-6 shadow-[0_4px_20px_-2px_rgba(0,0,0,0.3),inset_0_1px_0_0_rgba(255,255,255,0.025)] backdrop-blur-xl transition-all duration-300 hover:-translate-y-1 hover:border-white/[0.08] hover:shadow-[0_10px_30px_-4px_rgba(0,0,0,0.45),inset_0_1px_0_0_rgba(255,255,255,0.04)]"
              >
                {/* Connecting Rail & Step Badge */}
                <div className="flex items-center gap-3">
                  <span className="tabular relative flex size-8 shrink-0 items-center justify-center rounded-full border border-white/[0.08] bg-white/[0.03] font-mono text-[11.5px] font-bold text-white shadow-sm transition-all duration-300 group-hover:border-white/[0.08] group-hover:bg-white/[0.06]">
                    {step.number}
                  </span>
                  <div className="h-px flex-1 bg-gradient-to-r from-white/[0.08] via-white/[0.02] to-transparent" />
                  <Icon className="size-4 shrink-0 text-ink-tertiary transition-colors duration-300 group-hover:text-white" />
                </div>

                {/* Animated Micro-Preview Visual Canvas */}
                <div
                  aria-hidden="true"
                  className="relative mt-6 h-28 overflow-hidden rounded-xl border border-white/[0.035] bg-[#000000] p-3.5 shadow-[inset_0_1px_0_rgba(255,255,255,0.02),inset_0_2px_8px_rgba(0,0,0,0.8)] transition-colors duration-300 group-hover:border-white/[0.05]"
                >
                  <Art />
                </div>

                {/* Step Copy */}
                <div className="mt-6">
                  <h3 className="font-display text-[17px] font-bold tracking-[-0.02em] text-ink transition-colors group-hover:text-white">
                    {step.title}
                  </h3>
                  <p className="mt-2 text-sm leading-[1.55] text-ink-secondary text-pretty">
                    {step.body}
                  </p>
                </div>
              </article>
            );
          })}
        </div>
      </div>
    </section>
  );
}
