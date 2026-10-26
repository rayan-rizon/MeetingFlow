import type { SignalTone } from "@/components/console/kit";

/**
 * How close an account is to running out, as a colour. Same rule as the macOS
 * and Windows apps (`CreditRunway`), so every surface agrees: measured on what
 * is left (allowance plus Boost) in meeting time, not on "% used" — 70% used
 * is 8 minutes on Free and still hours on Premium.
 */
export type CreditRunwayLevel = "normal" | "low" | "critical";

/** Credits per assisted minute at the default Smart Saver setup (AppConfig parity). */
const CREDITS_PER_MINUTE = 4.5;

export function creditRunway(remainingCredits: number, creditLimit: number): CreditRunwayLevel {
  if (!(creditLimit > 0)) return "normal";
  const share = remainingCredits / creditLimit;
  const minutes = remainingCredits / CREDITS_PER_MINUTE;
  if (share < 0.05 || (minutes < 15 && share < 0.25)) return "critical";
  if (share < 0.2 || (minutes < 60 && share < 0.5)) return "low";
  return "normal";
}

/**
 * On the web the usage bar is brand orange, and turns red only when almost out.
 * "low" keeps its own level for the warning copy, but shares the orange.
 */
export const RUNWAY_TONE: Record<CreditRunwayLevel, SignalTone> = {
  normal: "brand",
  low: "brand",
  critical: "danger",
};

export const RUNWAY_BAR: Record<CreditRunwayLevel, string> = {
  normal: "bg-brand-400",
  low: "bg-brand-400",
  critical: "bg-danger",
};

export const RUNWAY_TEXT: Record<CreditRunwayLevel, string> = {
  normal: "text-ink",
  low: "text-brand-300",
  critical: "text-danger",
};

export const RUNWAY_STROKE: Record<CreditRunwayLevel, string> = {
  normal: "var(--color-brand-400)",
  low: "var(--color-brand-400)",
  critical: "var(--color-danger)",
};
