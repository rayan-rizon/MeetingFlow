import { cn } from "@/lib/utils";
import { MICRO, MUTED, NUM, SIGNAL_BG, type SignalTone, WELL } from "./kit";

/**
 * Charts for the admin panel.
 *
 * All of these render on the server as plain SVG/CSS. That is a deliberate
 * constraint rather than a limitation: a charting library would put ~50KB of
 * client JavaScript in front of a screen whose entire job is to load fast and
 * tell an operator whether anything is on fire. Hover readouts are CSS-only, so
 * the panels stay interactive with zero hydration.
 */

/* ── Sparkline ────────────────────────────────────────────────────────────── */

/**
 * Thumbnail trend for a rail cell. No axes, no labels — it exists to answer
 * "which way is this going" in the space of two lines of text, and the exact
 * figure is already the headline right above it.
 */
export function Spark({
  data,
  tone = "brand",
  height = 22,
  className,
}: {
  data: number[];
  tone?: SignalTone;
  height?: number;
  className?: string;
}) {
  const points = data.length ? data : [0];
  const max = Math.max(...points, 0);
  const width = 100;

  // Nothing happened is not a trend. Drawing an all-zero series as a line
  // through the middle of the box reads as real, flat data; the cell is
  // better off with the space than with a lie.
  if (max === 0) return null;

  const y = (value: number) => height - (value / max) * (height - 2) - 1;
  const x = (index: number) =>
    points.length > 1 ? (index / (points.length - 1)) * width : width / 2;

  const line = points.map((value, i) => `${x(i)},${y(value)}`).join(" ");
  const area = `0,${height} ${line} ${width},${height}`;

  const stroke = {
    brand: "var(--color-brand-400)",
    ok: "var(--color-ok)",
    warn: "var(--color-warn)",
    danger: "var(--color-danger)",
    info: "var(--color-info)",
    idle: "var(--color-ink-tertiary)",
  }[tone];

  return (
    <svg
      viewBox={`0 0 ${width} ${height}`}
      preserveAspectRatio="none"
      role="presentation"
      aria-hidden="true"
      className={cn("w-full", className)}
      style={{ height }}
    >
      <polygon points={area} fill={stroke} opacity={0.08} />
      <polyline
        points={line}
        fill="none"
        stroke={stroke}
        strokeWidth={1.25}
        strokeLinejoin="round"
        strokeLinecap="round"
        vectorEffect="non-scaling-stroke"
      />
    </svg>
  );
}

/* ── Dual-measure trend ───────────────────────────────────────────────────── */

export type TrendPoint = {
  day: string;
  primary: number;
  secondary: number;
};

/**
 * Two measures on one timeline — volume as a filled area, cost as a dashed
 * overlay.
 *
 * Each series is normalised to its *own* maximum, because the point is not
 * "which is bigger" (requests outnumber dollars by four orders of magnitude)
 * but "do these two shapes track each other". Where the dashed line pulls above
 * the fill, something got more expensive per unit of work — which is precisely
 * the divergence a second y-axis would let you spot but a shared scale would
 * flatten into a straight line along the bottom.
 */
export function DualTrend({
  data,
  primaryLabel,
  secondaryLabel,
  formatPrimary,
  formatSecondary,
  height = 136,
  className,
}: {
  data: TrendPoint[];
  primaryLabel: string;
  secondaryLabel: string;
  formatPrimary: (value: number) => string;
  formatSecondary: (value: number) => string;
  height?: number;
  className?: string;
}) {
  const width = 320;
  const maxPrimary = Math.max(...data.map((d) => d.primary), 0);
  const maxSecondary = Math.max(...data.map((d) => d.secondary), 0);
  const empty = maxPrimary === 0 && maxSecondary === 0;

  const x = (i: number) =>
    data.length > 1 ? (i / (data.length - 1)) * width : width / 2;
  const yFor = (value: number, max: number) =>
    max > 0 ? height - (value / max) * (height - 8) - 4 : height - 4;

  const primaryLine = data
    .map((d, i) => `${x(i)},${yFor(d.primary, maxPrimary)}`)
    .join(" ");
  const secondaryLine = data
    .map((d, i) => `${x(i)},${yFor(d.secondary, maxSecondary)}`)
    .join(" ");

  return (
    <figure className={cn("flex flex-col", className)}>
      <figcaption className="mb-2 flex flex-wrap items-center gap-x-4 gap-y-1">
        <span className="flex items-center gap-1.5 font-sans text-[11.5px] font-semibold text-ink-secondary">
          <span aria-hidden="true" className="h-0.5 w-3.5 rounded-full bg-brand-400" />
          {primaryLabel}
        </span>
        <span className="flex items-center gap-1.5 font-sans text-[11.5px] font-semibold text-ink-secondary">
          <span
            aria-hidden="true"
            className="h-0 w-3.5 border-t border-dashed border-info"
          />
          {secondaryLabel}
        </span>
      </figcaption>

      <div className="relative" style={{ height }}>
        <div
          aria-hidden="true"
          className="absolute inset-0 flex flex-col justify-between"
        >
          {[0, 1, 2, 3].map((i) => (
            <span key={i} className="h-px w-full bg-white/[0.04] [html[data-theme=light]_&]:bg-black/[0.06]" />
          ))}
        </div>

        {!empty ? (
          <svg
            viewBox={`0 0 ${width} ${height}`}
            preserveAspectRatio="none"
            role="presentation"
            aria-hidden="true"
            className="absolute inset-0 h-full w-full"
          >
            <defs>
              <linearGradient id="mf-trend-fill" x1="0" y1="0" x2="0" y2="1">
                <stop
                  offset="0%"
                  stopColor="var(--color-brand-400)"
                  stopOpacity={0.3}
                />
                <stop
                  offset="100%"
                  stopColor="var(--color-brand-400)"
                  stopOpacity={0}
                />
              </linearGradient>
            </defs>
            <polygon
              points={`0,${height} ${primaryLine} ${width},${height}`}
              fill="url(#mf-trend-fill)"
            />
            <polyline
              points={primaryLine}
              fill="none"
              stroke="var(--color-brand-400)"
              strokeWidth={1.5}
              strokeLinejoin="round"
              vectorEffect="non-scaling-stroke"
            />
            <polyline
              points={secondaryLine}
              fill="none"
              stroke="var(--color-info)"
              strokeWidth={1.25}
              strokeDasharray="4 3"
              strokeLinejoin="round"
              opacity={0.8}
              vectorEffect="non-scaling-stroke"
            />
          </svg>
        ) : null}

        {/* Hover columns. Separate from the SVG so each day gets a real hit
            target regardless of how tightly the polyline is packed. */}
        <div className="absolute inset-0 flex">
          {data.map((point, i) => {
            const N = data.length;
            const pctX = N > 1 ? (i / (N - 1)) * 100 : 50;
            const ratioX = N > 1 ? i / (N - 1) : 0.5;
            const yPrimary = yFor(point.primary, maxPrimary);
            const ySecondary = yFor(point.secondary, maxSecondary);

            const isCurrency = formatSecondary(1).includes("$");
            let unitCostText: string | null = null;
            if (point.primary > 0 && point.secondary > 0) {
              const unitRatio = point.secondary / point.primary;
              if (isCurrency) {
                unitCostText =
                  unitRatio < 0.01
                    ? `$${(unitRatio * 1000).toFixed(2)} / 1k`
                    : `$${unitRatio.toFixed(3)} / call`;
              } else {
                unitCostText = `${unitRatio.toFixed(2)} / unit`;
              }
            }

            return (
              <div
                key={point.day}
                className="group/col flex-1 transition-colors hover:bg-white/[0.015]"
              >
                {/* Vertical crosshair guideline at exact data X */}
                <div
                  style={{ left: `${pctX}%` }}
                  className="pointer-events-none absolute inset-y-0 z-10 w-px -translate-x-1/2 bg-white/15 opacity-0 transition-opacity duration-150 group-hover/col:opacity-100"
                />

                {/* X-axis highlighted date badge at bottom */}
                <span
                  style={{ left: `${pctX}%` }}
                  className="pointer-events-none absolute -bottom-5 z-20 -translate-x-1/2 rounded border border-hairline-strong bg-surface-elevated px-1.5 py-0.5 font-sans text-[10px] font-semibold text-ink-secondary opacity-0 shadow-sm transition-opacity duration-150 group-hover/col:opacity-100"
                >
                  {point.day}
                </span>

                {/* Primary target dot (AI Requests / Amber) */}
                <span
                  style={{ left: `${pctX}%`, top: `${yPrimary}px` }}
                  className="pointer-events-none absolute z-20 size-2 -translate-x-1/2 -translate-y-1/2 rounded-full bg-brand-400 opacity-0 ring-2 ring-surface-overlay transition-opacity duration-150 group-hover/col:opacity-100"
                />

                {/* Secondary target dot (Provider Cost / Blue) */}
                <span
                  style={{ left: `${pctX}%`, top: `${ySecondary}px` }}
                  className="pointer-events-none absolute z-20 size-2 -translate-x-1/2 -translate-y-1/2 rounded-full bg-info opacity-0 ring-2 ring-surface-overlay transition-opacity duration-150 group-hover/col:opacity-100"
                />

                {/* Compact Sleek Micro-Pill Floating Readout */}
                <div
                  className={cn(
                    "pointer-events-none absolute -top-7 z-30 flex items-center gap-2 whitespace-nowrap rounded-md border border-hairline bg-surface-overlay px-2 py-1 font-sans text-[11px] shadow-pop opacity-0 transition-opacity duration-150 group-hover/col:opacity-100",
                    ratioX < 0.2
                      ? "left-0 translate-x-0"
                      : ratioX > 0.8
                        ? "right-0 translate-x-0"
                        : "-translate-x-1/2"
                  )}
                  style={
                    ratioX >= 0.2 && ratioX <= 0.8
                      ? { left: `${pctX}%` }
                      : undefined
                  }
                >
                  <span className="font-bold text-ink">{point.day}</span>
                  <span className="text-ink-faint">·</span>
                  <span className="flex items-center gap-1 text-ink-secondary">
                    <span className="size-1.5 rounded-full bg-brand-400" />
                    {formatPrimary(point.primary)}
                  </span>
                  <span className="text-ink-faint">·</span>
                  <span className="flex items-center gap-1 font-semibold text-ink-secondary">
                    <span className="size-1.5 rounded-full bg-info" />
                    {formatSecondary(point.secondary)}
                  </span>
                  {unitCostText ? (
                    <>
                      <span className="text-ink-faint">·</span>
                      <span className="text-[10px] text-ink-tertiary">
                        {unitCostText}
                      </span>
                    </>
                  ) : null}
                </div>
              </div>
            );
          })}
        </div>
      </div>

      <div
        className={cn(MICRO, MUTED, "mt-2 flex items-center justify-between")}
      >
        <span>{data[0]?.day}</span>
        <span className="hidden sm:block">
          {data[Math.floor(data.length / 2)]?.day}
        </span>
        <span>{data[data.length - 1]?.day}</span>
      </div>
    </figure>
  );
}

/* ── Hour-of-day load ─────────────────────────────────────────────────────── */

/**
 * 24 columns of request volume, peak column picked out in brand orange.
 *
 * UTC, and labelled as such — a load chart silently rendered in the viewer's
 * local timezone would move every bar depending on who opened the panel, which
 * makes "deploy at the quiet hour" advice actively dangerous.
 */
export function HourLoad({
  data,
  primary = "requests",
  className,
}: {
  data: { hour: number; requests: number; sessions: number }[];
  primary?: "requests" | "sessions";
  className?: string;
}) {
  const max = Math.max(...data.map((d) => d[primary]), 0);
  const peak = max > 0 ? data.find((d) => d[primary] === max)?.hour ?? null : null;

  return (
    <div className={cn("flex h-28 items-end gap-[3px]", className)}>
      {data.map((entry) => {
        const value = entry[primary];
        const share = max > 0 ? (value / max) * 100 : 0;
        const isPeak = entry.hour === peak && value > 0;

        return (
          <div
            key={entry.hour}
            className="group/hour relative flex h-full flex-1 flex-col justify-end gap-1"
          >
            <div className="flex flex-1 items-end">
              <span
                className={cn(
                  "mf-grow-y w-full rounded-sm transition-colors duration-200",
                  isPeak
                    ? "bg-brand-400"
                    : "bg-white/[0.12] [html[data-theme=light]_&]:bg-black/[0.08] group-hover/hour:bg-white/25 [html[data-theme=light]_&]:group-hover/hour:bg-black/20",
                )}
                style={{
                  height: `${Math.max(share, 2)}%`,
                  // Sweep left to right across the day rather than all 24
                  // columns popping at once.
                  animationDelay: `${entry.hour * 12}ms`,
                }}
              />
            </div>
            {entry.hour % 6 === 0 ? (
              <span className={cn(NUM, "text-center text-[9px]", MUTED)}>
                {entry.hour}
              </span>
            ) : (
              <span aria-hidden="true" className="h-[13px]" />
            )}

            <span className="pointer-events-none absolute bottom-full left-1/2 z-20 hidden w-max -translate-x-1/2 rounded-lg border border-hairline bg-surface-elevated px-2.5 py-1.5 opacity-0 shadow-pop transition-opacity duration-150 group-hover/hour:opacity-100 sm:block">
              <span className={cn(MICRO, MUTED, "block")}>
                {String(entry.hour).padStart(2, "0")}:00 UTC
              </span>
              <span className={cn(NUM, "mt-0.5 block text-[12px] font-semibold text-ink")}>
                {value.toLocaleString()} {primary}
              </span>
              {primary === "requests" && entry.sessions > 0 ? (
                <span className={cn(NUM, "block text-[11px]", MUTED)}>
                  {entry.sessions} meetings
                </span>
              ) : null}
            </span>
          </div>
        );
      })}
    </div>
  );
}

/* ── Retention cohorts ────────────────────────────────────────────────────── */

/**
 * Weekly signup cohorts against the weeks they came back in.
 *
 * A week the cohort has not lived through yet renders as an inert dash, never
 * as 0% — drawing an unlived week as total churn is the classic way a cohort
 * grid lies about a product that is doing fine.
 */
export function CohortGrid({
  rows,
  className,
}: {
  rows: {
    cohort: string;
    size: number;
    w0: number | null;
    w1: number | null;
    w2: number | null;
    w3: number | null;
  }[];
  className?: string;
}) {
  const weeks: ("w0" | "w1" | "w2" | "w3")[] = ["w0", "w1", "w2", "w3"];

  return (
    <div className={cn("w-full", className)}>
      <table className="w-full table-fixed border-separate border-spacing-y-1 text-left">
        <thead>
          <tr>
            <th scope="col" className={cn(MICRO, MUTED, "w-[28%] pb-1 pr-1 font-semibold")}>
              Cohort
            </th>
            <th
              scope="col"
              className={cn(MICRO, MUTED, "w-[14%] pb-1 pr-1 text-right font-semibold")}
            >
              Size
            </th>
            {weeks.map((week, index) => (
              <th
                key={week}
                scope="col"
                className={cn(MICRO, MUTED, "w-[14.5%] pb-1 text-center font-semibold")}
              >
                W{index}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {rows.map((row) => (
            <tr key={row.cohort}>
              <td className="truncate pr-1 text-[11px] font-semibold text-ink-secondary">
                {new Date(`${row.cohort}T00:00:00`).toLocaleDateString("en-US", {
                  month: "short",
                  day: "numeric",
                })}
              </td>
              <td className={cn(NUM, "pr-1 text-right text-[11px]", MUTED)}>
                {row.size}
              </td>
              {weeks.map((week) => {
                const value = row[week];
                const mature = value !== null && value !== undefined;
                const share =
                  mature && row.size > 0 ? Math.round((value / row.size) * 100) : 0;

                return (
                  <td key={week} className="px-0.5">
                    <div
                      className="group/cell relative grid h-7 place-items-center rounded transition-transform duration-150 hover:scale-105"
                      style={{
                        backgroundColor: mature
                          ? `color-mix(in srgb, var(--color-brand-400) ${
                              share === 0 ? 4 : 10 + share * 0.5
                            }%, transparent)`
                          : "rgba(255,255,255,0.02)",
                      }}
                    >
                      <span
                        className={cn(
                          NUM,
                          "text-[10px] font-semibold",
                          !mature || share === 0 ? "text-ink-faint" : "text-ink",
                        )}
                      >
                        {mature ? `${share}%` : "—"}
                      </span>
                      <span className="pointer-events-none absolute bottom-full left-1/2 z-20 hidden w-max -translate-x-1/2 rounded-lg border border-hairline bg-surface-elevated px-2.5 py-1.5 text-[11px] font-medium text-ink-secondary opacity-0 shadow-pop transition-opacity duration-150 group-hover/cell:opacity-100 sm:block">
                        {mature
                          ? `${value} of ${row.size} came back`
                          : "This cohort has not reached this week yet"}
                      </span>
                    </div>
                  </td>
                );
              })}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

/* ── Composition strip ────────────────────────────────────────────────────── */

/**
 * Single stacked bar for a small set of parts — the shape to reach for when
 * there are three or four categories and the question is "what is the mix",
 * not "what is each exact value".
 */
/** Grey steps for a mix whose parts are categories, not states. */
export const MONO_SHADES = [
  "bg-white/70 [html[data-theme=light]_&]:bg-neutral-800",
  "bg-white/40 [html[data-theme=light]_&]:bg-neutral-600",
  "bg-white/20 [html[data-theme=light]_&]:bg-neutral-400",
  "bg-white/10 [html[data-theme=light]_&]:bg-neutral-300",
];

export function StackStrip({
  segments,
  monochrome = false,
  className,
}: {
  segments: { key: string; label: string; value: number; tone: SignalTone }[];
  /** Shade by position instead of by tone — for categories that carry no state. */
  monochrome?: boolean;
  className?: string;
}) {
  const total = segments.reduce((sum, s) => sum + s.value, 0);
  if (total === 0) return null;
  const fill = (index: number, tone: SignalTone) =>
    monochrome ? MONO_SHADES[index % MONO_SHADES.length] : SIGNAL_BG[tone];

  return (
    <div className={cn("space-y-2", className)}>
      <div className={cn("flex h-2 overflow-hidden rounded-full", WELL)}>
        {segments.map((segment, index) => (
          <div
            key={segment.key}
            className={cn("mf-grow h-full", fill(index, segment.tone))}
            style={{ width: `${(segment.value / total) * 100}%` }}
          />
        ))}
      </div>
      <div className="flex flex-wrap gap-x-3 gap-y-1">
        {segments.map((segment, index) => (
          <span
            key={segment.key}
            className="flex items-center gap-1.5 text-[11.5px] font-medium text-ink-tertiary"
          >
            <span
              aria-hidden="true"
              className={cn("size-1.5 rounded-[2px]", fill(index, segment.tone))}
            />
            {segment.label}
            <span className={cn(NUM, "text-ink-secondary")}>
              {Math.round((segment.value / total) * 100)}%
            </span>
          </span>
        ))}
      </div>
    </div>
  );
}

/* ── Account lifespan ─────────────────────────────────────────────────────── */

/**
 * One account's life on a single track: signed up → first request → last seen
 * → now.
 *
 * A column of dates answers "when did each thing happen"; this answers the
 * question an operator actually has, which is "what shape was this account" —
 * how long it sat dormant before activating, and how much of its life since
 * has gone quiet. Both of those are *distances*, and distances are what a
 * timeline shows and a definition list cannot.
 *
 * `now` is passed in rather than read here so the component stays pure and the
 * whole page can keep rendering on the server.
 */
export function Lifespan({
  joined,
  firstSeen,
  lastSeen,
  now,
  className,
}: {
  joined: string;
  firstSeen: string | null;
  lastSeen: string | null;
  now: number;
  className?: string;
}) {
  const start = new Date(joined).getTime();
  const span = Math.max(now - start, 1);
  const at = (iso: string | null) => {
    if (!iso) return null;
    const time = new Date(iso).getTime();
    if (Number.isNaN(time)) return null;
    return Math.max(0, Math.min(100, ((time - start) / span) * 100));
  };

  const firstPct = at(firstSeen);
  const lastPct = at(lastSeen);
  const activated = firstPct !== null;

  const days = (from: number, to: number) =>
    Math.max(0, Math.round((to - from) / 86_400_000));

  const ageDays = days(start, now);
  const toActivate = firstSeen ? days(start, new Date(firstSeen).getTime()) : null;
  const sinceSeen = lastSeen ? days(new Date(lastSeen).getTime(), now) : null;

  /*
   * Waypoints, then collision-merged.
   *
   * An account that activated the day it signed up puts two marks on the same
   * pixel; drawing both leaves two unlabelled dots on top of each other and a
   * date printed twice. Merging their names onto one mark says the more useful
   * thing — that the two events were the same moment.
   */
  const waypoints = [
    { key: "joined", pct: 0, name: "Signed up", when: joined, tone: "idle" as const },
    activated
      ? {
          key: "first",
          pct: firstPct as number,
          name: "First request",
          when: firstSeen as string,
          tone: "brand" as const,
        }
      : null,
    activated && lastPct !== null
      ? {
          key: "last",
          pct: lastPct,
          name: "Last active",
          when: lastSeen as string,
          tone: "ok" as const,
        }
      : null,
    { key: "now", pct: 100, name: "Today", when: null, tone: "idle" as const },
  ].filter(Boolean) as {
    key: string;
    pct: number;
    name: string;
    when: string | null;
    tone: SignalTone;
  }[];

  const marks: {
    key: string;
    pct: number;
    names: string[];
    when: string | null;
    tone: SignalTone;
  }[] = [];

  for (const point of waypoints) {
    const previous = marks[marks.length - 1];
    // 7% of the track is roughly the width of a two-word label at this size.
    if (previous && point.pct - previous.pct < 7) {
      previous.names.push(point.name);
      // Keep the louder tone and the real timestamp where there is one.
      if (point.tone !== "idle") previous.tone = point.tone;
      if (point.when && !previous.when) previous.when = point.when;
      continue;
    }
    marks.push({
      key: point.key,
      pct: point.pct,
      names: [point.name],
      when: point.when,
      tone: point.tone,
    });
  }

  return (
    <div className={cn("space-y-2", className)}>
      <div className="relative h-9">
        {/* Dormant remainder — dashed, because nothing happened along it. */}
        <div
          aria-hidden="true"
          className="absolute inset-x-0 top-[7px] h-px border-t border-dashed border-hairline-strong"
        />

        {/* Active span: first request to last seen. */}
        {activated && lastPct !== null ? (
          <div
            aria-hidden="true"
            className="mf-grow absolute top-[6px] h-[2.5px] rounded-full bg-gradient-to-r from-brand-400/70 to-ok/70"
            style={{
              left: `${firstPct}%`,
              width: `${Math.max(lastPct - (firstPct ?? 0), 0.8)}%`,
            }}
          />
        ) : null}

        {marks.map((mark) => {
          const anchor =
            mark.pct > 88 ? "end" : mark.pct < 12 ? "start" : "middle";

          return (
            <div
              key={mark.key}
              className="group/mark absolute top-0 flex flex-col"
              style={{
                left: `${mark.pct}%`,
                transform: `translateX(${
                  anchor === "end" ? "-100%" : anchor === "start" ? "0" : "-50%"
                })`,
                alignItems:
                  anchor === "end"
                    ? "flex-end"
                    : anchor === "start"
                      ? "flex-start"
                      : "center",
              }}
            >
              <span
                aria-hidden="true"
                className={cn(
                  "size-1.5 rounded-full ring-2 ring-surface-overlay transition-transform duration-200 group-hover/mark:scale-150",
                  SIGNAL_BG[mark.tone],
                )}
                style={{ marginTop: 4 }}
              />
              <span
                className={cn(
                  MICRO,
                  MUTED,
                  "mt-1.5 whitespace-nowrap normal-case tracking-[0.03em] text-[10.5px]",
                )}
              >
                {mark.names.join(" · ")}
              </span>
              {mark.when ? (
                <span
                  className={cn(
                    NUM,
                    "mt-0.5 whitespace-nowrap text-[9.5px] text-ink-faint",
                  )}
                >
                  {new Date(mark.when).toLocaleDateString("en-US", {
                    month: "short",
                    day: "numeric",
                  })}
                </span>
              ) : null}
            </div>
          );
        })}
      </div>

      <dl className="flex flex-wrap gap-x-5 gap-y-1.5 border-t border-hairline-subtle pt-2">
        <div>
          <dt className={cn(MICRO, MUTED)}>Account age</dt>
          <dd className={cn(NUM, "mt-0.5 text-[12px] font-semibold text-ink")}>
            {ageDays} {ageDays === 1 ? "day" : "days"}
          </dd>
        </div>
        <div>
          <dt className={cn(MICRO, MUTED)}>Time to activate</dt>
          <dd
            className={cn(
              NUM,
              "mt-0.5 text-[12px] font-semibold",
              toActivate === null ? "text-warn" : "text-ink",
            )}
          >
            {toActivate === null
              ? "never"
              : toActivate === 0
                ? "same day"
                : `${toActivate}d`}
          </dd>
        </div>
        <div>
          <dt className={cn(MICRO, MUTED)}>Quiet for</dt>
          <dd
            className={cn(
              NUM,
              "mt-0.5 text-[12px] font-semibold",
              sinceSeen !== null && sinceSeen > 14 ? "text-warn" : "text-ink",
            )}
          >
            {sinceSeen === null
              ? "—"
              : sinceSeen === 0
                ? "active today"
                : `${sinceSeen}d`}
          </dd>
        </div>
      </dl>
    </div>
  );
}
