"use client";

import { useEffect, useState, useRef } from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";

/**
 * AnimatedHeroTitle
 *
 * Implements kinetic typography for the hero headline following motion-design principles:
 * - Premium personality: smooth decelerating exponential curve ([0.16, 1, 0.3, 1]) for entrances,
 *   crisp accelerating curve ([0.32, 0, 0.67, 0]) for departures.
 * - Directional hierarchy: vertical roll (sliding up into focus, departing up out of frame)
 *   simulating precision instrument dials.
 * - Optical depth: subtle 4px motion blur on entry/exit simulating camera shutter dynamics.
 * - Accessibility: respects prefers-reduced-motion with gentle opacity crossfade;
 *   screen readers receive complete semantic text without disruptive interval announcements.
 * - Layout resilience: pauses on tab blur/document hidden or mouse hover.
 */

const ROTATING_PHRASES = [
  "your calls",
  "sales calls",
  "job interviews",
  "freelance calls",
  "client reviews",
  "board pitches",
] as const;

export function AnimatedHeroTitle() {
  const [index, setIndex] = useState(0);
  const [isHovered, setIsHovered] = useState(false);
  const shouldReduceMotion = useReducedMotion();
  const timerRef = useRef<NodeJS.Timeout | null>(null);

  useEffect(() => {
    if (isHovered || shouldReduceMotion) return;

    const tick = () => {
      // Don't cycle if document is backgrounded
      if (typeof document !== "undefined" && document.hidden) return;
      setIndex((prev) => (prev + 1) % ROTATING_PHRASES.length);
    };

    timerRef.current = setInterval(tick, 3000);

    return () => {
      if (timerRef.current) clearInterval(timerRef.current);
    };
  }, [isHovered, shouldReduceMotion]);

  const currentPhrase = ROTATING_PHRASES[index];

  const variants = shouldReduceMotion
    ? {
        enter: { opacity: 0 },
        center: { opacity: 1, transition: { duration: 0.3 } },
        exit: { opacity: 0, transition: { duration: 0.2 } },
      }
    : {
        enter: {
          y: "85%",
          opacity: 0,
          filter: "blur(4px)",
        },
        center: {
          y: "0%",
          opacity: 1,
          filter: "blur(0px)",
          transition: {
            y: { duration: 0.45, ease: [0.16, 1, 0.3, 1] },
            opacity: { duration: 0.35, ease: "easeOut" },
            filter: { duration: 0.35, ease: "easeOut" },
          },
        },
        exit: {
          y: "-85%",
          opacity: 0,
          filter: "blur(4px)",
          transition: {
            y: { duration: 0.28, ease: [0.32, 0, 0.67, 0] },
            opacity: { duration: 0.22, ease: "easeIn" },
            filter: { duration: 0.22, ease: "easeIn" },
          },
        },
      };

  return (
    <>
      {/* Screen reader full semantic description */}
      <span className="sr-only">
        your calls, job interviews, freelance client calls, sales calls, and pitches.
      </span>

      {/* Visual dynamic rotating title container */}
      <span
        aria-hidden="true"
        onMouseEnter={() => setIsHovered(true)}
        onMouseLeave={() => setIsHovered(false)}
        className="relative inline-grid max-w-full items-baseline overflow-hidden pb-1 align-baseline select-none"
      >
        {/* Measure every phrase in the same grid cell to reserve the widest one. */}
        {ROTATING_PHRASES.map((phrase) => (
          <span key={phrase} className="invisible col-start-1 row-start-1 whitespace-nowrap">{phrase}</span>
        ))}
        {/* Secondary motion layer: subtle luminous halo accent */}
        <span
          className="pointer-events-none absolute -inset-x-3 -inset-y-1 -z-10 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,119,34,0.18),transparent_72%)] blur-md"
        />

        <AnimatePresence mode="wait" initial={false}>
          <motion.span
            key={currentPhrase}
            variants={variants}
            initial="enter"
            animate="center"
            exit="exit"
            className="text-gradient-brand col-start-1 row-start-1 inline-block whitespace-nowrap will-change-[transform,opacity,filter]"
          >
            {currentPhrase}
          </motion.span>
        </AnimatePresence>
      </span>
    </>
  );
}
