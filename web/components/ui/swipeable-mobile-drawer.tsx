"use client";

import { useEffect, type ReactNode } from "react";
import {
  AnimatePresence,
  motion,
  useMotionValue,
  useReducedMotion,
  useTransform,
} from "framer-motion";

/**
 * Interruptible, 1:1 swipe-to-dismiss mobile navigation drawer.
 *
 * Tracks horizontal drag directly via a MotionValue (`x`) and derives the
 * backdrop opacity from the same value so the scrim stays locked to the
 * drawer's position even mid-gesture or when reversed.
 */
export function SwipeableMobileDrawer({
  open,
  onClose,
  ariaLabel,
  widthPx = 264,
  children,
}: {
  open: boolean;
  onClose: () => void;
  ariaLabel: string;
  widthPx?: number;
  children: ReactNode;
}) {
  const reduceMotion = useReducedMotion();
  const x = useMotionValue(-widthPx);
  const overlayOpacity = useTransform(x, [-widthPx, 0], [0, 1]);

  useEffect(() => {
    if (!open) return;
    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key === "Escape") onClose();
    };
    window.addEventListener("keydown", handleKeyDown);
    return () => window.removeEventListener("keydown", handleKeyDown);
  }, [open, onClose]);

  const transition = reduceMotion
    ? { duration: 0.15, ease: "easeOut" as const }
    : { type: "spring" as const, stiffness: 420, damping: 40 };

  return (
    <AnimatePresence>
      {open ? (
        <>
          <motion.div
            style={{ opacity: overlayOpacity }}
            onClick={onClose}
            className="fixed inset-0 z-40 bg-black/70 [html[data-theme=light]_&]:bg-black/30 backdrop-blur-sm lg:hidden"
          />
          <motion.aside
            aria-label={ariaLabel}
            initial={{ x: -widthPx }}
            animate={{ x: 0 }}
            exit={{ x: -widthPx }}
            transition={transition}
            drag="x"
            dragDirectionLock
            dragConstraints={{ left: 0, right: 0 }}
            dragElastic={{ left: 1, right: 0.04 }}
            dragMomentum={false}
            onDragEnd={(_, info) => {
              if (info.offset.x < -90 || info.velocity.x < -400) {
                onClose();
              }
            }}
            style={{ x, width: `${widthPx}px`, touchAction: "pan-y" }}
            className="fixed inset-y-0 start-0 z-50 border-r border-hairline bg-surface-sunken pt-[env(safe-area-inset-top,0px)] pb-[env(safe-area-inset-bottom,0px)] lg:hidden"
          >
            {children}
          </motion.aside>
        </>
      ) : null}
    </AnimatePresence>
  );
}
