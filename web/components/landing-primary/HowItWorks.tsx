import { Brain, Mic, MonitorDown, SlidersHorizontal } from "lucide-react";

/**
 * Each step carries a small drawn figure rather than only an icon.
 *
 * Four icon-and-paragraph cards asked the reader to build the mental picture
 * themselves; these show the actual shape of each stage — a progress arc, a
 * filled form, live levels, streaming text — so the sequence can be understood
 * from a scroll-past. They are CSS and SVG, not screenshots, so nothing here
 * can fall out of date silently.
 */

/**
 * 01 — the installer. The arc carries the progress; the lines beside it say
 * what is actually being fetched, which is the part a bare ring leaves out.
 */
function InstallArt() {
  const R = 22;
  const C = 2 * Math.PI * R;
  return (
    <div className="flex size-full items-center gap-3.5">
      <svg viewBox="0 0 60 60" className="h-full w-auto shrink-0" aria-hidden="true">
        <circle
          cx="30"
          cy="30"
          r={R}
          fill="none"
          stroke="currentColor"
          strokeWidth="3.5"
          className="text-white/[0.07]"
        />
        {/* Draws itself as the section scrolls in: --dash is the full
            circumference, so the arc starts empty and fills to the 78% mark. */}
        <circle
          cx="30"
          cy="30"
          r={R}
          fill="none"
          stroke="currentColor"
          strokeWidth="3.5"
          strokeLinecap="round"
          strokeDasharray={C}
          strokeDashoffset={C * 0.22}
          transform="rotate(-90 30 30)"
          style={{ "--dash": C } as React.CSSProperties}
          className="mf-draw-stroke text-brand-400/85"
        />
        <path
          d="M30 23v11m0 0-4-4m4 4 4-4"
          fill="none"
          stroke="currentColor"
          strokeWidth="2.5"
          strokeLinecap="round"
          strokeLinejoin="round"
          className="text-ink-secondary"
        />
      </svg>

      <div className="min-w-0 flex-1 space-y-1.5">
        <p className="truncate font-mono text-[9px] uppercase tracking-[0.12em] text-ink-tertiary">
          MeetingFlow.dmg
        </p>
        <span className="block h-1.5 w-full overflow-hidden rounded-full bg-white/[0.07]">
          <span className="mf-draw-x block h-full w-[78%] rounded-full bg-brand-400/70" />
        </span>
        <p className="font-mono text-[9px] tracking-[0.1em] text-ink-faint">
          Signed &amp; notarised
        </p>
      </div>
    </div>
  );
}

/** 02 — context fields, the last one still filling. */
function ContextArt() {
  const rows = [
    // Short labels on purpose: at the four-column breakpoint each card is
    // ~250px wide, and anything longer truncates to an ellipsis.
    { label: "Résumé", w: "w-full", done: true },
    { label: "Role", w: "w-4/5", done: true },
    { label: "Job", w: "w-3/5", done: false },
  ];
  return (
    <div className="flex size-full flex-col justify-center gap-2">
      {rows.map((row) => (
        <div key={row.label} className="flex items-center gap-2">
          <span
            className={`size-1.5 shrink-0 rounded-full ${
              row.done ? "bg-brand-400/70" : "bg-brand-400/30"
            }`}
          />
          <span className="w-[46px] shrink-0 font-mono text-[8px] uppercase tracking-[0.1em] text-ink-faint">
            {row.label}
          </span>
          <span className="h-1.5 flex-1 rounded-full bg-white/[0.05]">
            <span
              className={`block h-full rounded-full ${row.w} ${
                row.done ? "bg-white/[0.16]" : "mf-draw-x bg-brand-400/45"
              }`}
            />
          </span>
        </div>
      ))}
    </div>
  );
}

/**
 * 03 — two independent audio lanes running at once. Labelling them is the
 * point: the app hears the room and you separately, which is why it can tell
 * a question from your own answer.
 */
function ListenArt() {
  const bars = [40, 72, 28, 90, 55, 78, 34, 96, 46, 68, 30, 84];
  const lanes = [
    { id: "sys", label: "SYS", tone: "bg-brand-400/60", offset: 0 },
    { id: "mic", label: "MIC", tone: "bg-info/50", offset: 5 },
  ];
  return (
    <div className="flex size-full flex-col justify-center gap-2">
      {lanes.map((lane) => (
        <div key={lane.id} className="flex items-center gap-2">
          <span className="w-6 shrink-0 font-mono text-[8px] tracking-[0.1em] text-ink-faint">
            {lane.label}
          </span>
          <div className="mf-wave flex h-5 flex-1 items-end gap-[3px]">
            {bars.map((h, i) => (
              <span
                key={i}
                className={`w-full rounded-[1px] ${lane.tone}`}
                style={
                  {
                    height: `${bars[(i + lane.offset) % bars.length] * 0.2 + 3}px`,
                    // Each bar trails the one before it, so the pair of lanes
                    // reads as sound travelling rather than bars blinking.
                    "--i": i + lane.offset,
                  } as React.CSSProperties
                }
              />
            ))}
          </div>
        </div>
      ))}
    </div>
  );
}

/** 04 — an answer arriving a token at a time. */
function AnswerArt() {
  return (
    <div className="flex size-full flex-col justify-center gap-2">
      <p className="font-mono text-[8px] uppercase tracking-[0.12em] text-brand-300/80">
        Drafting
      </p>
      <span className="h-1.5 w-full rounded-full bg-brand-400/40" />
      <span className="h-1.5 w-11/12 rounded-full bg-brand-400/28" />
      <span className="flex items-center gap-1">
        <span className="h-1.5 w-1/2 rounded-full bg-brand-400/20" />
        {/* The caret is the whole point: the answer is still being written. */}
        <span className="mf-caret h-3 w-0.5 rounded-full bg-brand-300" />
      </span>
    </div>
  );
}

const steps = [
  {
    icon: MonitorDown,
    art: InstallArt,
    title: "Install and sign in",
    body: "One download for macOS, with Windows on the way. Your plan and context sync from your account the first time you launch it.",
  },
  {
    icon: SlidersHorizontal,
    art: ContextArt,
    title: "Add your context",
    body: "Paste your resume, the role and the job description once. Every session after that starts already knowing your background.",
  },
  {
    icon: Mic,
    art: ListenArt,
    title: "Start the meeting",
    body: "The app captures system audio and your microphone. Streaming transcription detects the moment a speaker finishes, so an answer starts without waiting out a silence timer. An on-device engine is available if you would rather no audio left your machine.",
  },
  {
    icon: Brain,
    art: AnswerArt,
    title: "Read the answer",
    body: "A response streams into the overlay as the question lands — grounded in your own experience, invisible to everyone else.",
  },
];

export function HowItWorks() {
  return (
    <section
      id="how-it-works"
      className="scroll-mt-24 border-b border-hairline-subtle px-6 py-24 md:px-10"
    >
      <div className="mx-auto max-w-content">
        <div className="mf-enter max-w-2xl">
          <p className="mf-eyebrow mf-eyebrow-rule">How it works</p>
          <h2 className="mt-4 font-display text-[clamp(1.9rem,4vw,2.75rem)] font-extrabold tracking-tight text-ink">
            Four steps, then it stays out of your way
          </h2>
          <p className="mt-4 text-[15px] leading-relaxed text-ink-secondary">
            No bot joins the call, no calendar integration, no meeting link to
            paste. It listens to whatever your speakers are playing.
          </p>
        </div>

        {/*
          Four cards sitting in a row read as four parallel options; this is a
          sequence. Each card carries a numbered node and a rule running off
          its right edge, and because the cards are separated by a single
          hairline the rules meet across the whole row — one continuous rail
          on desktop, a per-card marker once the grid wraps. The rail draws
          itself in on scroll, so the order is legible before any of the text
          has been read.
        */}
        <ol className="mf-cascade mt-14 grid gap-px overflow-hidden rounded-2xl border border-hairline-subtle bg-hairline-subtle md:grid-cols-2 lg:grid-cols-4">
          {steps.map((step, i) => {
            const Icon = step.icon;
            const Art = step.art;
            const last = i === steps.length - 1;

            return (
              <li
                key={step.title}
                className="group relative flex flex-col bg-surface-base p-7 transition-colors duration-300 hover:bg-surface-raised"
              >
                {/* ── Rail ─────────────────────────────────────────────── */}
                <div className="flex items-center gap-3">
                  <span className="tabular relative flex size-8 shrink-0 items-center justify-center rounded-full border border-brand-400/35 bg-brand-400/[0.07] text-[11px] font-bold text-brand-300 transition-colors duration-300 group-hover:border-brand-400/60 group-hover:bg-brand-400/15">
                    {String(i + 1).padStart(2, "0")}
                  </span>
                  <span
                    aria-hidden="true"
                    className={`mf-draw-x h-px flex-1 ${
                      last
                        ? "bg-gradient-to-r from-hairline to-transparent"
                        : "bg-hairline"
                    }`}
                  />
                  <Icon className="size-4 shrink-0 text-ink-faint transition-colors duration-300 group-hover:text-brand-300" />
                </div>

                {/* ── Figure ───────────────────────────────────────────── */}
                <div
                  aria-hidden="true"
                  className="mf-lit relative mt-6 h-24 overflow-hidden rounded-xl border border-hairline-subtle bg-surface-sunken/70 px-3.5 py-3 transition-colors duration-300 group-hover:border-hairline"
                >
                  <Art />
                </div>

                <h3 className="mt-6 font-display text-[15px] font-bold text-ink">
                  {step.title}
                </h3>
                <p className="mt-2 text-[13px] leading-relaxed text-ink-tertiary">
                  {step.body}
                </p>
              </li>
            );
          })}
        </ol>
      </div>
    </section>
  );
}
