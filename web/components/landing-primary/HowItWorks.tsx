import {
  FileText,
  Radio,
  Sparkles,
  Share2,
  CheckCircle2,
  FileCode2,
} from "lucide-react";
import { SectionBadge } from "./SectionBadge";
import {
  GoogleMeetIcon,
  TeamsIcon,
  ZoomIcon,
} from "@/components/ui/platform-icons";

/* ────────────────────────────────────────────────────────────────────────────
   01 — Step 1: Context Ingestion Art (Animated Document Parser)
   ──────────────────────────────────────────────────────────────────────────── */
function ContextIngestArt() {
  return (
    <div className="relative flex size-full flex-col justify-center gap-2 overflow-hidden font-mono text-[10px]">
      {/* Scanning light sweep beam */}
      <div className="pointer-events-none absolute inset-x-0 top-0 h-full w-1/3 bg-gradient-to-r from-transparent via-amber-400/15 to-transparent -skew-x-12 animate-scan-sweep" />

      {/* File 1: Resume (Indexed) */}
      <div className="flex items-center justify-between rounded-lg border border-amber-500/35 bg-amber-500/[0.08] px-2.5 py-1.5 shadow-sm transition-colors">
        <div className="flex items-center gap-1.5 min-w-0">
          <FileText className="size-3.5 text-amber-300 shrink-0" />
          <span className="truncate text-[#f5f5f7] font-semibold text-[10px]">Staff_Resume.pdf</span>
        </div>
        <span className="inline-flex items-center gap-1 rounded-full bg-amber-400/20 px-2 py-0.5 text-[8.5px] font-bold text-amber-300 shrink-0 ml-2">
          <CheckCircle2 className="size-2.5 text-amber-400" />
          Indexed
        </span>
      </div>

      {/* File 2: Job Spec / Guidelines (Ready) */}
      <div className="flex items-center justify-between rounded-lg border border-white/[0.08] bg-white/[0.03] px-2.5 py-1.5 text-[#ded9cf]">
        <div className="flex items-center gap-1.5 min-w-0">
          <FileCode2 className="size-3.5 text-blue-400 shrink-0" />
          <span className="truncate text-[10px]">Role_Spec.md</span>
        </div>
        <span className="inline-flex items-center gap-1 rounded-full bg-emerald-500/20 px-2 py-0.5 font-mono text-[8.5px] font-bold text-emerald-400 shrink-0 ml-2">
          <span className="size-1 rounded-full bg-emerald-400 animate-pulse" />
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
      <div className="flex items-center justify-between gap-2 px-1">
        <div className="flex items-center gap-2">
          <div className="flex size-8 items-center justify-center rounded-full border border-white/[0.14] bg-[#14141a] shadow-md">
            <ZoomIcon size={16} />
          </div>
          <div className="flex size-8 items-center justify-center rounded-full border border-white/[0.14] bg-[#14141a] shadow-md">
            <GoogleMeetIcon size={16} />
          </div>
          <div className="flex size-8 items-center justify-center rounded-full border border-white/[0.14] bg-[#14141a] shadow-md">
            <TeamsIcon size={16} />
          </div>
        </div>

        {/* Live Animated Audio Waveform Equalizer */}
        <div className="flex items-center gap-0.5 h-6 px-2.5 rounded-full border border-cyan-500/35 bg-cyan-500/[0.1] shadow-[0_0_12px_rgba(6,182,212,0.25)]">
          <span className="w-0.5 h-3.5 origin-bottom rounded-full bg-cyan-400 animate-equalizer" style={{ animationDelay: "0s" }} />
          <span className="w-0.5 h-3.5 origin-bottom rounded-full bg-cyan-300 animate-equalizer" style={{ animationDelay: "0.2s" }} />
          <span className="w-0.5 h-3.5 origin-bottom rounded-full bg-emerald-400 animate-equalizer" style={{ animationDelay: "0.4s" }} />
          <span className="w-0.5 h-3.5 origin-bottom rounded-full bg-cyan-400 animate-equalizer" style={{ animationDelay: "0.1s" }} />
          <span className="w-0.5 h-3.5 origin-bottom rounded-full bg-emerald-300 animate-equalizer" style={{ animationDelay: "0.3s" }} />
        </div>
      </div>

      {/* Telemetry Status Bar */}
      <div className="flex items-center justify-center gap-1.5 rounded-full border border-emerald-500/25 bg-emerald-500/[0.08] py-1 px-2.5 font-mono text-[9px] font-semibold text-emerald-300">
        <span className="size-1.5 rounded-full bg-emerald-400 shadow-[0_0_8px_rgba(52,211,153,0.9)] animate-pulse" />
        <span>Direct Audio &bull; Zero Bots Joined</span>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   03 — Step 3: Live Real-Time Teleprompter Art (Streaming HUD Prompt)
   ──────────────────────────────────────────────────────────────────────────── */
function LiveTeleprompterArt() {
  return (
    <div className="relative flex size-full flex-col justify-center gap-1.5 overflow-hidden rounded-lg border border-purple-500/35 bg-gradient-to-b from-[#1a1228] to-[#0c0814] p-2.5 shadow-[0_8px_24px_rgba(168,85,247,0.18)]">
      {/* Amber glow in corner */}
      <div className="pointer-events-none absolute -right-4 -top-4 size-16 rounded-full bg-purple-500/20 blur-xl" />

      {/* Live Badge */}
      <div className="flex items-center justify-between pb-0.5 border-b border-purple-400/20">
        <span className="flex items-center gap-1.5 font-display text-[9.5px] font-bold uppercase tracking-wider text-purple-300">
          <Sparkles className="size-2.5 text-purple-400 animate-spin" style={{ animationDuration: "6s" }} />
          Live Suggestion
        </span>
        <span className="flex size-1.5 rounded-full bg-purple-400 animate-ping" />
      </div>

      {/* Streaming Answer Prose with Caret */}
      <p className="line-clamp-2 text-[10.5px] leading-snug text-[#f5f5f7] font-medium pt-0.5">
        &ldquo;At Northwind, I led the migration and cut reconciliation from 4 days to 6h...&rdquo;
        <span className="inline-block h-2.5 w-0.5 bg-purple-400 align-middle ml-0.5 animate-pulse" />
      </p>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   04 — Step 4: Post-Call Intelligence Art (Telemetry Report & Export)
   ──────────────────────────────────────────────────────────────────────────── */
function PostCallArt() {
  return (
    <div className="flex size-full flex-col justify-center gap-1.5 font-mono text-[9.5px]">
      {/* Talk Ratio Bar */}
      <div className="flex items-center justify-between">
        <span className="text-[#8e8e93]">Talk Ratio</span>
        <span className="text-cyan-400 font-bold">42% (Ideal)</span>
      </div>

      {/* Progress Split Visualizer */}
      <div className="flex h-1.5 w-full overflow-hidden rounded-full bg-white/10">
        <div className="h-full w-[42%] rounded-l-full bg-cyan-400 shadow-[0_0_8px_rgba(6,182,212,0.8)]" />
        <div className="h-full w-[58%] rounded-r-full bg-white/20" />
      </div>

      {/* Extracted Takeaways & Export */}
      <div className="flex items-center justify-between pt-1 border-t border-white/[0.06]">
        <span className="text-[#8e8e93]">Action Items</span>
        <span className="text-amber-300 font-bold">4 Extracted</span>
      </div>
      <div className="flex items-center gap-1 text-[8.5px] text-emerald-400 font-semibold pt-0.5">
        <CheckCircle2 className="size-3 text-emerald-400" />
        <span>Exported PDF &amp; Markdown</span>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Step Definition Data with Unique Accent Color Schemes
   ──────────────────────────────────────────────────────────────────────────── */
const steps = [
  {
    icon: FileText,
    art: ContextIngestArt,
    number: "01",
    theme: {
      badge: "border-amber-500/40 bg-amber-500/10 text-amber-300 group-hover:border-amber-400/80 group-hover:bg-amber-500/20 shadow-[0_0_12px_rgba(245,158,11,0.2)]",
      icon: "group-hover:text-amber-300",
      borderHover: "hover:border-amber-500/30",
    },
    title: "Add Your Context",
    body: "Upload your résumé or notes. AI grounds every suggestion in your actual experience.",
  },
  {
    icon: Radio,
    art: MeetingJoinArt,
    number: "02",
    theme: {
      badge: "border-blue-500/40 bg-blue-500/10 text-blue-400 group-hover:border-blue-400/80 group-hover:bg-blue-500/20 shadow-[0_0_12px_rgba(59,130,246,0.2)]",
      icon: "group-hover:text-blue-400",
      borderHover: "hover:border-blue-500/30",
    },
    title: "Start Any Meeting",
    body: "Join Zoom, Meet, or Teams. Captures system audio directly with zero bots or invites.",
  },
  {
    icon: Sparkles,
    art: LiveTeleprompterArt,
    number: "03",
    theme: {
      badge: "border-purple-500/40 bg-purple-500/10 text-purple-300 group-hover:border-purple-400/80 group-hover:bg-purple-500/20 shadow-[0_0_12px_rgba(168,85,247,0.2)]",
      icon: "group-hover:text-purple-300",
      borderHover: "hover:border-purple-500/30",
    },
    title: "Real-Time Guidance",
    body: "Sub-second speech-to-text streams tailored talking points straight to your private HUD.",
  },
  {
    icon: Share2,
    art: PostCallArt,
    number: "04",
    theme: {
      badge: "border-emerald-500/40 bg-emerald-500/10 text-emerald-400 group-hover:border-emerald-400/80 group-hover:bg-emerald-500/20 shadow-[0_0_12px_rgba(16,185,129,0.2)]",
      icon: "group-hover:text-emerald-400",
      borderHover: "hover:border-emerald-500/30",
    },
    title: "Review & Export",
    body: "Get instant talk-ratio analytics, key commitments, and summaries exported to PDF.",
  },
];

/* ────────────────────────────────────────────────────────────────────────────
   HowItWorks Component
   ──────────────────────────────────────────────────────────────────────────── */
export function HowItWorks() {
  return (
    <section
      id="how-it-works"
      className="scroll-mt-24 border-b border-white/[0.06] bg-[#07070a] px-6 py-24 md:px-10 lg:py-28"
    >
      <div className="mx-auto max-w-content">
        {/* ── Section Header ─────────────────────────────────────────────── */}
        <div className="mf-enter max-w-2xl">
          <SectionBadge className="mb-4">How It Works</SectionBadge>
          <h2 className="font-display text-[clamp(2.2rem,4.5vw,3.4rem)] font-extrabold leading-[1.04] tracking-[-0.035em] text-[#f5f5f7]">
            Four simple steps.{" "}
            <span className="bg-gradient-to-r from-[#ff8a65] via-[#ff7043] to-[#f4511e] bg-clip-text text-transparent">
              Zero friction on call.
            </span>
          </h2>
          <p className="mt-4 text-[15px] leading-relaxed text-[#98989f]">
            No meeting bots joining your attendee list, no calendar bot invites,
            and no meeting links to paste. It runs locally and listens to the
            audio on your machine.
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
                className={`group relative flex flex-col justify-between overflow-hidden rounded-[22px] border border-white/[0.06] bg-[#0c0c10] p-6 shadow-[0_16px_40px_rgba(0,0,0,0.7)] transition-all duration-300 hover:bg-[#0e0e14] ${step.theme.borderHover}`}
              >
                {/* Connecting Rail & Step Badge */}
                <div className="flex items-center gap-3">
                  <span className={`relative flex size-8 shrink-0 items-center justify-center rounded-full border text-[11px] font-bold transition-all duration-300 ${step.theme.badge}`}>
                    {step.number}
                  </span>
                  <div className="h-px flex-1 bg-gradient-to-r from-white/[0.12] to-transparent" />
                  <Icon className={`size-4 shrink-0 text-[#8e8e93] transition-colors duration-300 ${step.theme.icon}`} />
                </div>

                {/* Animated Micro-Preview Visual Canvas */}
                <div
                  aria-hidden="true"
                  className="relative mt-6 h-28 overflow-hidden rounded-xl border border-white/[0.06] bg-[#09090e] p-3.5 shadow-inner transition-colors duration-300 group-hover:border-white/12"
                >
                  <Art />
                </div>

                {/* Step Copy */}
                <div className="mt-6">
                  <h3 className="font-display text-[17px] font-bold tracking-tight text-[#f5f5f7] transition-colors group-hover:text-white">
                    {step.title}
                  </h3>
                  <p className="mt-2 text-[12.5px] leading-relaxed text-[#98989f]">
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
