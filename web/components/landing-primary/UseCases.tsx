import {
  Briefcase,
  GraduationCap,
  Handshake,
  Headphones,
  Presentation,
  Sparkles,
  Users,
  type LucideIcon,
} from "lucide-react";

/**
 * Use cases, led by a week of somebody's actual calendar.
 *
 * The positioning claim — "every meeting, not just interviews" — is a breadth
 * claim, and breadth is a shape before it is a sentence. So the section opens
 * with five days of meetings drawn as a schedule, every one of them a call
 * Meeting Flow sits in, with the interview as a single Thursday block rather
 * than the whole week. A reader who looks at nothing else has still seen the
 * argument.
 *
 * Under it, the six cases in a card grid, each carrying the exchange as the
 * overlay actually renders it: the question in the transcript's blue, the
 * drafted answer in brand amber.
 */

/* ────────────────────────────────────────────────────────────────────────────
   The week
   ──────────────────────────────────────────────────────────────────────────── */

type Block = {
  label: string;
  /** Grid row start (1 = 09:00) and how many 1-hour rows it spans. */
  start: number;
  span: number;
  /** The interview gets the accent, to show it is one block among many. */
  accent?: boolean;
};

const WEEK: { day: string; date: string; blocks: Block[] }[] = [
  {
    day: "Mon",
    date: "11",
    blocks: [
      { label: "Standup", start: 1, span: 1 },
      { label: "Discovery call", start: 3, span: 2 },
    ],
  },
  {
    day: "Tue",
    date: "12",
    blocks: [
      { label: "Account review", start: 2, span: 2 },
      { label: "1:1", start: 5, span: 1 },
    ],
  },
  {
    day: "Wed",
    date: "13",
    blocks: [
      { label: "Investor call", start: 1, span: 2 },
      { label: "Support escalation", start: 4, span: 1 },
    ],
  },
  {
    day: "Thu",
    date: "14",
    blocks: [
      { label: "Final round", start: 2, span: 2, accent: true },
      { label: "Team sync", start: 5, span: 1 },
    ],
  },
  {
    day: "Fri",
    date: "15",
    blocks: [
      { label: "Renewal call", start: 1, span: 2 },
      { label: "Training session", start: 4, span: 2 },
    ],
  },
];

const HOURS = ["09", "10", "11", "12", "13", "14"];

function WeekGrid() {
  return (
    <div className="mf-lit relative overflow-hidden rounded-2xl border border-hairline-subtle bg-surface-raised p-4 md:p-5">
      <span
        aria-hidden="true"
        className="pointer-events-none absolute inset-x-12 top-0 h-px bg-gradient-to-r from-transparent via-brand-400/35 to-transparent"
      />

      <div className="flex flex-wrap items-center justify-between gap-3">
        <p className="font-mono text-[10px] font-semibold uppercase tracking-[0.16em] text-ink-faint">
          One week · every call assisted
        </p>
        <p className="flex items-center gap-3 font-mono text-[9.5px] uppercase tracking-[0.1em]">
          <span className="flex items-center gap-1.5 text-ink-tertiary">
            <span className="size-2 rounded-[3px] border border-hairline bg-white/[0.06]" />
            Meetings
          </span>
          <span className="flex items-center gap-1.5 text-brand-300">
            <span className="size-2 rounded-[3px] border border-brand-400/50 bg-brand-400/25" />
            Interview
          </span>
        </p>
      </div>

      <div className="mt-4 flex gap-2 overflow-x-auto pb-1">
        {/* Hour rail */}
        <div
          aria-hidden="true"
          className="grid shrink-0 pt-7"
          style={{ gridTemplateRows: `repeat(${HOURS.length}, 30px)` }}
        >
          {HOURS.map((hour) => (
            <span
              key={hour}
              className="tabular pr-1 text-right font-mono text-[8.5px] leading-none text-ink-faint"
            >
              {hour}
            </span>
          ))}
        </div>

        {WEEK.map(({ day, date, blocks }) => (
          <div key={day} className="min-w-[92px] flex-1">
            <p className="flex items-baseline justify-center gap-1 pb-2 text-center">
              <span className="font-mono text-[9.5px] uppercase tracking-[0.12em] text-ink-tertiary">
                {day}
              </span>
              <span className="tabular font-display text-[12px] font-bold text-ink-secondary">
                {date}
              </span>
            </p>

            <div
              className="relative grid gap-px rounded-lg border border-hairline-subtle bg-hairline-subtle/60 p-px"
              style={{ gridTemplateRows: `repeat(${HOURS.length}, 30px)` }}
            >
              {/* Empty hour cells behind the blocks, so a light day still
                  reads as a day rather than as missing data. */}
              {HOURS.map((hour) => (
                <span key={hour} className="bg-surface-sunken/80" />
              ))}

              {blocks.map((block) => (
                <span
                  key={block.label}
                  style={{
                    gridRow: `${block.start} / span ${block.span}`,
                    gridColumn: 1,
                  }}
                  className={`mf-grow z-10 m-px flex items-center justify-center rounded-[5px] border px-1.5 text-center text-[9.5px] font-medium leading-tight transition-colors duration-300 ${
                    block.accent
                      ? "border-brand-400/50 bg-brand-400/20 text-brand-200 shadow-[0_0_16px_-6px_rgb(255_194_0/0.8)]"
                      : "border-hairline bg-white/[0.055] text-ink-secondary hover:border-brand-400/30 hover:bg-brand-400/[0.08]"
                  }`}
                >
                  {block.label}
                </span>
              ))}
            </div>
          </div>
        ))}
      </div>

      <p className="mt-4 flex items-center gap-2 border-t border-hairline-subtle pt-3.5 text-[12.5px] text-ink-tertiary">
        <Sparkles className="size-3.5 shrink-0 text-brand-400" />
        The interview copilots cover one block on Thursday. Meeting Flow covers
        the week.
      </p>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   The six cases
   ──────────────────────────────────────────────────────────────────────────── */

type UseCase = {
  icon: LucideIcon;
  title: string;
  tag: string;
  prompt: string;
  answer: string;
};

const CASES: UseCase[] = [
  {
    icon: Handshake,
    title: "Sales & discovery calls",
    tag: "Revenue",
    prompt: "How is this different from what we already pay for?",
    answer:
      "Pulls the differentiator from the battlecard you loaded and frames it against the objection actually raised — not the one you rehearsed.",
  },
  {
    icon: Headphones,
    title: "Client & account reviews",
    tag: "Retention",
    prompt: "Can you explain why the migration slipped?",
    answer:
      "Turns the timeline you pasted in beforehand into a calm, specific explanation while the client is still mid-sentence.",
  },
  {
    icon: Briefcase,
    title: "Job interviews",
    tag: "Hiring",
    prompt: "Tell me about a time you disagreed with your manager.",
    answer:
      "Finds the real project on your résumé, the trade-off you argued and how it landed. Your experience, not a STAR template.",
  },
  {
    icon: Presentation,
    title: "Investor pitches",
    tag: "Fundraising",
    prompt: "What are your unit economics at scale?",
    answer:
      "Keeps your real numbers in front of you, so the answer stays consistent across every meeting that week.",
  },
  {
    icon: Users,
    title: "Standups & reviews",
    tag: "Internal",
    prompt: "Where did last sprint's estimate go wrong?",
    answer:
      "Reconstructs the week from the notes you fed it, so you answer with specifics instead of a vague apology.",
  },
  {
    icon: GraduationCap,
    title: "Lectures & training",
    tag: "Learning",
    prompt: "Any questions on the retention model before we move on?",
    answer:
      "Follows the session live and drafts the question worth asking, with the full transcript kept for afterwards.",
  },
];

export function UseCases() {
  return (
    <section
      id="use-cases"
      className="relative isolate scroll-mt-24 overflow-hidden border-b border-hairline-subtle px-6 py-24 md:px-10"
    >
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="absolute inset-0 bg-lattice opacity-20" />
        <div className="absolute -top-20 right-[10%] size-[480px] rounded-full bg-[radial-gradient(circle,rgb(212_155_41/0.08),transparent_70%)] blur-3xl" />
      </div>

      <div className="mx-auto max-w-content">
        {/* ── Header ─────────────────────────────────────────────────────── */}
        <div className="mf-enter flex flex-col justify-between gap-6 md:flex-row md:items-end">
          <div className="max-w-xl">
            <p className="mf-eyebrow mf-eyebrow-rule">Use cases</p>
            <h2 className="mt-4 font-display text-[clamp(1.9rem,4vw,2.75rem)] font-extrabold tracking-tight text-ink">
              Every meeting where the pause costs you
            </h2>
          </div>
          <p className="max-w-sm text-[14px] leading-relaxed text-ink-secondary md:pb-1.5">
            Same loop each time — it hears the question, finds the relevant part
            of your context, and writes what you would have said with another
            thirty seconds.
          </p>
        </div>

        {/* ── The week ───────────────────────────────────────────────────── */}
        <div className="mf-enter mt-12">
          <WeekGrid />
        </div>

        {/* ── The cases ──────────────────────────────────────────────────── */}
        <div className="mf-cascade mt-4 grid gap-4 md:grid-cols-2 lg:grid-cols-3">
          {CASES.map(({ icon: Icon, title, tag, prompt, answer }) => (
            <article
              key={title}
              className="mf-sweep mf-lit group relative flex flex-col overflow-hidden rounded-2xl border border-hairline-subtle bg-surface-raised p-5 transition-all duration-300 hover:-translate-y-0.5 hover:border-brand-400/30"
            >
              <span
                aria-hidden="true"
                className="pointer-events-none absolute inset-x-8 top-0 h-px bg-gradient-to-r from-transparent to-transparent transition-colors duration-300 group-hover:via-brand-400/45"
              />

              <header className="flex items-center gap-3">
                <span className="flex size-10 shrink-0 items-center justify-center rounded-xl border border-hairline bg-gradient-to-b from-white/[0.07] to-white/[0.02] text-ink-secondary shadow-[inset_0_1px_0_rgb(255_255_255/0.08)] transition-all duration-300 group-hover:scale-105 group-hover:border-brand-400/35 group-hover:text-brand-300">
                  <Icon className="size-[17px]" />
                </span>
                <span className="min-w-0">
                  <h3 className="truncate font-display text-[14.5px] font-bold leading-tight text-ink">
                    {title}
                  </h3>
                  <span className="mt-0.5 flex items-center gap-1.5 font-mono text-[9px] font-semibold uppercase tracking-[0.16em] text-ink-faint">
                    <span
                      aria-hidden="true"
                      className="h-px w-4 bg-gradient-to-r from-brand-400/60 to-transparent transition-all duration-300 group-hover:w-7"
                    />
                    {tag}
                  </span>
                </span>
              </header>

              {/* The exchange, as the overlay draws it. */}
              <div className="mt-4 flex flex-1 flex-col gap-2">
                <p className="rounded-xl rounded-bl-md border border-info/20 bg-info/[0.05] px-3.5 py-2.5 text-[12.5px] leading-relaxed text-ink-secondary">
                  <span className="mb-1 block font-mono text-[9px] font-bold uppercase tracking-[0.14em] text-info">
                    Heard
                  </span>
                  {prompt}
                </p>
                <p className="flex-1 rounded-xl rounded-br-md border border-brand-400/20 bg-brand-400/[0.05] px-3.5 py-2.5 text-[12.5px] leading-relaxed text-ink-secondary transition-colors duration-300 group-hover:border-brand-400/35">
                  <span className="mb-1 flex items-center gap-1.5 font-mono text-[9px] font-bold uppercase tracking-[0.14em] text-brand-300">
                    Drafted
                    <span
                      aria-hidden="true"
                      className="size-1 rounded-full bg-brand-400 opacity-0 transition-opacity duration-300 group-hover:animate-ping group-hover:opacity-100"
                    />
                  </span>
                  {answer}
                </p>
              </div>
            </article>
          ))}
        </div>
      </div>
    </section>
  );
}
