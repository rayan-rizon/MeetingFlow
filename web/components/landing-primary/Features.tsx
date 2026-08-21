import { Fragment } from "react";
import {
  AudioLines,
  ChevronRight,
  Database,
  EyeOff,
  FileBarChart,
  Laptop,
  Lock,
  ShieldCheck,
  Sparkles,
  Type,
  type LucideIcon,
} from "lucide-react";

/**
 * The feature grid.
 *
 * Six capabilities, each carrying a replica of the panel it describes rather
 * than an icon and a paragraph. A feature grid made of icons asks the reader
 * to imagine the product; this shows it — and shows it in the site's own
 * tokens, so nothing here can drift out of date the way a captured screenshot
 * would.
 *
 * The heading is set enormous and the supporting copy sits beside it rather
 * than beneath: it gives the section a masthead, and it stops the six cards
 * from reading as the start of an undifferentiated scroll.
 */

/* ────────────────────────────────────────────────────────────────────────────
   Shared shell
   ──────────────────────────────────────────────────────────────────────────── */

function Card({
  icon: Icon,
  title,
  body,
  children,
  className = "",
}: {
  icon: LucideIcon;
  /** Two lines by design — the reference rhythm is a stacked title. */
  title: [string, string];
  body: string;
  children: React.ReactNode;
  className?: string;
}) {
  return (
    <article
      className={`mf-lit group relative flex flex-col overflow-hidden rounded-[22px] border border-hairline-subtle bg-gradient-to-b from-[#141318]/90 via-[#0d0d11]/95 to-[#08080a] p-5 shadow-[0_20px_50px_-20px_rgb(0_0_0/0.9)] backdrop-blur-xl transition-all duration-300 hover:border-brand-400/30 hover:shadow-[0_24px_60px_-20px_rgb(0_0_0/0.95),0_0_34px_-14px_rgb(255_194_0/0.35)] md:p-6 ${className}`}
    >
      <span
        aria-hidden="true"
        className="pointer-events-none absolute inset-x-10 top-0 h-px bg-gradient-to-r from-transparent via-white/15 to-transparent transition-colors duration-300 group-hover:via-brand-400/50"
      />

      <header className="flex items-start gap-3.5">
        <span className="flex size-11 shrink-0 items-center justify-center rounded-2xl border border-hairline bg-gradient-to-b from-white/[0.07] to-white/[0.02] text-ink-secondary shadow-[inset_0_1px_0_rgb(255_255_255/0.08)] transition-all duration-300 group-hover:scale-105 group-hover:border-brand-400/35 group-hover:text-brand-300">
          <Icon className="size-[19px]" />
        </span>
        <h3 className="font-display text-[16.5px] font-bold leading-[1.25] tracking-tight text-ink">
          {title[0]}
          <br />
          {title[1]}
        </h3>
      </header>

      <p className="mt-3.5 text-[12.5px] leading-relaxed text-ink-tertiary">
        {body}
      </p>

      {/* The replica. Inset and darker than the card, so it reads as a screen
          sitting inside a surface rather than as more card. */}
      <div
        aria-hidden="true"
        className="relative mt-5 flex-1 overflow-hidden rounded-2xl border border-hairline-subtle bg-[#060608] p-3.5 shadow-[inset_0_2px_14px_rgb(0_0_0/0.85)]"
      >
        {children}
      </div>
    </article>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   01 — Dual-channel capture. Two waveforms, one playhead across both.
   ──────────────────────────────────────────────────────────────────────────── */

/** Deterministic pseudo-noise: a real random walk would change every build. */
function waveform(seed: number, count: number) {
  return Array.from({ length: count }, (_, i) => {
    const n =
      Math.sin(i * 0.7 + seed) * 0.42 +
      Math.sin(i * 1.9 + seed * 2.3) * 0.32 +
      Math.sin(i * 0.31 + seed * 4.1) * 0.26;
    return Math.max(0.1, Math.abs(n));
  });
}

function Lane({
  label,
  dot,
  tone,
  seed,
}: {
  label: string;
  dot: string;
  tone: string;
  seed: number;
}) {
  return (
    <div className="flex items-center gap-2.5">
      <span className="flex w-11 shrink-0 items-center gap-1.5">
        <span className={`size-1.5 shrink-0 rounded-full ${dot}`} />
        <span className="font-mono text-[9px] text-ink-tertiary">{label}</span>
      </span>
      <span className="mf-wave flex h-6 flex-1 items-center gap-[1.5px]">
        {waveform(seed, 42).map((v, i) => (
          <span
            key={i}
            className={`w-full rounded-[1px] ${tone}`}
            style={
              { height: `${v * 22 + 2}px`, "--i": i } as React.CSSProperties
            }
          />
        ))}
      </span>
    </div>
  );
}

function DualChannelArt() {
  return (
    <div className="relative rounded-xl border border-hairline-subtle bg-white/[0.015] px-3 py-3.5">
      {/* The playhead crossing both lanes is what says "one timeline, two
          sources" without a caption. */}
      <span
        aria-hidden="true"
        className="pointer-events-none absolute inset-y-2 left-[62%] w-px bg-brand-400/70 shadow-[0_0_10px_rgb(255_194_0/0.7)]"
      >
        <span className="absolute -top-1 left-1/2 size-1.5 -translate-x-1/2 rounded-full bg-brand-200" />
      </span>

      <div className="space-y-3">
        <Lane label="You" dot="bg-brand-400" tone="bg-brand-400/55" seed={1.2} />
        <span className="block h-px bg-hairline-subtle" />
        <Lane label="Them" dot="bg-info" tone="bg-info/45" seed={3.7} />
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   02 — Speech to text. Two turns, the second still being refined.
   ──────────────────────────────────────────────────────────────────────────── */

function TranscriptArt() {
  const turns = [
    {
      who: "You",
      at: "00:12",
      dot: "bg-brand-400",
      tone: "text-brand-300",
      text: "We should explore a phased rollout to reduce risk and keep adoption steady.",
    },
    {
      who: "Them",
      at: "00:17",
      dot: "bg-info",
      tone: "text-info",
      text: "That makes sense. What timeline are you thinking?",
    },
  ];

  return (
    <div className="flex h-full flex-col gap-2.5">
      {turns.map((turn) => (
        <div key={turn.at} className="space-y-1">
          <p className="flex items-center gap-1.5">
            <span className={`size-1.5 rounded-full ${turn.dot}`} />
            <span className={`font-mono text-[9.5px] font-bold ${turn.tone}`}>
              {turn.who}
            </span>
            <span className="tabular font-mono text-[9px] text-ink-faint">
              {turn.at}
            </span>
          </p>
          <p className="font-mono text-[10.5px] leading-[1.55] text-ink-secondary">
            {turn.text}
          </p>
        </div>
      ))}

      <div className="mt-auto flex items-center gap-2 rounded-lg border border-brand-400/20 bg-brand-400/[0.05] px-2.5 py-1.5">
        <Sparkles
          className="size-3 shrink-0 animate-spin text-brand-300"
          style={{ animationDuration: "5s" }}
        />
        <span className="font-mono text-[10px] text-brand-300">
          Refining transcript…
        </span>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   03 — Live guidance. Concentric rings behind a stack of suggestions.
   ──────────────────────────────────────────────────────────────────────────── */

function CoachingArt() {
  const cues = [
    { title: "Clarify priorities", body: "Ask what has to land this quarter." },
    { title: "Address the concern", body: "Acknowledge the budget freeze." },
    { title: "Close with next steps", body: "Confirm an owner and a date." },
  ];

  return (
    <div className="relative flex h-full min-h-[136px] items-center">
      {/*
        The rings sit in their own absolutely-positioned layer so they can
        bleed past the panel edge without adding height to it — the cue stack
        is what sets the size, and it was overflowing when the glow was part
        of the flow.
      */}
      <div
        aria-hidden="true"
        className="pointer-events-none absolute bottom-0 left-0 size-0"
      >
        {[64, 100, 140, 184].map((size, i) => (
          <span
            key={size}
            className="absolute rounded-full border border-brand-400/[0.16]"
            style={{
              width: size,
              height: size,
              left: -size / 2,
              bottom: -size / 2,
              opacity: 1 - i * 0.22,
            }}
          />
        ))}
        <span className="absolute -bottom-4 -left-4 flex size-9 items-center justify-center rounded-full bg-brand-400/15 shadow-[0_0_30px_-4px_rgb(255_194_0/0.8)]">
          <Sparkles className="size-4 text-brand-300" />
        </span>
      </div>

      <div className="relative ml-7 flex-1 space-y-1">
        {cues.map((cue) => (
          <div
            key={cue.title}
            className="flex items-center justify-between gap-2 rounded-lg border border-hairline-subtle bg-surface-overlay/85 px-2.5 py-1.5 backdrop-blur-sm"
          >
            <span className="min-w-0">
              <span className="block truncate text-[10.5px] font-semibold text-ink">
                {cue.title}
              </span>
              <span className="block truncate text-[9px] text-ink-faint">
                {cue.body}
              </span>
            </span>
            <ChevronRight className="size-3 shrink-0 text-ink-faint" />
          </div>
        ))}
        <p className="pt-0.5 text-right font-mono text-[8px] uppercase tracking-[0.12em] text-ink-faint">
          Private · only you see this
        </p>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   04 — The overlay, shown as a small meeting window with a card floating over
   the participant tiles.
   ──────────────────────────────────────────────────────────────────────────── */

function OverlayArt() {
  return (
    <div className="relative">
      <div className="overflow-hidden rounded-lg border border-hairline-subtle bg-[#0b0b0e]">
        <div className="flex items-center gap-1.5 border-b border-hairline-subtle bg-white/[0.02] px-2 py-1.5">
          <span className="flex gap-1">
            {["bg-white/15", "bg-white/15", "bg-white/15"].map((c, i) => (
              <span key={i} className={`size-1.5 rounded-full ${c}`} />
            ))}
          </span>
          <span className="tabular ml-auto font-mono text-[8.5px] text-ink-faint">
            28:34
          </span>
          <span className="rounded bg-danger/80 px-1.5 py-px text-[7.5px] font-bold text-white">
            Leave
          </span>
        </div>

        <div className="grid grid-cols-2 gap-1.5 p-2 pb-11">
          {[0, 1].map((i) => (
            <span
              key={i}
              className="flex aspect-16/11 items-center justify-center rounded-md border border-white/[0.05] bg-[radial-gradient(120%_90%_at_50%_10%,rgb(255_255_255/0.06),rgb(255_255_255/0.012))]"
            >
              <svg viewBox="0 0 24 24" fill="currentColor" className="size-4 text-white/15">
                <circle cx="12" cy="8" r="4" />
                <path d="M4 21v-2a4 4 0 0 1 4-4h8a4 4 0 0 1 4 4v2" />
              </svg>
            </span>
          ))}
        </div>
      </div>

      {/* Overlapping the window edge on purpose: it is a separate surface that
          floats above the meeting, not a panel inside it. */}
      <div className="absolute inset-x-2.5 bottom-1 flex items-center gap-2 rounded-lg border border-brand-400/40 bg-[rgb(14_13_11/0.96)] px-2.5 py-2 shadow-[0_10px_24px_-8px_rgb(0_0_0/0.95)] backdrop-blur-md">
        <Sparkles className="size-3 shrink-0 text-brand-300" />
        <span className="min-w-0">
          <span className="block truncate text-[10.5px] font-semibold text-ink">
            Meeting Flow overlay
          </span>
          <span className="block truncate text-[9px] text-ink-faint">
            Always private. Never shared.
          </span>
        </span>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   05 — History. A list of sessions, because that is literally the screen.
   ──────────────────────────────────────────────────────────────────────────── */

function HistoryArt() {
  const sessions = [
    { name: "Renewal call — Northwind", when: "Today, 10:42" },
    { name: "Design partner sync", when: "Yesterday, 16:15" },
    { name: "Platform role — final round", when: "12 Aug, 09:30" },
  ];

  return (
    <div className="space-y-1.5">
      <p className="flex items-center justify-between font-mono text-[8.5px] uppercase tracking-[0.14em] text-ink-faint">
        All sessions
        <span className="tabular normal-case tracking-normal">3 of 41</span>
      </p>

      {sessions.map((session) => (
        <div
          key={session.name}
          className="flex items-center gap-2 rounded-lg border border-hairline-subtle bg-white/[0.02] px-2.5 py-1.5"
        >
          <FileBarChart className="size-3.5 shrink-0 text-brand-300/70" />
          <span className="min-w-0 flex-1">
            <span className="block truncate text-[10.5px] font-medium text-ink">
              {session.name}
            </span>
            <span className="block truncate font-mono text-[9px] text-ink-faint">
              {session.when}
            </span>
          </span>
          <span className="flex shrink-0 items-center gap-0.5 rounded-md border border-hairline-subtle bg-white/[0.04] px-1.5 py-0.5 text-[9px] text-ink-tertiary">
            Report
            <ChevronRight className="size-2.5" />
          </span>
        </div>
      ))}
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   06 — Where the audio goes. Three nodes and two arrows.
   ──────────────────────────────────────────────────────────────────────────── */

function PrivacyArt() {
  const nodes = [
    { icon: Laptop, label: "Your Mac", lit: false },
    { icon: Lock, label: "On-device engine", lit: true },
    { icon: Database, label: "Encrypted vault", lit: false },
  ];

  return (
    <div className="flex h-full flex-col justify-center">
      <div className="flex items-stretch justify-between gap-1.5">
        {nodes.map(({ icon: Icon, label, lit }, i) => (
          <Fragment key={label}>
            <div
              className={`flex flex-1 flex-col items-center justify-center gap-1.5 rounded-lg border px-1.5 py-3 text-center ${
                lit
                  ? "border-brand-400/40 bg-brand-400/[0.07]"
                  : "border-hairline-subtle bg-white/[0.02]"
              }`}
            >
              <Icon
                className={`size-4 ${lit ? "text-brand-300" : "text-ink-tertiary"}`}
              />
              <span
                className={`text-[8.5px] leading-tight ${
                  lit ? "text-brand-300" : "text-ink-faint"
                }`}
              >
                {label}
              </span>
            </div>
            {i < nodes.length - 1 ? (
              <span className="flex shrink-0 items-center text-ink-faint">
                <ChevronRight className="size-3" />
              </span>
            ) : null}
          </Fragment>
        ))}
      </div>

      <p className="mt-2.5 text-center font-mono text-[8.5px] uppercase tracking-[0.12em] text-ink-faint">
        On-device mode · nothing leaves your Mac
      </p>
    </div>
  );
}

/* ──────────────────────────────────────────────────────────────────────────── */

export function Features() {
  return (
    <section
      id="features"
      className="mf-seam relative isolate scroll-mt-24 border-b border-hairline-subtle bg-[#060608] px-6 py-24 md:px-10 lg:py-28"
    >
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
        <div className="absolute -top-32 left-[8%] size-[600px] rounded-full bg-[radial-gradient(circle,rgb(212_155_41/0.12),transparent_70%)] blur-2xl" />
        <div className="absolute top-1/3 right-[5%] size-[540px] rounded-full bg-[radial-gradient(circle,rgb(180_120_30/0.09),transparent_70%)] blur-2xl" />
        <div className="absolute bottom-6 left-1/3 size-[680px] rounded-full bg-[radial-gradient(circle,rgb(212_155_41/0.06),transparent_70%)] blur-3xl" />
        <div className="absolute inset-0 bg-lattice opacity-30" />
      </div>

      <div className="mx-auto max-w-content">
        {/* ── Masthead ───────────────────────────────────────────────────── */}
        <div className="mf-enter flex flex-col justify-between gap-8 lg:flex-row lg:items-end">
          <div>
            <span className="inline-flex items-center gap-2 rounded-full border border-hairline bg-white/[0.04] px-3.5 py-1.5 shadow-[0_0_14px_rgb(255_194_0/0.08)]">
              <Sparkles
                className="size-3 animate-spin text-brand-300"
                style={{ animationDuration: "6s" }}
              />
              <span className="font-mono text-[11px] font-semibold uppercase tracking-[0.16em] text-brand-300">
                Features
              </span>
            </span>

            <h2 className="mt-5 font-display text-[clamp(3rem,7vw,5.5rem)] font-extrabold leading-[0.88] tracking-[-0.045em]">
              <span className="block bg-gradient-to-br from-white via-[#ede6dd] to-[#b9af9f] bg-clip-text text-transparent">
                Core
              </span>
              <span className="block bg-gradient-to-br from-[#dfd5c4] via-[#d49b29] to-[#8c6a2e] bg-clip-text text-transparent">
                Features
              </span>
            </h2>
          </div>

          <div className="flex max-w-md items-start gap-4 lg:pb-2">
            <span
              aria-hidden="true"
              className="relative h-14 w-px shrink-0 bg-gradient-to-b from-brand-400 via-brand-400/40 to-transparent"
            >
              <span className="absolute -left-[3.5px] top-0 size-2 animate-pulse rounded-full bg-brand-200 shadow-[0_0_12px_rgb(255_194_0/0.95)]" />
            </span>
            <p className="text-[14px] leading-relaxed text-ink-secondary">
              Meeting Flow hears both sides of a live call, transcribes them as
              separate speakers, and surfaces private guidance in an overlay
              only you can see — in any meeting, not just interviews.
            </p>
          </div>
        </div>

        {/* ── Bento ──────────────────────────────────────────────────────── */}
        <div className="mf-cascade mt-14 grid grid-cols-1 gap-4 md:grid-cols-2 lg:grid-cols-3">
          <Card
            icon={AudioLines}
            title={["Dual-Channel", "Audio Capture"]}
            body="Your microphone and the call's own audio are captured as two separate lanes on one timeline, so the app always knows which side is talking."
          >
            <DualChannelArt />
          </Card>

          <Card
            icon={Type}
            title={["Hybrid", "Speech-to-Text"]}
            body="Streaming transcription with speaker labels and turn detection, refined as it goes — cloud for the fastest turns, or a local Whisper engine instead."
          >
            <TranscriptArt />
          </Card>

          <Card
            icon={Sparkles}
            title={["Real-Time", "AI Guidance"]}
            body="Suggestions the moment a question lands, grounded in the résumé, deal notes or job description you loaded — with likely follow-ups drafted ahead."
          >
            <CoachingArt />
          </Card>

          <Card
            icon={EyeOff}
            title={["Invisible", "Overlay"]}
            body="Excluded from screen capture by macOS itself, so it never appears on a shared screen or in a recording. Included on every plan, free one included."
          >
            <OverlayArt />
          </Card>

          <Card
            icon={FileBarChart}
            title={["Session Reports", "& History"]}
            body="Talk ratio, every question and how it was categorised, the screens you captured and written feedback — kept in your account and exportable as a PDF."
          >
            <HistoryArt />
          </Card>

          <Card
            icon={ShieldCheck}
            title={["Privacy-First", "Architecture"]}
            body="No audio is recorded or stored. Context is encrypted and never used to train external models, and the on-device engine keeps everything on your Mac."
          >
            <PrivacyArt />
          </Card>
        </div>
      </div>
    </section>
  );
}
