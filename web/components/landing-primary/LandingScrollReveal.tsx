"use client";

import { useEffect, useRef } from "react";

export function LandingScrollReveal({ children }: { children: React.ReactNode }) {
  const containerRef = useRef<HTMLDivElement>(null);
  useEffect(() => {
    let cancelled = false;
    let cleanup: (() => void) | undefined;
    let started = false;
    const pointer = window.matchMedia("(hover: hover) and (pointer: fine)");
    const motion = window.matchMedia("(prefers-reduced-motion: no-preference)");
    const prepare = () => {
      if (started || !motion.matches || (!pointer.matches && window.scrollY === 0)) return;
      started = true;
      // Touch devices use native scrolling. Load scroll effects when scrolling
      // begins; the authored hero and every section are already readable.
      void document.fonts.ready.then(() => import("./landing-scroll-effects"))
        .then(({ initializeLandingScroll }) => {
          if (!cancelled && containerRef.current) cleanup = initializeLandingScroll(containerRef.current);
        }, () => {});
    };
    prepare();
    window.addEventListener("scroll", prepare, { passive: true });
    motion.addEventListener("change", prepare);
    return () => {
      cancelled = true;
      window.removeEventListener("scroll", prepare);
      motion.removeEventListener("change", prepare);
      cleanup?.();
    };
  }, []);
  return <div ref={containerRef} className="relative w-full">{children}</div>;
}
