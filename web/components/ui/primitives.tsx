import type { LucideIcon } from "lucide-react";
import type { ReactNode } from "react";
import { cn } from "@/lib/utils";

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
        "flex flex-col gap-2.5 sm:flex-row sm:items-end sm:justify-between",
        className,
      )}
    >
      <div className="min-w-0">
        {eyebrow ? <p className="mf-eyebrow mb-1.5">{eyebrow}</p> : null}
        <h2 className="font-display text-xl font-bold tracking-tight text-ink text-balance">
          {title}
        </h2>
        {description ? (
          <p className="mt-1 max-w-2xl text-[12.5px] leading-relaxed text-ink-secondary text-pretty">
            {description}
          </p>
        ) : null}
      </div>
      {action ? <div className="shrink-0">{action}</div> : null}
    </div>
  );
}

/* ── Status pill ──────────────────────────────────────────────────────────── */

export type StatusTone = "ok" | "warn" | "danger" | "info" | "brand" | "neutral";

const toneStyles: Record<StatusTone, string> = {
  ok: "border-ok/30 bg-surface-base text-ok shadow-sm",
  warn: "border-warn/30 bg-surface-base text-warn shadow-sm",
  danger: "border-danger/30 bg-surface-base text-danger shadow-sm",
  info: "border-info/30 bg-surface-base text-info shadow-sm",
  brand: "border-brand-400/40 bg-surface-base text-brand-300 shadow-sm",
  neutral: "border-hairline bg-surface-base text-ink-secondary shadow-sm",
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
        "inline-flex items-center gap-1.5 rounded-full border px-2.5 py-1 font-mono text-[10px] font-semibold uppercase tracking-[0.12em]",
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
  unit,
  icon: Icon,
  className,
}: {
  label: string;
  used: number;
  limit: number;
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

  // Colour is a signal, not decoration: the bar only leaves brand amber when
  // the user is actually close to being cut off.
  const tone =
    pct >= 95 ? "bg-danger" : pct >= 80 ? "bg-warn" : "bg-brand-400";

  const format = (n: number) =>
    Number.isInteger(n) ? n.toLocaleString() : n.toFixed(1);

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
        className="h-1.5 w-full overflow-hidden rounded-full bg-white/[0.07]"
        role="progressbar"
        aria-valuenow={Math.round(pct)}
        aria-valuemin={0}
        aria-valuemax={100}
        aria-label={label}
      >
        <div
          className={cn("mf-grow h-full rounded-full", tone)}
          style={{ width: `${unlimited ? 100 : pct}%` }}
        />
      </div>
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
      <div className="mb-3 flex size-10 items-center justify-center rounded-xl border border-hairline bg-white/[0.03] text-ink-tertiary">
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
