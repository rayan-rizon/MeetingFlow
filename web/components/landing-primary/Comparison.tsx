import Link from "next/link";
import { ArrowRight, Check, Minus, X } from "lucide-react";

/**
 * The comparison scorecard.
 *
 * Built to survive scrutiny: every competitor figure is the advertised list
 * price from that vendor's own pricing page, the date it was checked is
 * printed underneath, and the rows include the one we lose. A table that wins
 * every row is read as marketing; a table with an honest gap in it is read as
 * a fact sheet.
 *
 * Compact by construction. The first version stacked a caption under every
 * tick, which pushed rows to ~72px and turned nine capabilities into a screen
 * and a half of scrolling. Here a cell is a single 28px line — a mark, or a
 * mark with four words beside it — so the whole comparison fits in one view
 * and can actually be compared. The three figures that matter are lifted out
 * above the table, because most readers will take those and leave.
 *
 * Two renderings of one dataset: a real <table> from `md` up, and a stack of
 * cards below it. Not a horizontally scrolling table — on a phone that makes
 * the reader scrub sideways to find the column they came for.
 */

type Cell =
  | { kind: "yes"; note?: string }
  | { kind: "no"; note?: string }
  | { kind: "partial"; note?: string }
  | { kind: "price"; note: string };

type Row = { label: string; us: Cell; them: Cell[] };

const RIVALS = ["Cluely", "Final Round", "LockedIn", "Meeting bots"];

/** The three numbers a skimmer should leave with. */
const HEADLINES = [
  { figure: "$9.99", label: "Our entry plan", against: "vs $19.99 – $90 elsewhere" },
  { figure: "$0", label: "Cost of stealth", against: "vs $149.99/mo at Cluely" },
  { figure: "All", label: "Meeting types", against: "vs interviews only" },
];

const ROWS: Row[] = [
  {
    label: "Any meeting, not just interviews",
    us: { kind: "yes" },
    them: [
      { kind: "partial", note: "Interview-first" },
      { kind: "no" },
      { kind: "no" },
      { kind: "partial", note: "Records only" },
    ],
  },
  {
    label: "Answers you during the call",
    us: { kind: "yes" },
    them: [
      { kind: "yes" },
      { kind: "yes" },
      { kind: "yes" },
      { kind: "no", note: "After" },
    ],
  },
  {
    label: "Hidden from screen share",
    us: { kind: "yes", note: "All plans" },
    them: [
      { kind: "partial", note: "$149.99 tier" },
      { kind: "yes" },
      { kind: "partial", note: "Desktop only" },
      { kind: "no" },
    ],
  },
  {
    label: "Nothing joins the participant list",
    us: { kind: "yes" },
    them: [{ kind: "yes" }, { kind: "yes" }, { kind: "yes" }, { kind: "no" }],
  },
  {
    label: "Transcription that never leaves your Mac",
    us: { kind: "yes", note: "On-device" },
    them: [{ kind: "no" }, { kind: "no" }, { kind: "no" }, { kind: "no" }],
  },
  {
    label: "Answers mirrored to your phone",
    us: { kind: "yes" },
    them: [
      { kind: "partial", note: "Separate plan" },
      { kind: "no" },
      { kind: "no" },
      { kind: "no" },
    ],
  },
  {
    label: "Free plan you can keep",
    us: { kind: "yes", note: "No card" },
    them: [
      { kind: "partial", note: "Capped" },
      { kind: "no", note: "10-min trial" },
      { kind: "partial", note: "Few credits" },
      { kind: "yes" },
    ],
  },
  {
    // The row we lose. It stays in.
    label: "Ships on Windows today",
    us: { kind: "partial", note: "In build" },
    them: [{ kind: "yes" }, { kind: "yes" }, { kind: "yes" }, { kind: "yes" }],
  },
  {
    label: "Lowest paid plan",
    us: { kind: "price", note: "$9.99" },
    them: [
      { kind: "price", note: "$19.99" },
      { kind: "price", note: "$90" },
      { kind: "price", note: "$49.99" },
      { kind: "price", note: "$10–19" },
    ],
  },
];

const MARKS = {
  yes: { Icon: Check, tone: "text-ok", us: "text-brand-300" },
  no: { Icon: X, tone: "text-ink-faint", us: "text-ink-faint" },
  partial: { Icon: Minus, tone: "text-warn/70", us: "text-warn" },
} as const;

/**
 * One line: mark, then the qualifier beside it rather than under it. That
 * single change is what keeps a nine-row table on one screen.
 */
function CellMark({ cell, emphasis }: { cell: Cell; emphasis?: boolean }) {
  if (cell.kind === "price") {
    return (
      <span
        className={`tabular font-mono text-[13px] font-bold ${
          emphasis ? "text-brand-300" : "text-ink-secondary"
        }`}
      >
        {cell.note}
      </span>
    );
  }

  const { Icon, tone, us } = MARKS[cell.kind];

  return (
    <span className="inline-flex items-center justify-center gap-1.5">
      <Icon
        className={`size-4 shrink-0 ${emphasis ? us : tone}`}
        strokeWidth={3}
      />
      {cell.note ? (
        <span
          className={`whitespace-nowrap text-[10.5px] ${
            emphasis ? "text-brand-300/80" : "text-ink-faint"
          }`}
        >
          {cell.note}
        </span>
      ) : null}
    </span>
  );
}

export function Comparison() {
  return (
    <section
      id="compare"
      className="mf-seam relative isolate scroll-mt-24 overflow-hidden border-b border-hairline-subtle bg-surface-sunken px-6 py-24 md:px-10"
    >
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="mf-aurora absolute left-1/2 top-0 h-[340px] w-[820px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(255_194_0/0.08),transparent_70%)]" />
      </div>

      <div className="mx-auto max-w-[62rem]">
        {/* ── Header ─────────────────────────────────────────────────────── */}
        <div className="mf-enter max-w-2xl">
          <p className="mf-eyebrow mf-eyebrow-rule">Comparison</p>
          <h2 className="mt-4 font-display text-[clamp(1.9rem,4vw,2.75rem)] font-extrabold tracking-tight text-ink">
            Meeting Flow vs. the interview copilots
          </h2>
          <p className="mt-4 text-[15px] leading-relaxed text-ink-secondary">
            Cluely, Final Round AI and LockedIn AI each solve one meeting — the
            job interview. Otter and Fireflies solve the notes afterwards.
            Neither helps you in the client call on Thursday.
          </p>
        </div>

        {/* ── The three figures ──────────────────────────────────────────── */}
        <div className="mf-cascade mt-10 grid gap-px overflow-hidden rounded-2xl border border-hairline bg-hairline-subtle sm:grid-cols-3">
          {HEADLINES.map((item) => (
            <div key={item.label} className="bg-surface-base px-5 py-4">
              <p className="tabular font-display text-[clamp(1.6rem,3vw,2.1rem)] font-extrabold leading-none tracking-tight text-brand-300">
                {item.figure}
              </p>
              <p className="mt-2 text-[12.5px] font-semibold text-ink">
                {item.label}
              </p>
              <p className="mt-0.5 text-[11px] text-ink-faint">{item.against}</p>
            </div>
          ))}
        </div>

        {/* ── Desktop: one compact table ──────────────────────────────────── */}
        <div className="mf-enter mt-4 hidden overflow-hidden rounded-2xl border border-hairline bg-surface-base md:block">
          <table className="w-full border-collapse text-left">
            <caption className="sr-only">
              Meeting Flow compared with Cluely, Final Round AI, LockedIn AI and
              meeting-recording bots
            </caption>
            <thead>
              <tr className="border-b border-hairline">
                <th
                  scope="col"
                  className="px-4 py-3 font-mono text-[9.5px] font-semibold uppercase tracking-[0.16em] text-ink-faint"
                >
                  Capability
                </th>
                <th
                  scope="col"
                  className="w-[16%] border-x border-brand-400/25 bg-brand-400/[0.07] px-3 py-3 text-center font-display text-[13px] font-bold text-brand-300"
                >
                  Meeting Flow
                </th>
                {RIVALS.map((rival) => (
                  <th
                    key={rival}
                    scope="col"
                    className="w-[15%] px-3 py-3 text-center font-display text-[12.5px] font-semibold text-ink-tertiary"
                  >
                    {rival}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {ROWS.map((row, i) => (
                <tr
                  key={row.label}
                  className={`mf-row-nudge border-t border-hairline-subtle ${
                    // Zebra at 1.5% — enough to track a row across five
                    // columns, not enough to read as stripes.
                    i % 2 === 1 ? "bg-white/[0.015]" : ""
                  }`}
                >
                  <th
                    scope="row"
                    className="px-4 py-2.5 text-[12.5px] font-medium text-ink-secondary"
                  >
                    {row.label}
                  </th>
                  <td className="border-x border-brand-400/25 bg-brand-400/[0.055] px-3 py-2.5 text-center">
                    <CellMark cell={row.us} emphasis />
                  </td>
                  {row.them.map((cell, j) => (
                    <td key={RIVALS[j]} className="px-3 py-2.5 text-center">
                      <CellMark cell={cell} />
                    </td>
                  ))}
                </tr>
              ))}
            </tbody>
          </table>
        </div>

        {/* ── Mobile: one card per capability ─────────────────────────────── */}
        <div className="mf-cascade mt-4 space-y-2.5 md:hidden">
          {ROWS.map((row) => (
            <article
              key={row.label}
              className="overflow-hidden rounded-xl border border-hairline-subtle bg-surface-raised"
            >
              <h3 className="border-b border-hairline-subtle px-4 py-2.5 text-[13px] font-semibold leading-snug text-ink">
                {row.label}
              </h3>

              <div className="flex items-center justify-between gap-3 border-b border-brand-400/20 bg-brand-400/[0.07] px-4 py-2">
                <span className="font-display text-[12.5px] font-bold text-brand-300">
                  Meeting Flow
                </span>
                <CellMark cell={row.us} emphasis />
              </div>

              <dl className="divide-y divide-hairline-subtle">
                {row.them.map((cell, i) => (
                  <div
                    key={RIVALS[i]}
                    className="flex items-center justify-between gap-3 px-4 py-1.5"
                  >
                    <dt className="text-[12px] text-ink-tertiary">{RIVALS[i]}</dt>
                    <dd>
                      <CellMark cell={cell} />
                    </dd>
                  </div>
                ))}
              </dl>
            </article>
          ))}
        </div>

        {/* Honesty footer. The date is the point — an undated comparison is
            worth nothing to a reader who knows prices move. */}
        <div className="mt-6 flex flex-col gap-3 sm:flex-row sm:items-end sm:justify-between">
          <p className="max-w-xl text-[11px] leading-relaxed text-ink-faint">
            Competitor names are trademarks of their owners. Figures are
            advertised monthly list prices from each vendor&rsquo;s own pricing
            page, checked August 2026, and change without notice &mdash; verify
            before you buy. &ldquo;Meeting bots&rdquo; covers
            recorder-and-summary tools such as Otter and Fireflies.
          </p>
          <Link
            href="/pricing"
            className="group inline-flex shrink-0 items-center gap-2 text-[13px] font-semibold text-brand-300 transition-colors hover:text-brand-200"
          >
            See our plans in full
            <ArrowRight className="size-3.5 transition-transform duration-200 group-hover:translate-x-0.5" />
          </Link>
        </div>
      </div>
    </section>
  );
}
