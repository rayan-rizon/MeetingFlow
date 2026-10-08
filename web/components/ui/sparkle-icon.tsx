"use client";

import { useId } from "react";
import { cn } from "@/lib/utils";

/**
 * A three-star sparkle drawn for the brand rather than borrowed from the icon
 * set: one curved four-point star in the brand gradient, with two smaller
 * stars that twinkle out of step with it.
 *
 * Motion is CSS only (`.mf-spark-*` in globals.css) and switches off under
 * prefers-reduced-motion, leaving a static, fully visible mark. Pass
 * `animated={false}` to render it still regardless.
 */
export function SparkleIcon({
  className,
  animated = true,
}: {
  className?: string;
  animated?: boolean;
}) {
  // Gradient ids must be unique per instance or every copy on the page
  // paints with whichever <defs> the browser found first.
  const gradientId = useId();

  return (
    <svg
      viewBox="0 0 24 24"
      aria-hidden="true"
      focusable="false"
      className={cn("size-3.5 overflow-visible drop-shadow-[0_0_4px_rgba(255,85,0,0.55)]", className)}
    >
      <defs>
        <linearGradient id={gradientId} x1="4" y1="4" x2="20" y2="22" gradientUnits="userSpaceOnUse">
          <stop offset="0" stopColor="#ffd1a8" />
          <stop offset="0.45" stopColor="#ff8c42" />
          <stop offset="1" stopColor="#ff5500" />
        </linearGradient>
      </defs>

      {/* Main star — curved sides, centred slightly low-left */}
      <path
        className={cn(animated && "mf-spark-main")}
        fill={`url(#${gradientId})`}
        d="M10 3.5c.55 4.6 3.4 7.45 8 8-4.6.55-7.45 3.4-8 8-.55-4.6-3.4-7.45-8-8 4.6-.55 7.45-3.4 8-8Z"
      />

      {/* Upper-right twinkle */}
      <path
        className={cn(animated && "mf-spark-twinkle")}
        fill="#ffd1a8"
        d="M19 1.5c.2 1.7 1.3 2.8 3 3-1.7.2-2.8 1.3-3 3-.2-1.7-1.3-2.8-3-3 1.7-.2 2.8-1.3 3-3Z"
      />

      {/* Lower-right twinkle, out of phase with the first */}
      <path
        className={cn(animated && "mf-spark-twinkle mf-spark-twinkle-late")}
        fill="#ff8c42"
        d="M19.5 16.5c.13 1.1.85 1.82 2 2-1.15.13-1.87.85-2 2-.13-1.15-.85-1.87-2-2 1.15-.18 1.87-.9 2-2Z"
      />
    </svg>
  );
}
