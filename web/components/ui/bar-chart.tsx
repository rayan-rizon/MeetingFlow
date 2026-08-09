"use client";

import { useId, useMemo, useState } from "react";
import { cn } from "@/lib/utils";

export type BarPoint = {
  /** ISO date or any short label used on the axis and in the table view. */
  label: string;
  value: number;
};

/**
 * Single-series column chart.
 *
 * Deliberately one series per chart: two measures on different scales get two
 * charts rather than a second y-axis. Colour therefore carries no identity, so
 * there is no legend — the title names the series.
 *
 * Rendered with elements rather than SVG so the 4px rounded data-ends stay
 * circular at any container width, and so each column is natively hoverable and
 * focusable. A table view sits underneath for screen readers and for anyone who
 * needs the exact numbers.
 */
export function BarChart({
  data,
  title,
  unit,
  format,
  decimals,
  tone = "brand",
  height = 180,
  className,
}: {
  data: BarPoint[];
  title: string;
  unit?: string;
  format?: (value: number) => string;
  decimals?: number;
  tone?: "brand" | "ok" | "info";
  height?: number;
  className?: string;
}) {
  const [active, setActive] = useState<number | null>(null);
  const tableId = useId();

  const formatValue = (n: number) => {
    if (format) return format(n);
    if (decimals !== undefined) {
      return Number.isInteger(n) ? String(n) : n.toFixed(decimals);
    }
    return n.toLocaleString();
  };

  const { max, total, peakIndex } = useMemo(() => {
    let max = 0;
    let total = 0;
    let peakIndex = -1;
    data.forEach((point, i) => {
      total += point.value;
      if (point.value > max) {
        max = point.value;
        peakIndex = i;
      }
    });
    return { max, total, peakIndex };
  }, [data]);

  const fill =
    tone === "ok" ? "bg-ok" : tone === "info" ? "bg-info" : "bg-brand-400";

  const empty = total === 0;

  return (
    <figure className={cn("space-y-4", className)}>
      <figcaption className="flex items-baseline justify-between gap-3">
        <span className="mf-eyebrow">{title}</span>
        <span className="tabular text-sm font-semibold text-ink">
          {formatValue(total)}
          {unit ? (
            <span className="ml-1 font-sans font-normal text-ink-tertiary">
              {unit}
            </span>
          ) : null}
        </span>
      </figcaption>

      <div className="relative" style={{ height }}>
        {/* Recessive gridlines — three, unlabelled except the ceiling. */}
        <div aria-hidden="true" className="absolute inset-0 flex flex-col justify-between">
          {[0, 1, 2].map((i) => (
            <div key={i} className="h-px w-full bg-white/[0.045]" />
          ))}
        </div>

        {!empty ? (
          <span
            aria-hidden="true"
            className="tabular absolute -top-1 right-0 text-[10px] text-ink-faint"
          >
            {formatValue(max)}
          </span>
        ) : null}

        <div
          className="relative flex h-full items-end gap-0.5"
          onMouseLeave={() => setActive(null)}
        >
          {data.map((point, i) => {
            const pct = max > 0 ? (point.value / max) * 100 : 0;
            const isActive = active === i;
            const isPeak = i === peakIndex && point.value > 0;

            return (
              <button
                key={`${point.label}-${i}`}
                type="button"
                tabIndex={-1}
                aria-hidden="true"
                onMouseEnter={() => setActive(i)}
                onFocus={() => setActive(i)}
                className="group relative flex h-full flex-1 items-end"
              >
                {/* Full-height hit target so thin bars are still easy to hover. */}
                <span
                  className={cn(
                    "absolute inset-0 rounded-sm transition-colors",
                    isActive ? "bg-white/[0.04]" : "bg-transparent",
                  )}
                />
                <span
                  className={cn(
                    "relative w-full rounded-t-[4px] transition-[height,opacity] duration-500 ease-out-expo",
                    fill,
                    point.value === 0 && "bg-white/[0.06]",
                    active !== null && !isActive && "opacity-45",
                  )}
                  style={{
                    height: point.value === 0 ? "2px" : `${Math.max(pct, 2)}%`,
                  }}
                />

                {isActive ? (
                  <span className="pointer-events-none absolute bottom-full left-1/2 z-10 mb-2 -translate-x-1/2 whitespace-nowrap rounded-lg border border-hairline bg-surface-elevated px-2.5 py-1.5 shadow-pop">
                    <span className="block font-mono text-[10px] uppercase tracking-[0.1em] text-ink-tertiary">
                      {point.label}
                    </span>
                    <span className="tabular block text-[13px] font-semibold text-ink">
                      {formatValue(point.value)}
                      {unit ? ` ${unit}` : ""}
                    </span>
                  </span>
                ) : null}

                {/* Direct-label the peak only — never a number on every column. */}
                {isPeak && active === null ? (
                  <span
                    className="tabular pointer-events-none absolute bottom-full left-1/2 mb-1 -translate-x-1/2 text-[10px] font-semibold text-ink-tertiary"
                    style={{ marginBottom: `calc(${Math.max(pct, 2)}% + 4px)` }}
                  />
                ) : null}
              </button>
            );
          })}
        </div>
      </div>

      {/* Axis: first, middle and last only — a 30-tick axis is noise. */}
      <div className="flex items-center justify-between font-mono text-[10px] text-ink-faint">
        <span>{data[0]?.label}</span>
        <span className="hidden sm:block">
          {data[Math.floor(data.length / 2)]?.label}
        </span>
        <span>{data[data.length - 1]?.label}</span>
      </div>

      <details className="group">
        <summary className="cursor-pointer list-none text-[11px] text-ink-faint transition-colors hover:text-ink-tertiary">
          <span className="group-open:hidden">Show data table</span>
          <span className="hidden group-open:inline">Hide data table</span>
        </summary>
        <div className="mt-3 max-h-56 overflow-y-auto rounded-lg border border-hairline-subtle">
          <table id={tableId} className="w-full text-left text-[12px]">
            <caption className="sr-only">{title}</caption>
            <thead className="sticky top-0 bg-surface-overlay">
              <tr>
                <th scope="col" className="px-3 py-2 font-mono text-[10px] uppercase tracking-[0.12em] text-ink-tertiary">
                  Date
                </th>
                <th scope="col" className="px-3 py-2 text-right font-mono text-[10px] uppercase tracking-[0.12em] text-ink-tertiary">
                  {unit ?? "Value"}
                </th>
              </tr>
            </thead>
            <tbody className="divide-y divide-white/[0.04]">
              {data.map((point, i) => (
                <tr key={`${point.label}-row-${i}`}>
                  <td className="px-3 py-1.5 text-ink-tertiary">{point.label}</td>
                  <td className="tabular px-3 py-1.5 text-right text-ink-secondary">
                    {formatValue(point.value)}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </details>
    </figure>
  );
}
