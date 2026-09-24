import Link from "next/link";
import { ArrowRight, CalendarRange, EyeOff, Wallet } from "lucide-react";
import { SectionBadge } from "./SectionBadge";

/**
 * The three sentences that decide whether a visitor keeps reading.
 *
 * Everything else on this page is detail; this section is the argument. Each
 * pillar states one thing the category leaders cannot state, leads with the
 * figure that proves it, and carries a small drawn figure rather than a stock
 * icon so the claim is legible before the paragraph is read.
 *
 * Deliberately placed before the feature grid: a visitor who understands the
 * positioning in eight seconds reads the rest of the page differently.
 */

/** 01 — the spread of meeting types, drawn as a week of calls. */
function EveryMeetingArt() {
  const week = [
    { label: "Interview", w: "w-full", lit: true },
    { label: "Sales call", w: "w-4/5", lit: true },
    { label: "Client review", w: "w-[68%]", lit: true },
    { label: "Standup", w: "w-1/2", lit: true },
  ];
  return (
    <div className="flex size-full flex-col justify-center gap-1.5">
      {week.map((row) => (
        <div key={row.label} className="flex items-center gap-2">
          <span className="w-[68px] shrink-0 truncate font-mono text-[10px] uppercase tracking-[0.08em] text-ink-faint">
            {row.label}
          </span>
          <span className="h-1.5 flex-1 rounded-full bg-white/[0.05]">
            <span
              className={`mf-draw-x block h-full rounded-full ${row.w} ${
                row.lit ? "bg-brand-400/55" : "bg-white/[0.12]"
              }`}
            />
          </span>
        </div>
      ))}
    </div>
  );
}

/**
 * 02 — the paywall comparison, as two bars. The point is not that we are
 * cheaper in general; it is that the same capability sits behind a 15× price
 * on the other side.
 */
function StealthPriceArt() {
  return (
    <div className="flex size-full flex-col justify-center gap-2.5">
      <div className="flex items-center gap-2">
        <span className="w-[68px] shrink-0 font-mono text-[10px] uppercase tracking-[0.08em] text-brand-300/80">
          Us
        </span>
        <span className="h-2 flex-1 rounded-full bg-white/[0.05]">
          <span className="mf-draw-x block h-full w-[7%] min-w-[10px] rounded-full bg-brand-400/70" />
        </span>
        <span className="tabular shrink-0 font-mono text-[11px] font-bold text-brand-300">
          $0
        </span>
      </div>
      <div className="flex items-center gap-2">
        <span className="w-[68px] shrink-0 font-mono text-[10px] uppercase tracking-[0.08em] text-ink-faint">
          Cluely
        </span>
        <span className="h-2 flex-1 rounded-full bg-white/[0.05]">
          <span className="mf-draw-x block h-full w-full rounded-full bg-white/[0.14]" />
        </span>
        <span className="tabular shrink-0 font-mono text-[11px] font-bold text-ink-tertiary">
          $150
        </span>
      </div>
      <p className="pl-[76px] font-mono text-[10px] uppercase tracking-[0.08em] text-ink-faint">
        per month, for stealth
      </p>
    </div>
  );
}

/**
 * 03 — the price ladder, ours anchored at the bottom.
 *
 * Each column is named under its bar: four unlabelled bars are a shape, and
 * the shape is only an argument once the reader knows whose money it is.
 */
function PriceLadderArt() {
  const rungs = [
    { label: "Us", price: "$9.99", h: "h-[22%]", lit: true },
    { label: "Cluely", price: "$19.99", h: "h-[44%]", lit: false },
    { label: "LockedIn", price: "$49.99", h: "h-[72%]", lit: false },
    { label: "Final Rnd", price: "$90", h: "h-full", lit: false },
  ];
  return (
    <div className="flex size-full flex-col">
      <div className="flex flex-1 items-end gap-2">
        {rungs.map((rung) => (
          <div
            key={rung.label}
            className="flex h-full flex-1 flex-col justify-end gap-1"
          >
            <span
              className={`tabular text-center font-mono text-[10.5px] font-bold ${
                rung.lit ? "text-brand-300" : "text-ink-faint"
              }`}
            >
              {rung.price}
            </span>
            <span
              className={`mf-grow-y w-full rounded-t-[3px] ${rung.h} ${
                rung.lit
                  ? "bg-gradient-to-t from-brand-400/70 to-brand-400/25"
                  : "bg-white/[0.07]"
              }`}
            />
          </div>
        ))}
      </div>
      <div className="mt-1.5 flex gap-2 border-t border-hairline-subtle pt-1.5">
        {rungs.map((rung) => (
          <span
            key={rung.label}
            className={`flex-1 truncate text-center font-mono text-[10px] uppercase tracking-[0.06em] ${
              rung.lit ? "text-brand-300/80" : "text-ink-faint"
            }`}
          >
            {rung.label}
          </span>
        ))}
      </div>
    </div>
  );
}

const pillars = [
  {
    icon: CalendarRange,
    art: EveryMeetingArt,
    stat: "Any call",
    title: "Built for every meeting",
    body: "Use the same live AI assistant in a sales call, client review, standup, presentation, lecture, or interview. It listens to your system audio instead of relying on a meeting-specific integration.",
  },
  {
    icon: EyeOff,
    art: StealthPriceArt,
    stat: "$0 extra",
    title: "Stealth is not the upsell",
    body: "The overlay is excluded from screen capture by the operating system on every tier, free included. Cluely puts the same invisibility behind a $149.99/month plan and ships a visible overlay below it.",
  },
  {
    icon: Wallet,
    art: PriceLadderArt,
    stat: "From $9.99",
    title: "The lowest price in the category",
    body: "Paid plans start at $9.99 a month with a free tier underneath, against $19.99 to $90 elsewhere. Allowances follow real transcription and model cost, so nobody subsidises a heavy user you never met.",
  },
];

export function ValuePillars() {
  return (
    <section
      id="why"
      className="mf-seam relative isolate scroll-mt-24 border-b border-hairline-subtle px-6 py-24 md:px-10"
    >
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
        <div className="absolute -top-32 left-1/2 h-[420px] w-[800px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.08),transparent_70%)] blur-3xl" />
        <div className="absolute inset-0 bg-lattice opacity-20" />
      </div>

      <div className="mx-auto max-w-content">
        <div className="mf-enter flex flex-col justify-between gap-6 md:flex-row md:items-end">
          <div className="max-w-2xl">
            <SectionBadge className="mb-4">Why Meeting Flow</SectionBadge>
            <h2 className="font-display text-[clamp(2.2rem,4.5vw,3.4rem)] font-extrabold leading-[1.04] tracking-[-0.035em] text-ink text-balance">
              Three reasons people{" "}
            <span className="text-gradient-brand">
                switch
              </span>
            </h2>
            <p className="mt-4 text-[15px] leading-relaxed text-ink-secondary text-pretty">
              Private live answers across your whole calendar, with no meeting
              bot, no stealth paywall, and a free plan to start.
            </p>
          </div>

          <Link
            href="#compare"
            className="group inline-flex shrink-0 items-center gap-2 text-[13px] font-semibold text-brand-300 transition-colors hover:text-brand-200"
          >
            See the full comparison
            <ArrowRight className="size-3.5 transition-transform duration-200 group-hover:translate-x-0.5" />
          </Link>
        </div>

        <div className="mf-cascade mt-14 grid gap-4 md:grid-cols-3">
          {pillars.map(({ icon: Icon, art: Art, stat, title, body }) => (
            <article
              key={title}
              className="group relative flex flex-col overflow-hidden rounded-[22px] border border-white/[0.05] bg-[#08080a] p-6 shadow-[0_4px_20px_-2px_rgba(0,0,0,0.3),inset_0_1px_0_0_rgba(255,255,255,0.025)] backdrop-blur-xl transition-all duration-300 hover:-translate-y-1 hover:border-white/[0.08] hover:shadow-[0_10px_30px_-4px_rgba(0,0,0,0.45),inset_0_1px_0_0_rgba(255,255,255,0.04)]"
            >
              <div className="flex items-center justify-between gap-3">
                <span className="flex size-9 items-center justify-center rounded-xl border border-white/[0.08] bg-white/[0.03] text-ink-secondary shadow-sm transition-all duration-300 group-hover:border-white/[0.08] group-hover:bg-white/[0.06] group-hover:text-white">
                  <Icon className="size-4" />
                </span>
                <span className="tabular font-display text-[15px] font-extrabold tracking-tight text-ink drop-shadow-sm">
                  {stat}
                </span>
              </div>

              <div
                aria-hidden="true"
                className="relative mt-5 h-24 overflow-hidden rounded-xl border border-white/[0.035] bg-[#000000] px-3.5 py-3 shadow-[inset_0_1px_0_rgba(255,255,255,0.02),inset_0_2px_8px_rgba(0,0,0,0.8)] transition-colors duration-300 group-hover:border-white/[0.05]"
              >
                <Art />
              </div>

              <h3 className="mt-6 font-display text-[17px] font-bold text-ink transition-colors group-hover:text-white">
                {title}
              </h3>
              <p className="mt-2 text-[13.5px] leading-relaxed text-ink-secondary text-pretty">
                {body}
              </p>
            </article>
          ))}
        </div>
      </div>
    </section>
  );
}
