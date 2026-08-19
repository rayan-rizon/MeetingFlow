"use client";

import { useCallback, useEffect, useRef, useState, type ReactNode } from "react";
import { createPortal } from "react-dom";
import { cn } from "@/lib/utils";

/**
 * Tooltip for the admin panel.
 *
 * The previous version was a CSS-only absolutely-positioned sibling, which is
 * cheap and needs no JavaScript — but it is laid out inside its trigger's
 * stacking context, and most of this panel's triggers live inside something
 * with `overflow: hidden`: the KPI rail clips to round its divided grid, and
 * every table sits in an `overflow-x: auto` scroller. The result was that the
 * tooltips explaining the eight headline figures were silently sliced off.
 *
 * This renders into a portal on `document.body` at fixed coordinates instead,
 * so no ancestor can clip it. That costs a little client JavaScript, which is
 * worth paying for the one component whose entire job is to be visible.
 *
 * It also does the things the CSS version could not:
 *   - opens on keyboard focus, not only pointer hover
 *   - closes on Escape, and on scroll (a tooltip pinned to fixed coordinates
 *     would otherwise drift away from the element it describes)
 *   - flips below the trigger when there is no room above
 *   - clamps to the viewport instead of overflowing off-screen
 */

const GAP = 8;
const MARGIN = 8;
const MAX_WIDTH = 260;

type Position = { top: number; left: number; below: boolean };

export function Tip({
  content,
  className,
  children,
}: {
  content: ReactNode;
  className?: string;
  children: ReactNode;
}) {
  const triggerRef = useRef<HTMLSpanElement>(null);
  const [position, setPosition] = useState<Position | null>(null);

  const close = useCallback(() => setPosition(null), []);

  const open = useCallback(() => {
    const rect = triggerRef.current?.getBoundingClientRect();
    if (!rect) return;

    // Flip below when the trigger sits too close to the top of the viewport —
    // the top row of a KPI rail is exactly that case.
    const below = rect.top < 96;
    const half = Math.min(MAX_WIDTH, window.innerWidth - MARGIN * 2) / 2;
    const centre = rect.left + rect.width / 2;

    setPosition({
      top: below ? rect.bottom + GAP : rect.top - GAP,
      left: Math.min(
        Math.max(centre, MARGIN + half),
        window.innerWidth - MARGIN - half,
      ),
      below,
    });
  }, []);

  const isOpen = position !== null;

  useEffect(() => {
    if (!isOpen) return;

    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === "Escape") close();
    };
    // `capture` so a scroll inside any of the panel's own scrollers closes it
    // too, not just a scroll of the page.
    window.addEventListener("scroll", close, true);
    window.addEventListener("resize", close);
    window.addEventListener("keydown", onKeyDown);

    return () => {
      window.removeEventListener("scroll", close, true);
      window.removeEventListener("resize", close);
      window.removeEventListener("keydown", onKeyDown);
    };
  }, [isOpen, close]);

  return (
    <>
      <span
        ref={triggerRef}
        tabIndex={0}
        onPointerEnter={open}
        onPointerLeave={close}
        onFocus={open}
        onBlur={close}
        className={cn(
          "relative inline-flex rounded-sm outline-none focus-visible:ring-2 focus-visible:ring-brand-400/50",
          className,
        )}
      >
        {children}
      </span>

      {/* Mounted only while open, so there is no document access during SSR. */}
      {position
        ? createPortal(
            <span
              role="tooltip"
              style={{
                position: "fixed",
                top: position.top,
                left: position.left,
                maxWidth: MAX_WIDTH,
                transform: `translate(-50%, ${position.below ? "0" : "-100%"})`,
              }}
              className="pointer-events-none z-[100] block animate-[mf-tip_140ms_var(--ease-out-expo)_both] rounded-lg border border-hairline bg-surface-elevated px-2.5 py-1.5 text-[11px] font-medium leading-snug text-ink-secondary shadow-pop"
            >
              {content}
            </span>,
            document.body,
          )
        : null}
    </>
  );
}
