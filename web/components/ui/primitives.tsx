import type { LucideIcon } from "lucide-react";
import type { ReactNode } from "react";
import { cn } from "@/lib/utils";
import { RUNWAY_BAR, creditRunway } from "@/lib/credit-runway";

/* ── Surfaces ─────────────────────────────────────────────────────────────── */

export function Card({
  className,
  children,
  ...props
}: React.ComponentPropsWithoutRef<"div">) {
  return (
    <div className={cn("mf-card", className)} {...props}>
      {children}
    </div>
  );
}

export function Panel({
  className,
  children,
  ...props
}: React.ComponentPropsWithoutRef<"div">) {
  return (
    <div className={cn("mf-panel", className)} {...props}>
      {children}
    </div>
  );
}

/* ── Section header ───────────────────────────────────────────────────────── */

export function SectionHeader({
  eyebrow,
  title,
  description,
  action,
  className,
}: {
  eyebrow?: string;
  title: string;
  description?: string;
  action?: ReactNode;
  className?: string;
}) {
  return (
    <div
      className={cn(
        "flex flex-col gap-1.5 sm:flex-row sm:items-end sm:justify-between sm:gap-2.5",
        className,
      )}
    >
      <div className="min-w-0 flex-1">
        {eyebrow ? <p className="mf-eyebrow mb-1 sm:mb-1.5">{eyebrow}</p> : null}
        <div className="flex items-center justify-between gap-3">
          <h2 className="font-display text-lg font-bold tracking-tight text-ink sm:text-xl text-balance">
            {title}
          </h2>
          {action ? <div className="shrink-0 sm:hidden">{action}</div> : null}
        </div>
        {description ? (
          <p className="mt-1 max-w-2xl text-xs sm:text-[12.5px] leading-relaxed text-ink-secondary text-pretty">
            {description}
          </p>
        ) : null}
      </div>
      {action ? <div className="hidden shrink-0 sm:block">{action}</div> : null}
    </div>
  );
}

/* ── Status pill ──────────────────────────────────────────────────────────── */

export type StatusTone = "ok" | "warn" | "danger" | "info" | "brand" | "neutral";

const toneStyles: Record<StatusTone, string> = {
  ok: "border-white/[0.12] bg-ok/[0.08] text-ok shadow-[inset_0_1px_0_0_rgba(255,255,255,0.12)] backdrop-blur-md [html[data-theme=light]_&]:border-emerald-600/20 [html[data-theme=light]_&]:bg-emerald-500/10 [html[data-theme=light]_&]:text-emerald-700",
  warn: "border-white/[0.12] bg-warn/[0.08] text-warn shadow-[inset_0_1px_0_0_rgba(255,255,255,0.12)] backdrop-blur-md [html[data-theme=light]_&]:border-amber-600/20 [html[data-theme=light]_&]:bg-amber-500/10 [html[data-theme=light]_&]:text-amber-800",
  danger: "border-white/[0.12] bg-danger/[0.08] text-danger shadow-[inset_0_1px_0_0_rgba(255,255,255,0.12)] backdrop-blur-md [html[data-theme=light]_&]:border-rose-600/20 [html[data-theme=light]_&]:bg-rose-500/10 [html[data-theme=light]_&]:text-rose-700",
  info: "border-white/[0.12] bg-info/[0.08] text-info shadow-[inset_0_1px_0_0_rgba(255,255,255,0.12)] backdrop-blur-md [html[data-theme=light]_&]:border-sky-600/20 [html[data-theme=light]_&]:bg-sky-500/10 [html[data-theme=light]_&]:text-sky-700",
  brand: "border-white/[0.12] bg-gradient-to-b from-white/[0.08] to-brand-500/[0.04] text-brand-300 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.18)] backdrop-blur-md [html[data-theme=light]_&]:border-brand-500/25 [html[data-theme=light]_&]:bg-brand-50 [html[data-theme=light]_&]:text-brand-600",
  neutral: "border-white/[0.08] bg-white/[0.03] text-ink-secondary shadow-[inset_0_1px_0_0_rgba(255,255,255,0.06)] backdrop-blur-md [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:text-[#52525B]",
};

export function StatusPill({
  tone = "neutral",
  icon: Icon,
  children,
  pulse = false,
  className,
}: {
  tone?: StatusTone;
  icon?: LucideIcon;
  children: ReactNode;
  pulse?: boolean;
  className?: string;
}) {
  return (
    <span
      className={cn(
        "inline-flex items-center gap-1.5 rounded-full border px-2.5 py-0.5 font-sans text-[11px] font-semibold tracking-[-0.01em]",
        toneStyles[tone],
        className,
      )}
    >
      {pulse ? (
        <span className="relative flex size-1.5">
          <span className="absolute inline-flex size-full animate-ping rounded-full bg-current opacity-70" />
          <span className="relative inline-flex size-1.5 rounded-full bg-current" />
        </span>
      ) : Icon ? (
        <Icon className="size-3" aria-hidden="true" />
      ) : null}
      {children}
    </span>
  );
}

/* ── Usage meter ──────────────────────────────────────────────────────────── */

export function Meter({
  label,
  used,
  limit,
  packCredits = 0,
  unit,
  icon: Icon,
  className,
}: {
  label: string;
  used: number;
  limit: number;
  /** Add-on credits: they keep the meter out of the warning colours and are listed under it. */
  packCredits?: number;
  unit?: string;
  icon?: LucideIcon;
  className?: string;
}) {
  const unlimited = limit < 0;
  const pct = unlimited
    ? 0
    : limit > 0
      ? Math.min((used / limit) * 100, 100)
      : 0;

  // Brand orange, red only when almost out (lib/credit-runway).
  const tone = unlimited ? RUNWAY_BAR.normal : RUNWAY_BAR[creditRunway(Math.max(0, limit - used) + packCredits, limit)];

  // Whole credits: "353.0 / 5,000" read as a different unit from the limit.
  const format = (n: number) => Math.round(n).toLocaleString();

  return (
    <div className={cn("space-y-2", className)}>
      <div className="flex items-center justify-between gap-3">
        <span className="flex items-center gap-2 text-[13px] font-medium text-ink-secondary">
          {Icon ? <Icon className="size-3.5 text-ink-tertiary" aria-hidden="true" /> : null}
          {label}
        </span>
        <span className="tabular text-[13px] font-semibold text-ink">
          {format(used)}
          <span className="font-normal text-ink-tertiary">
            {" / "}
            {unlimited ? "∞" : format(limit)}
            {unit ? ` ${unit}` : ""}
          </span>
        </span>
      </div>
      <div
        className="h-1.5 w-full overflow-hidden rounded-full bg-white/[0.07] [html[data-theme=light]_&]:bg-black/[0.08]"
        role="progressbar"
        aria-valuenow={Math.round(pct)}
        aria-valuemin={0}
        aria-valuemax={100}
        aria-label={label}
      >
        <div
          className={cn("mf-grow h-full rounded-full transition-colors duration-200 ease-out", tone)}
          style={{ width: `${unlimited ? 100 : pct}%` }}
        />
      </div>
      {packCredits > 0 ? (
        <p className="tabular text-[11px] text-ink-tertiary">
          + {format(packCredits)} pack credits ·{" "}
          <span className="text-ink-secondary">{format(Math.max(0, limit - used) + packCredits)} left</span>
        </p>
      ) : null}
    </div>
  );
}

/* ── Empty state ──────────────────────────────────────────────────────────── */

export function EmptyState({
  icon: Icon,
  title,
  description,
  action,
  className,
}: {
  icon: LucideIcon;
  title: string;
  description: string;
  action?: ReactNode;
  className?: string;
}) {
  return (
    <div
      className={cn(
        "flex flex-col items-center justify-center rounded-2xl border border-dashed border-hairline px-6 py-8 text-center",
        className,
      )}
    >
      <div className="mb-3 flex size-10 items-center justify-center rounded-xl border border-hairline bg-white/[0.03] text-ink-tertiary [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-black/[0.03]">
        <Icon className="size-[18px]" aria-hidden="true" />
      </div>
      <p className="font-display text-[14px] font-semibold text-ink">{title}</p>
      <p className="mt-1.5 max-w-sm text-[12.5px] leading-relaxed text-ink-tertiary">
        {description}
      </p>
      {action ? <div className="mt-4">{action}</div> : null}
    </div>
  );
}

/* ── Field ────────────────────────────────────────────────────────────────── */

export function Field({
  label,
  hint,
  htmlFor,
  children,
  className,
}: {
  label: string;
  hint?: string;
  htmlFor?: string;
  children: ReactNode;
  className?: string;
}) {
  return (
    <div className={cn("space-y-1.5", className)}>
      <label
        htmlFor={htmlFor}
        className="block font-mono text-[10px] font-semibold uppercase tracking-[0.14em] text-ink-tertiary"
      >
        {label}
      </label>
      {children}
      {hint ? <p className="text-xs text-ink-faint">{hint}</p> : null}
    </div>
  );
}
