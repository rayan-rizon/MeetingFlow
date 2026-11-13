"use client";

import { X } from "lucide-react";
import { useState, type ReactNode } from "react";
import { cn } from "@/lib/utils";

const EXIT_MS = 150;

/**
 * Wraps a card the user may close for good. The choice is a cookie holding the
 * account id, read by the server so a dismissed card is never rendered and
 * never flashes back; a different account on the same browser still sees its
 * own card.
 *
 * The exit runs on an inner element because the outer one is usually a child
 * of a staggered entrance, whose filled `opacity` animation would override it.
 * Removal is on a timer rather than `transitionend`, which never fires when
 * motion is reduced or the transition is overridden.
 */
export function DismissibleCard({
  cookieName,
  value,
  label,
  className,
  children,
}: {
  cookieName: string;
  value: string;
  /** Accessible name for the close button, e.g. "Dismiss getting started". */
  label: string;
  className?: string;
  children: ReactNode;
}) {
  const [state, setState] = useState<"open" | "closing" | "closed">("open");

  if (state === "closed") return null;

  function dismiss() {
    const secure = window.location.protocol === "https:" ? "; Secure" : "";
    document.cookie = `${cookieName}=${encodeURIComponent(value)}; Max-Age=31536000; Path=/; SameSite=Lax${secure}`;
    setState("closing");
    window.setTimeout(() => setState("closed"), EXIT_MS);
  }

  return (
    <div className={className}>
      <div
        className={cn(
          "relative transition-[opacity,scale] duration-150 ease-out motion-reduce:transition-opacity",
          state === "closing" && "pointer-events-none scale-[0.98] opacity-0",
        )}
      >
        {children}
        <button
          type="button"
          onClick={dismiss}
          aria-label={label}
          title="Dismiss"
          className="absolute right-3 top-3 grid size-7 cursor-pointer place-items-center rounded-md text-ink-tertiary transition-colors before:absolute before:-inset-2 hover:bg-white/[0.06] hover:text-ink active:scale-[0.96] focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-brand-400"
        >
          <X className="size-4" aria-hidden="true" />
        </button>
      </div>
    </div>
  );
}
