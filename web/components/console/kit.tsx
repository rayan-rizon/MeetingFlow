import Link from "next/link";
import type { LucideIcon } from "lucide-react";
import { cloneElement, isValidElement, type ReactElement, type ReactNode } from "react";
import { cn } from "@/lib/utils";

/**
 * Dense console vocabulary, shared by the admin panel and the account screens.
 *
 * Both surfaces answer the same shape of question — "what is my state, and what
 * is it costing" — so both optimise for figures per screen:
 * hairline rules instead of gaps between cards, mono tabular numerals so
 * columns never jitter, 10px micro labels, and colour reserved strictly for
 * signal. Brand amber marks *emphasis*; ok/warn/danger mark *state*. Nothing
 * here is coloured for decoration.
 *
 * Everything resolves to the product's own tokens, so the same components read
 * as Meeting Flow on the customer side and as an operations console on the
 * staff side without a second palette.
 *
 * Everything in this file renders on the server. Hover affordances are pure
 * CSS (`group/tip`), so a dense panel full of tooltips still ships zero
 * client JavaScript.
 */

/* ── Type scale ───────────────────────────────────────────────────────────── */

/** Every number in the admin and dashboard area. Tabular figures that align cleanly. */
export const NUM = "tabular-nums tracking-tight";

/**
 * Meta label: table headers, field labels, small captions. Sentence case —
 * all-caps tracking made every label shout and read as template chrome.
 */
export const MICRO = "font-sans text-[12px] font-medium";

/** Panel/card title — legible on its own, distinct from a MICRO label. */
export const TITLE = "text-[14.5px] font-bold tracking-tight text-ink";

export const MUTED = "text-ink-secondary";

/* ── Surfaces ─────────────────────────────────────────────────────────────── */

/**
 * The console surface: the product's `mf-panel` treatment (overlay surface,
 * hairline border, inner highlight) at a slightly tighter radius. The older
 * #0b0b0b deck with a 3% border all but vanished against the black page.
 */
export const DECK =
  "rounded-2xl border border-hairline bg-surface-overlay shadow-panel";

/** Inset surface inside a DECK — a meter track, a nested figure. */
export const WELL = "bg-white/[0.035] [html[data-theme=light]_&]:bg-black/[0.03]";

export function Deck({
  className,
  children,
  ...props
}: React.ComponentPropsWithoutRef<"section">) {
  return (
    <section className={cn(DECK, className)} {...props}>
      {children}
    </section>
  );
}

/**
 * The hairline-ruled row that names a deck and parks its controls. Pages kept
 * hand-rolling this and drifting on padding, so it lives here.
 */
export function DeckHeader({
  label,
  title,
  note,
  tip,
  children,
  className,
}: {
  /** Scope of the figures — the window, the basis. Reads as quiet meta beside the title. */
  label?: string;
  title?: string;
  note?: ReactNode;
  tip?: ReactNode;
  /** Kept for call-site compatibility; headers no longer carry colour. */
  tone?: SignalTone;
  children?: ReactNode;
  className?: string;
}) {
  // One heading per deck. The scope label used to be a second, coloured pill
  // above the title, which gave every panel two competing headings and made
  // decorative colour indistinguishable from real state.
  const heading = title ?? label;
  const meta = title ? label : undefined;
  const content = (
    <div className="min-w-0">
      {heading ? (
        <h2 className="flex min-w-0 flex-wrap items-baseline gap-x-2 gap-y-0.5">
          <span className="font-display text-[13.5px] font-bold tracking-tight text-ink">
            {heading}
          </span>
          {meta ? (
            <span className={cn(NUM, "text-[11.5px] font-medium text-ink-tertiary")}>
              {meta}
            </span>
          ) : null}
        </h2>
      ) : null}
      {note ? (
        <p className="mt-0.5 text-[11.5px] leading-snug text-ink-tertiary">
          {note}
        </p>
      ) : null}
    </div>
  );

  return (
    <div
      className={cn(
        "flex items-start justify-between gap-2.5 border-b border-hairline-subtle px-4 py-2.5",
        className,
      )}
    >
      {tip ? <Tip content={tip}>{content}</Tip> : content}
      {children ? (
        <div className="flex shrink-0 items-center gap-2">{children}</div>
      ) : null}
    </div>
  );
}

/* ── Signal language ──────────────────────────────────────────────────────── */

export type SignalTone = "ok" | "warn" | "danger" | "info" | "brand" | "idle";

export const SIGNAL_BG: Record<SignalTone, string> = {
  ok: "bg-ok",
  warn: "bg-warn",
  danger: "bg-danger",
  info: "bg-info",
  brand: "bg-brand-400",
  idle: "bg-ink-faint",
};

export const SIGNAL_TEXT: Record<SignalTone, string> = {
  ok: "text-ok",
  warn: "text-warn",
  danger: "text-danger",
  info: "text-info",
  brand: "text-brand-300",
  idle: "text-ink-tertiary",
};

const CHIP_TONE: Record<SignalTone, string> = {
  ok: "border border-white/[0.12] bg-ok/[0.08] text-ok shadow-[inset_0_1px_0_0_rgba(255,255,255,0.1)] [html[data-theme=light]_&]:border-emerald-600/20 [html[data-theme=light]_&]:bg-emerald-500/10 [html[data-theme=light]_&]:text-emerald-700",
  warn: "border border-white/[0.12] bg-warn/[0.08] text-warn shadow-[inset_0_1px_0_0_rgba(255,255,255,0.1)] [html[data-theme=light]_&]:border-amber-600/20 [html[data-theme=light]_&]:bg-amber-500/10 [html[data-theme=light]_&]:text-amber-800",
  danger: "border border-white/[0.12] bg-danger/[0.08] text-danger shadow-[inset_0_1px_0_0_rgba(255,255,255,0.1)] [html[data-theme=light]_&]:border-rose-600/20 [html[data-theme=light]_&]:bg-rose-500/10 [html[data-theme=light]_&]:text-rose-700",
  info: "border border-white/[0.12] bg-info/[0.08] text-info shadow-[inset_0_1px_0_0_rgba(255,255,255,0.1)] [html[data-theme=light]_&]:border-sky-600/20 [html[data-theme=light]_&]:bg-sky-500/10 [html[data-theme=light]_&]:text-sky-700",
  brand: "border border-white/[0.12] bg-gradient-to-b from-white/[0.08] to-brand-500/[0.04] text-brand-300 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.16)] [html[data-theme=light]_&]:border-brand-500/25 [html[data-theme=light]_&]:bg-brand-50 [html[data-theme=light]_&]:text-brand-600",
  idle: "border border-white/[0.08] bg-white/[0.03] text-ink-secondary shadow-[inset_0_1px_0_0_rgba(255,255,255,0.04)] [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-black/[0.03] [html[data-theme=light]_&]:text-[#52525B]",
};

/**
 * Dense status chip for table rows and list items.
 */
export function Chip({
  tone = "idle",
  className,
  children,
}: {
  tone?: SignalTone;
  className?: string;
  children: ReactNode;
}) {
  return (
    <span
      className={cn(
        "inline-flex items-center gap-1 rounded-full px-2 py-0.5 font-sans text-[11px] font-semibold tracking-[-0.01em] leading-none",
        CHIP_TONE[tone],
        className,
      )}
    >
      {children}
    </span>
  );
}

/**
 * Small heading above a page title. Plain text: a coloured, glowing pill here
 * outshouted the title it sits on. A dot appears only for a real state.
 */
export function SectionLabel({
  tone = "idle",
  className,
  children,
}: {
  tone?: SignalTone;
  className?: string;
  children: ReactNode;
}) {
  const state = tone === "ok" || tone === "warn" || tone === "danger";
  return (
    <div
      className={cn(
        "inline-flex items-center gap-1.5 font-sans text-[12px] font-medium text-ink-tertiary",
        className,
      )}
    >
      {state ? (
        <span
          aria-hidden="true"
          className={cn("size-1.5 shrink-0 rounded-full", SIGNAL_BG[tone])}
        />
      ) : null}
      <span className="leading-none">{children}</span>
    </div>
  );
}

/** Pulsing dot. Reserved for values that genuinely move on their own. */
export function LiveDot({ tone = "ok" }: { tone?: SignalTone }) {
  return (
    <span aria-hidden="true" className="relative flex size-1.5 shrink-0">
      <span
        className={cn(
          "absolute inline-flex size-full animate-ping rounded-full opacity-70",
          SIGNAL_BG[tone],
        )}
      />
      <span className={cn("relative inline-flex size-1.5 rounded-full", SIGNAL_BG[tone])} />
    </span>
  );
}

/* ── Tooltip ──────────────────────────────────────────────────────────────── */

/**
 * Re-exported so every admin screen keeps importing one module. It lives in
 * its own file because it is the only client component in this kit — see the
 * note there for why a CSS-only tooltip could not work on this panel.
 */
import { Tip } from "./tip";

export { Tip };

/* ── Delta ────────────────────────────────────────────────────────────────── */

/**
 * Period-over-period change.
 *
 * `invert` flips which direction is good — spend going up is not a win, and a
 * panel that paints rising costs green is worse than one that shows no delta at
 * all. There is deliberately no delta when the previous period was zero and the
 * current one is not: "+∞%" is noise, so it reads "new".
 */
export function Delta({
  value,
  previous,
  invert = false,
  className,
}: {
  value: number | null | undefined;
  previous: number | null | undefined;
  invert?: boolean;
  className?: string;
}) {
  const now = Number(value ?? 0);
  const before = Number(previous ?? 0);

  if (!before) {
    return now > 0 ? (
      <span className={cn(MICRO, "text-brand-300", className)}>new</span>
    ) : (
      <span className={cn(MICRO, MUTED, className)}>—</span>
    );
  }

  const change = Math.round(((now - before) / before) * 100);
  if (change === 0) {
    return <span className={cn(MICRO, MUTED, className)}>flat</span>;
  }

  const good = invert ? change < 0 : change > 0;
  return (
    <span
      className={cn(
        NUM,
        "inline-flex items-center gap-0.5 text-[11px] font-semibold",
        good ? "text-ok" : "text-danger",
        className,
      )}
    >
      <span aria-hidden="true">{change > 0 ? "▲" : "▼"}</span>
      {Math.abs(change)}%
    </span>
  );
}

/* ── Instrument rail ──────────────────────────────────────────────────────── */

/**
 * The signature element: KPIs as hairline-divided cells of one continuous
 * instrument face, rather than a row of separately floating cards.
 */
export function Rail({
  className,
  children,
}: {
  className?: string;
  children: ReactNode;
}) {
  return (
    <div
      className={cn(
        DECK,
        "grid grid-cols-2 overflow-hidden gap-px bg-white/[0.04] [html[data-theme=light]_&]:bg-black/[0.06] p-px [&>*]:bg-surface-overlay sm:grid-cols-3 lg:grid-cols-4",
        className,
      )}
    >
      {children}
    </div>
  );
}

export function RailCell({
  label,
  value,
  unit,
  sub,
  delta,
  spark,
  tone,
  live = false,
  tip,
  className,
}: {
  label: string;
  value: ReactNode;
  unit?: string;
  sub?: ReactNode;
  delta?: ReactNode;
  spark?: ReactNode;
  /** Colours the value itself. Use only when the number is a state. */
  tone?: SignalTone;
  live?: boolean;
  tip?: ReactNode;
  className?: string;
}) {
  const head = (
    <div className="flex items-center gap-1.5">
      {live ? <LiveDot /> : null}
      <span className="truncate font-sans text-[11.5px] font-medium text-ink-tertiary sm:text-[12px]">
        {label}
      </span>
    </div>
  );

  return (
    <div
      className={cn(
        "relative min-w-0 px-3 py-2.5 sm:px-3.5 sm:py-3",
        className,
      )}
    >
      {tip ? <Tip content={tip}>{head}</Tip> : head}

      <p className="mt-1 flex flex-wrap items-baseline gap-1 sm:mt-1.5 sm:gap-1.5">
        <span
          className={cn(
            NUM,
            "text-[18px] font-bold leading-none sm:text-[20px]",
            tone ? SIGNAL_TEXT[tone] : "text-ink",
          )}
        >
          {value}
        </span>
        {unit ? (
          <span className="text-[10.5px] font-medium text-ink-secondary sm:text-[11px]">{unit}</span>
        ) : null}
        {delta}
      </p>

      {spark ? <div className="mt-1.5 sm:mt-2">{spark}</div> : null}

      {sub ? (
        <p className="mt-0.5 truncate font-sans text-[10.5px] font-medium text-ink-tertiary sm:mt-1 sm:text-[11px]">
          {sub}
        </p>
      ) : null}
    </div>
  );
}

/* ── Meter ────────────────────────────────────────────────────────────────── */

/**
 * Modern high-contrast progress meter with top label row and styled progress bar.
 */
export function Meter({
  label,
  pct,
  value,
  tone = "brand",
  trailing,
  className,
}: {
  label: ReactNode;
  pct: number;
  value: ReactNode;
  tone?: SignalTone;
  trailing?: ReactNode;
  className?: string;
}) {
  const width = Math.max(0, Math.min(100, Number.isFinite(pct) ? pct : 0));

  const progressTone: Record<SignalTone, string> = {
    brand: "bg-brand-400",
    ok: "bg-ok",
    warn: "bg-warn",
    danger: "bg-danger",
    info: "bg-info",
    idle: "bg-white/35",
  };

  return (
    <div className={cn("space-y-1.5", className)}>
      <div className="flex items-center justify-between text-[12px]">
        <div className="flex items-center gap-1.5 font-medium text-ink-secondary">
          <span>{label}</span>
          {trailing}
        </div>
        <span className={cn(NUM, "font-bold text-ink")}>{value}</span>
      </div>
      <div className="relative h-1.5 w-full overflow-hidden rounded-full bg-white/[0.06] [html[data-theme=light]_&]:bg-black/[0.08]">
        <div
          className={cn("mf-grow h-full rounded-full", progressTone[tone])}
          style={{ width: `${width}%` }}
        />
      </div>
    </div>
  );
}

/* ── Funnel ───────────────────────────────────────────────────────────────── */

/**
 * One rung of an activation funnel.
 *
 * Carries the drop *from the previous rung*, not just share-of-top. A
 * share-only bar hides that a step lost 90% of everyone who reached it, which
 * is the single number that tells an operator where to spend their week.
 */
export function FunnelRung({
  label,
  users,
  share,
  drop,
  worst = false,
  first = false,
}: {
  label: string;
  users: number;
  share: number;
  drop: number | null;
  worst?: boolean;
  first?: boolean;
}) {
  return (
    <div>
      {drop !== null && drop > 0 ? (
        <div className="flex items-center gap-1.5 pb-1 pl-1">
          <span
            aria-hidden="true"
            className="h-2.5 w-px bg-hairline-strong"
          />
          <span
            className={cn(
              NUM,
              "text-[11px] font-medium",
              worst ? "text-danger" : "text-ink-tertiary",
            )}
          >
            −{drop}%{worst ? " · biggest drop" : ""}
          </span>
        </div>
      ) : null}

      <div className="flex items-center gap-2.5">
        <div className={cn("relative h-8 flex-1 overflow-hidden rounded-md", WELL)}>
          <div
            className={cn(
              "mf-grow absolute inset-y-0 start-0 rounded-md",
              worst ? "bg-danger/15" : "bg-white/[0.07]",
            )}
            style={{ width: `${Math.max(share, 2)}%` }}
          />
          <div className="relative flex h-full items-center justify-between gap-2 px-2.5">
            <span className="truncate text-[12px] font-medium text-ink">
              {label}
            </span>
            <span className={cn(NUM, "shrink-0 text-[11px] text-ink-tertiary")}>
              {share.toFixed(0)}%
            </span>
          </div>
        </div>
        <div className="w-12 shrink-0 text-right">
          <p className={cn(NUM, "text-[13px] font-semibold leading-none text-ink")}>
            {users.toLocaleString()}
          </p>
          {!first ? (
            // "−0%" reads as a measurement that came out to zero rather than
            // as "nobody dropped here", which is what it actually means.
            <p className={cn(NUM, "mt-1 text-[11px] leading-none text-ink-tertiary")}>
              {drop === null ? "—" : drop === 0 ? "held" : `−${drop}%`}
            </p>
          ) : null}
        </div>
      </div>
    </div>
  );
}

/* ── Attention row ────────────────────────────────────────────────────────── */

/**
 * One "this needs a human" line. Always a link: an alert nobody can act on is
 * just decoration, so the queue only ever contains things with a destination.
 */
export function AttentionRow({
  tone = "warn",
  count,
  label,
  detail,
  href,
}: {
  tone?: SignalTone;
  /** Omit when the row is about one named thing rather than a quantity. */
  count?: number;
  label: string;
  detail: string;
  href: string;
}) {
  return (
    <Link
      href={href}
      className="group flex items-start gap-2.5 rounded-lg px-2.5 py-2 transition-colors hover:bg-white/[0.03] [html[data-theme=light]_&]:hover:bg-black/[0.03]"
    >
      <span
        aria-hidden="true"
        className={cn("mt-1 h-6 w-0.5 shrink-0 rounded-full", SIGNAL_BG[tone])}
      />
      <span className="min-w-0 flex-1">
        <span className="flex items-baseline gap-1.5">
          {count === undefined ? null : (
            <span className={cn(NUM, "text-[15px] font-semibold text-ink")}>
              {count.toLocaleString()}
            </span>
          )}
          <span
            className={cn(
              "truncate font-semibold leading-tight",
              count === undefined
                ? "text-[13px] text-ink"
                : "text-[12px] text-ink-secondary",
            )}
          >
            {label}
          </span>
        </span>
        <span className="mt-0.5 line-clamp-2 block text-[11px] leading-snug text-ink-tertiary sm:truncate">
          {detail}
        </span>
      </span>
      <span
        aria-hidden="true"
        className="mt-1 shrink-0 text-ink-faint transition-transform duration-200 group-hover:translate-x-0.5 group-hover:text-ink-tertiary"
      >
        ›
      </span>
    </Link>
  );
}

/* ── Empty state ──────────────────────────────────────────────────────────── */

/**
 * Honest empty state. A panel must never let "no data yet" read as "this panel
 * is broken", so this always says what would appear here and what has to happen
 * first.
 */
export function Blank({
  icon: Icon,
  title,
  children,
  className,
}: {
  icon?: LucideIcon;
  title?: string;
  children: ReactNode;
  className?: string;
}) {
  return (
    <div
      className={cn(
        "flex flex-col items-center gap-1 px-4 py-5 text-center",
        className,
      )}
    >
      {Icon ? (
        <Icon className="size-4.5 text-ink-faint" strokeWidth={1.75} aria-hidden="true" />
      ) : null}
      {title ? (
        <p className="text-[12px] font-semibold text-ink-secondary">{title}</p>
      ) : null}
      <p className="max-w-xs text-[11px] leading-relaxed text-ink-faint">
        {children}
      </p>
    </div>
  );
}

/* ── Dense table ──────────────────────────────────────────────────────────── */

export function Grid({
  columns,
  children,
  className,
  minWidth = 640,
}: {
  columns: {
    key: string;
    label: string;
    align?: "left" | "right";
    className?: string;
  }[];
  children: ReactNode;
  className?: string;
  minWidth?: number;
}) {
  return (
    <div className={cn("overflow-x-auto", className)}>
      <table
        className="w-full border-collapse text-left"
        style={{ minWidth: `${minWidth}px` }}
      >
        <thead>
          <tr className="border-b border-hairline-subtle">
            {columns.map((col) => (
              <th
                key={col.key}
                scope="col"
                className={cn(
                  MICRO,
                  MUTED,
                  "px-3 py-2 font-semibold",
                  col.align === "right" && "text-right",
                  col.className,
                )}
              >
                {col.label}
              </th>
            ))}
          </tr>
        </thead>
        <tbody className="divide-y divide-hairline-subtle">{children}</tbody>
      </table>
    </div>
  );
}

export function Cell({
  align,
  className,
  children,
  ...props
}: React.ComponentPropsWithoutRef<"td"> & { align?: "left" | "right" }) {
  return (
    <td
      className={cn(
        "px-3 py-1.5 text-[12px] text-ink-secondary",
        align === "right" && "text-right",
        className,
      )}
      {...props}
    >
      {children}
    </td>
  );
}

/** Table row with the standard hover. */
export function Row({
  className,
  children,
  ...props
}: React.ComponentPropsWithoutRef<"tr">) {
  return (
    <tr
      className={cn("transition-colors hover:bg-white/[0.02] [html[data-theme=light]_&]:hover:bg-black/[0.02]", className)}
      {...props}
    >
      {children}
    </tr>
  );
}

/* ── Page header ──────────────────────────────────────────────────────────── */

export function PageHead({
  eyebrow,
  title,
  description,
  children,
  as: Heading = "h1",
}: {
  eyebrow?: string;
  title: string;
  description?: string;
  children?: ReactNode;
  as?: "h1" | "h2" | "h3";
}) {
  return (
    <header className="flex flex-col gap-2 sm:flex-row sm:items-end sm:justify-between">
      <div className="min-w-0 flex-1">
        {eyebrow ? (
          <div className="mb-1.5 sm:mb-2">
            <SectionLabel>{eyebrow}</SectionLabel>
          </div>
        ) : null}
        {/* On a phone the title and the window picker share one row instead of
            the picker taking a line of its own above the title. */}
        <div className="flex items-center justify-between gap-3">
          <Heading className="min-w-0 font-display text-[22px] font-extrabold leading-none tracking-tight text-ink sm:text-[24px] text-balance">
            {title}
          </Heading>
          {children ? (
            <div className="flex shrink-0 flex-wrap items-center justify-end gap-1.5 sm:hidden">
              {children}
            </div>
          ) : null}
        </div>
        {description ? (
          <p className="mt-1.5 max-w-2xl text-[12px] leading-relaxed text-ink-secondary">
            {description}
          </p>
        ) : null}
      </div>
      {children ? (
        <div className="hidden shrink-0 items-center gap-2 sm:flex">{children}</div>
      ) : null}
    </header>
  );
}

/* ── Window selector ──────────────────────────────────────────────────────── */

/**
 * Segmented 7/30/90-day control. A set of links rather than a `<select>`, so
 * the whole panel stays a server component and each window is a shareable URL.
 */
export function WindowPicker({
  days,
  basePath,
  options = [7, 30, 90],
}: {
  days: number;
  basePath: string;
  options?: number[];
}) {
  return (
    <div
      className={cn(
        "inline-flex items-center gap-0.5 rounded-lg border border-hairline-subtle bg-surface-sunken p-0.5",
      )}
      role="group"
      aria-label="Reporting window"
    >
      {options.map((option) => {
        const active = option === days;
        return (
          <Link
            key={option}
            href={option === 30 ? basePath : `${basePath}?days=${option}`}
            aria-current={active ? "true" : undefined}
            className={cn(
              MICRO,
              "rounded-md px-3 py-2 transition-colors sm:px-2.5 sm:py-1.5",
              active
                ? "bg-white/[0.07] text-ink [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:shadow-xs"
                : "text-ink-tertiary hover:text-ink-secondary [html[data-theme=light]_&]:hover:text-ink",
            )}
          >
            {option}d
          </Link>
        );
      })}
    </div>
  );
}

/* ── Forms ────────────────────────────────────────────────────────────────── */

/**
 * Control sizing for both panels. Sized so a whole editor fits beside a table
 * rather than to the proportions of a signup form.
 */
export const FIELD =
  "h-8.5 w-full rounded-lg border border-hairline bg-white/[0.03] px-2.5 text-base sm:text-[12px] text-ink outline-none transition-colors placeholder:text-ink-faint focus:border-brand-400/50 focus:bg-white/[0.05] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:border-black/[0.12] [html[data-theme=light]_&]:focus:border-brand-500 [html[data-theme=light]_&]:focus:bg-white [html[data-theme=light]_&]:shadow-xs aria-invalid:border-danger/60 aria-invalid:bg-danger/[0.04] aria-invalid:focus:border-danger disabled:cursor-not-allowed disabled:opacity-60";

export function Field({
  label,
  hint,
  error,
  htmlFor,
  children,
  className,
}: {
  label: string;
  hint?: string;
  error?: string;
  htmlFor?: string;
  children: ReactNode;
  className?: string;
}) {
  const errorId = htmlFor ? `${htmlFor}-error` : undefined;
  const control = error && isValidElement(children) && typeof children.type === "string" && ["input", "select", "textarea"].includes(children.type)
    ? cloneElement(children as ReactElement<{ "aria-invalid"?: boolean; "aria-describedby"?: string }>, {
        "aria-invalid": true,
        "aria-describedby": [children.props && (children.props as { "aria-describedby"?: string })["aria-describedby"], errorId].filter(Boolean).join(" "),
      })
    : children;
  return (
    <div className={cn("space-y-1.5", className)}>
      <label htmlFor={htmlFor} className={cn(MICRO, MUTED, "block")}>
        {label}
      </label>
      {control}
      {error ? <p id={errorId} className="text-[12px] leading-snug text-danger">{error}</p> : null}
      {hint ? (
        <p className="text-[11px] leading-snug text-ink-faint">{hint}</p>
      ) : null}
    </div>
  );
}

const BUTTON_TONE = {
  brand:
    "bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] text-brand-fg shadow-btn-3d hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-active",
  outline:
    "border border-white/10 bg-gradient-to-b from-white/[0.08] to-white/[0.02] text-ink shadow-btn-3d-dark hover:border-white/15 hover:from-white/[0.12] hover:to-white/[0.04] hover:shadow-btn-3d-dark-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-dark-active [html[data-theme=light]_&]:border-black/[0.1] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:text-[#171717] [html[data-theme=light]_&]:shadow-xs [html[data-theme=light]_&]:hover:bg-[#FAF7F2]",
  danger:
    "border border-danger/30 bg-gradient-to-b from-danger-dim to-danger-dim/60 text-danger shadow-[inset_0_1px_0_0_rgba(255,255,255,0.15),0_1.5px_0_0_rgba(248,113,113,0.3)] hover:border-danger/50 hover:bg-danger/20 hover:-translate-y-0.5 active:translate-y-0.5",
} as const;

/**
 * Admin-scoped button. The product's primary button is a 44px brand-amber pill
 * sized for a landing page; these sit inside dense panels, so they keep the
 * brand fill but drop to the panel's own scale.
 */
export function Button({
  tone = "brand",
  loading,
  className,
  children,
  ...props
}: React.ComponentPropsWithoutRef<"button"> & {
  tone?: keyof typeof BUTTON_TONE;
  loading?: boolean;
}) {
  return (
    <button
      className={cn(
        "inline-flex h-8.5 items-center justify-center gap-1.5 rounded-full px-3 text-[12px] font-semibold transition-all duration-150 ease-out disabled:pointer-events-none disabled:opacity-60",
        BUTTON_TONE[tone],
        className,
      )}
      {...props}
    >
      {loading ? (
        <span
          aria-hidden="true"
          className="size-3.5 animate-spin rounded-full border-[1.5px] border-current border-t-transparent"
        />
      ) : null}
      {children}
    </button>
  );
}

/** Inline result of a server action. */
export function Notice({
  status,
  children,
}: {
  status: "success" | "error";
  children: ReactNode;
}) {
  return (
    <p
      role={status === "error" ? "alert" : "status"}
      className={cn(
        "flex items-start gap-1.5 text-[11.5px] leading-snug",
        status === "success" ? "text-ok" : "text-danger",
      )}
    >
      <span aria-hidden="true" className="mt-px shrink-0">
        {status === "success" ? "✓" : "!"}
      </span>
      {children}
    </p>
  );
}

/** The line a support-role viewer sees where a control would be. */
export function ReadOnlyNote({ children }: { children?: ReactNode }) {
  return (
    <p className={cn(MICRO, MUTED, "normal-case tracking-[0.04em]")}>
      {children ?? "Your support role is read-only. Ask an admin to make changes."}
    </p>
  );
}

/* ── Pagination ───────────────────────────────────────────────────────────── */

/**
 * Footer pager for the long tables. Lived twice, hand-rolled, in the sessions
 * and users pages; the two had already drifted apart on disabled styling.
 */
export function Pagination({
  page,
  pageCount,
  hrefFor,
  total,
  unit = "rows",
}: {
  page: number;
  pageCount: number;
  hrefFor: (page: number) => string;
  total?: number;
  unit?: string;
}) {
  if (pageCount <= 1) return null;

  const step = (target: number, label: string, glyph: string) => {
    const disabled = target < 1 || target > pageCount;
    const base =
      "grid size-7 place-items-center rounded-md border border-hairline bg-white/[0.03] text-[13px] text-ink-secondary transition-colors [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:shadow-xs";

    return disabled ? (
      <span
        aria-disabled="true"
        aria-label={label}
        className={cn(base, "pointer-events-none opacity-40")}
      >
        {glyph}
      </span>
    ) : (
      <Link
        href={hrefFor(target)}
        aria-label={label}
        className={cn(base, "hover:bg-white/[0.08] hover:text-ink [html[data-theme=light]_&]:hover:bg-black/[0.04]")}
      >
        {glyph}
      </Link>
    );
  };

  return (
    <div className="flex items-center justify-between gap-3 border-t border-hairline-subtle px-4 py-2.5">
      <p className={cn(MICRO, MUTED)}>
        Page <span className={NUM}>{page}</span> of{" "}
        <span className={NUM}>{pageCount}</span>
        {total !== undefined ? (
          <>
            {" · "}
            <span className={NUM}>{total.toLocaleString()}</span> {unit}
          </>
        ) : null}
      </p>
      <div className="flex items-center gap-1.5">
        {step(page - 1, "Previous page", "‹")}
        {step(page + 1, "Next page", "›")}
      </div>
    </div>
  );
}

/* ── Formatting ───────────────────────────────────────────────────────────── */

/** Money, from cents, without trailing `.00` on whole dollars. */
export function money(cents: number): string {
  const dollars = Number(cents ?? 0) / 100;
  return new Intl.NumberFormat("en-US", {
    style: "currency",
    currency: "USD",
    minimumFractionDigits: Number.isInteger(dollars) ? 0 : 2,
    maximumFractionDigits: 2,
  }).format(dollars);
}

/**
 * Sub-dollar USD amounts, which most COGS figures are. `$0.00` is useless on a
 * cost panel, so anything under a cent keeps enough precision to stay non-zero.
 */
export function cost(usd: number): string {
  const value = Number(usd ?? 0);
  if (value === 0) return "$0";
  if (value < 0.01) return `$${value.toFixed(4)}`;
  if (value < 10) return `$${value.toFixed(3)}`;
  return `$${value.toFixed(2)}`;
}

export function num(value: number, decimals = 0): string {
  return Number(value ?? 0).toLocaleString("en-US", {
    minimumFractionDigits: decimals,
    maximumFractionDigits: decimals,
  });
}

/** Thousands/millions shorthand for figures that only need magnitude. */
export function compact(value: number): string {
  const n = Number(value ?? 0);
  if (Math.abs(n) < 1000) return n.toLocaleString();
  return new Intl.NumberFormat("en-US", {
    notation: "compact",
    maximumFractionDigits: 1,
  }).format(n);
}

export function pct(value: number | null | undefined, decimals = 0): string {
  if (value === null || value === undefined || !Number.isFinite(Number(value))) {
    return "—";
  }
  return `${Number(value).toFixed(decimals)}%`;
}

export function ago(iso: string | null | undefined): string {
  if (!iso) return "never";
  const then = new Date(iso).getTime();
  if (Number.isNaN(then)) return "never";

  const seconds = Math.round((Date.now() - then) / 1000);
  if (seconds < 60) return "just now";
  const minutes = Math.round(seconds / 60);
  if (minutes < 60) return `${minutes}m ago`;
  const hours = Math.round(minutes / 60);
  if (hours < 24) return `${hours}h ago`;
  const days = Math.round(hours / 24);
  if (days < 30) return `${days}d ago`;
  const months = Math.round(days / 30);
  if (months < 12) return `${months}mo ago`;
  return `${Math.round(months / 12)}y ago`;
}

export function shortDate(iso: string | null | undefined): string {
  if (!iso) return "—";
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return "—";
  return date.toLocaleDateString("en-US", { month: "short", day: "numeric" });
}
