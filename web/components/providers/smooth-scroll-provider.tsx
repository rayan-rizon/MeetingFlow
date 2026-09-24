"use client";

import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useRef,
  type ReactNode,
} from "react";
import { usePathname } from "next/navigation";
import Lenis, { type ScrollToOptions } from "lenis";
import gsap from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";
import "lenis/dist/lenis.css";

// Register ScrollTrigger immediately on client
if (typeof window !== "undefined") {
  gsap.registerPlugin(ScrollTrigger);
}

export interface SmoothScrollContextValue {
  getLenis: () => Lenis | null;
  scrollTo: (
    target: number | string | HTMLElement,
    options?: ScrollToOptions
  ) => void;
  stop: () => void;
  start: () => void;
  refresh: () => void;
}

const SmoothScrollContext = createContext<SmoothScrollContextValue>({
  getLenis: () => null,
  scrollTo: () => {},
  stop: () => {},
  start: () => {},
  refresh: () => {},
});

export function useSmoothScroll() {
  return useContext(SmoothScrollContext);
}

interface SmoothScrollProviderProps {
  children: ReactNode;
}

export function SmoothScrollProvider({ children }: SmoothScrollProviderProps) {
  const pathname = usePathname();
  const lenisRef = useRef<Lenis | null>(null);

  // Initialize Lenis and bind to GSAP ScrollTrigger
  useEffect(() => {
    if (typeof window === "undefined") return;

    // Register plugin once
    gsap.registerPlugin(ScrollTrigger);

    const prefersReducedMotion = window.matchMedia(
      "(prefers-reduced-motion: reduce)"
    ).matches;

    const lenis = new Lenis({
      duration: prefersReducedMotion ? 0 : 1.2,
      easing: (t) => Math.min(1, 1.001 - Math.pow(2, -10 * t)),
      orientation: "vertical",
      gestureOrientation: "vertical",
      smoothWheel: !prefersReducedMotion,
      wheelMultiplier: 1.0,
      touchMultiplier: 1.5,
      autoResize: true,
      autoToggle: true,
      respectReducedMotion: true,
    });

    lenisRef.current = lenis;

    // Synchronize Lenis scroll position with GSAP ScrollTrigger
    lenis.on("scroll", ScrollTrigger.update);

    // Bind GSAP ticker to Lenis requestAnimationFrame
    const updateTicker = (time: number) => {
      lenis.raf(time * 1000);
    };

    gsap.ticker.add(updateTicker);
    gsap.ticker.lagSmoothing(0);

    // Global in-page smooth anchor handler
    const handleAnchorClick = (e: MouseEvent) => {
      const anchor = (e.target as HTMLElement)?.closest("a");
      if (!anchor) return;

      const href = anchor.getAttribute("href");
      if (!href) return;

      const currentPath = window.location.pathname;
      const isHome = currentPath === "/" || currentPath === "";

      // 1. Hash links: "#..." or "/#..."
      const isHash = href.startsWith("#");
      const isRootHash = href.startsWith("/#");

      if (isHash || (isRootHash && isHome)) {
        const hash = isHash ? href : href.slice(1);
        if (hash === "#" || hash === "") return;

        const targetElement = document.querySelector(hash) as HTMLElement | null;
        if (targetElement) {
          e.preventDefault();
          lenis.scrollTo(targetElement, {
            offset: -80,
            duration: prefersReducedMotion ? 0 : 1.2,
          });
          window.history.pushState(null, "", hash);
        }
        return;
      }

      // 2. Home link: "/" or "/#" when already on home page
      if ((href === "/" || href === "/#") && isHome) {
        e.preventDefault();
        lenis.scrollTo(0, {
          offset: 0,
          duration: prefersReducedMotion ? 0 : 1.2,
        });
        if (window.location.hash) {
          window.history.pushState(null, "", "/");
        }
      }
    };

    document.addEventListener("click", handleAnchorClick);

    // Handle browser hash changes
    const handleHashChange = () => {
      if (window.location.hash) {
        const targetElement = document.querySelector(
          window.location.hash
        ) as HTMLElement | null;
        if (targetElement && lenisRef.current) {
          lenisRef.current.scrollTo(targetElement, {
            offset: -80,
            duration: prefersReducedMotion ? 0 : 1.2,
          });
        }
      }
    };
    window.addEventListener("hashchange", handleHashChange);

    // Fallback ScrollTrigger reveals for browsers lacking native CSS animation-timeline
    const cleanupTriggers: ScrollTrigger[] = [];
    if (
      typeof CSS !== "undefined" &&
      !CSS.supports("animation-timeline: view()") &&
      !prefersReducedMotion
    ) {
      const enterElements = gsap.utils.toArray<HTMLElement>(
        ".mf-enter, .mf-enter-soft"
      );
      enterElements.forEach((el) => {
        gsap.set(el, { opacity: 0, y: 24 });
        const trigger = ScrollTrigger.create({
          trigger: el,
          start: "top 88%",
          once: true,
          onEnter: () => {
            gsap.to(el, {
              opacity: 1,
              y: 0,
              duration: 0.7,
              ease: "power3.out",
            });
          },
        });
        cleanupTriggers.push(trigger);
      });

      const cascadeContainers =
        gsap.utils.toArray<HTMLElement>(".mf-cascade");
      cascadeContainers.forEach((container) => {
        const items = Array.from(container.children) as HTMLElement[];
        gsap.set(items, { opacity: 0, y: 24 });
        const trigger = ScrollTrigger.create({
          trigger: container,
          start: "top 85%",
          once: true,
          onEnter: () => {
            gsap.to(items, {
              opacity: 1,
              y: 0,
              duration: 0.7,
              stagger: 0.08,
              ease: "power3.out",
            });
          },
        });
        cleanupTriggers.push(trigger);
      });
    }

    // Refresh ScrollTrigger after initial mount and layout calculations
    const refreshTimer = setTimeout(() => {
      ScrollTrigger.refresh();
    }, 200);

    return () => {
      clearTimeout(refreshTimer);
      document.removeEventListener("click", handleAnchorClick);
      window.removeEventListener("hashchange", handleHashChange);
      gsap.ticker.remove(updateTicker);
      cleanupTriggers.forEach((t) => t.kill());
      lenis.destroy();
      lenisRef.current = null;
    };
  }, []);

  // Handle route changes and initial hash navigation
  useEffect(() => {
    if (lenisRef.current && !window.location.hash) {
      lenisRef.current.scrollTo(0, { immediate: true });
    }

    const timer = setTimeout(() => {
      if (lenisRef.current) {
        lenisRef.current.resize();
      }
      ScrollTrigger.refresh();

      if (window.location.hash) {
        const el = document.querySelector(
          window.location.hash
        ) as HTMLElement | null;
        if (el && lenisRef.current) {
          lenisRef.current.scrollTo(el, { offset: -80, duration: 1.0 });
        }
      }
    }, 100);

    return () => clearTimeout(timer);
  }, [pathname]);

  const scrollTo = useCallback(
    (target: number | string | HTMLElement, options?: ScrollToOptions) => {
      if (lenisRef.current) {
        lenisRef.current.scrollTo(target, options);
      }
    },
    []
  );

  const stop = useCallback(() => {
    if (lenisRef.current) {
      lenisRef.current.stop();
    }
  }, []);

  const start = useCallback(() => {
    if (lenisRef.current) {
      lenisRef.current.start();
    }
  }, []);

  const refresh = useCallback(() => {
    if (lenisRef.current) {
      lenisRef.current.resize();
    }
    ScrollTrigger.refresh();
  }, []);

  const getLenis = useCallback(() => lenisRef.current, []);

  const contextValue: SmoothScrollContextValue = {
    getLenis,
    scrollTo,
    stop,
    start,
    refresh,
  };

  return (
    <SmoothScrollContext.Provider value={contextValue}>
      {children}
    </SmoothScrollContext.Provider>
  );
}
