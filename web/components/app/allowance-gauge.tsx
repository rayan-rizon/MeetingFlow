import { cn } from "@/lib/utils";
import { RUNWAY_STROKE, RUNWAY_TEXT, creditRunway } from "@/lib/credit-runway";

/**
 * Credit allowance as a 270° arc.
 *
 * The dashboard's job is to answer "how much have I got left" before the
 * customer has finished reading the page, and a 6px horizontal bar in a wide
 * panel answers it only after you have found it and worked out which end is
 * which. An arc with the number inside it is the shape a fuel gauge has for the
 * same reason — the remaining sweep *is* the answer.
 *
 * Pure SVG so it renders on the server. The sweep animates via
 * `stroke-dashoffset` against two custom properties, which keeps the whole
 * thing on the compositor and costs no JavaScript.
 */

const SIZE = 168;
const STROKE = 12;
const RADIUS = (SIZE - STROKE) / 2;
const CIRCUMFERENCE = 2 * Math.PI * RADIUS;
/** 270° of the circle; the remaining quarter is the gap at the bottom. */
const ARC = CIRCUMFERENCE * 0.75;

export function AllowanceGauge({
  used,
  limit,
  packCredits = 0,
  className,
}: {
  used: number;
  limit: number;
  packCredits?: number;
  className?: string;
}) {
  const unlimited = limit < 0;
  const remaining = unlimited ? Infinity : Math.max(limit - used, 0);
  const consumed = unlimited || limit === 0 ? 0 : Math.min(used / limit, 1);

  // Brand orange, red only when almost out (lib/credit-runway).
  const level = unlimited ? "normal" : creditRunway(remaining + packCredits, limit);
  const tone = RUNWAY_STROKE[level];

  const headline = unlimited
    ? "∞"
    : Math.round(remaining + packCredits).toLocaleString();

  return (
    <div
      className={cn("relative shrink-0 size-[144px] sm:size-[168px]", className)}
    >
      <svg
        viewBox={`0 0 ${SIZE} ${SIZE}`}
        role="img"
        aria-label={
          unlimited
            ? "Unlimited credits"
            : packCredits > 0
              ? `${headline} credits available (${Math.round(remaining)} monthly allowance, ${Math.round(packCredits)} add-on)`
              : `${Math.round(remaining)} of ${limit} credits remaining`
        }
        // Rotated so the 90° gap sits at the bottom, centred.
        style={{ transform: "rotate(135deg)" }}
        className="size-full"
      >
        <circle
          cx={SIZE / 2}
          cy={SIZE / 2}
          r={RADIUS}
          fill="none"
          stroke="currentColor"
          strokeWidth={STROKE}
          strokeLinecap="round"
          strokeDasharray={`${ARC} ${CIRCUMFERENCE}`}
          className="text-white/[0.06] [html[data-theme=light]_&]:text-black/[0.08]"
        />
        {!unlimited && consumed > 0 ? (
          <circle
            cx={SIZE / 2}
            cy={SIZE / 2}
            r={RADIUS}
            fill="none"
            stroke={tone}
            strokeWidth={STROKE}
            strokeLinecap="round"
            strokeDasharray={`${ARC} ${CIRCUMFERENCE}`}
            className="mf-arc"
            style={
              {
                "--arc-from": ARC,
                "--arc-to": ARC * (1 - consumed),
                strokeDashoffset: ARC * (1 - consumed),
              } as React.CSSProperties
            }
          />
        ) : null}
      </svg>

      <div className="absolute inset-0 flex flex-col items-center justify-center pb-2.5 sm:pb-3 text-center">
        <span className={cn("tabular font-display text-[28px] sm:text-[34px] font-bold leading-none transition-colors duration-200 ease-out", RUNWAY_TEXT[level])}>
          {headline}
        </span>
        <span className="mf-eyebrow mt-1.5 sm:mt-2 !text-[9.5px] sm:!text-[10px]">
          {unlimited ? "unlimited" : "credits left"}
        </span>
      </div>
    </div>
  );
}
