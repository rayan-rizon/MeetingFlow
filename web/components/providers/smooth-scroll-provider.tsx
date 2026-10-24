"use client";

import { createContext, useCallback, useContext, useEffect, useRef, type ReactNode } from "react";
import { usePathname } from "next/navigation";
import type Lenis from "lenis";
import type { ScrollToOptions } from "lenis";
import "lenis/dist/lenis.css";

export interface SmoothScrollContextValue {
  getLenis: () => Lenis | null;
  scrollTo: (target: number | string | HTMLElement, options?: ScrollToOptions) => void;
  stop: () => void;
  start: () => void;
  refresh: () => void;
}

/** Lenis's own curve, so native and Lenis-driven jumps feel the same. */
const easeOutExpo = (t: number) => Math.min(1, 1.001 - Math.pow(2, -10 * t));
let cancelNativeScroll: (() => void) | null = null;

/**
 * Smooth scroll for touch devices, and for desktop before Lenis has loaded.
 *
 * Not `window.scrollTo({ behavior: "smooth" })`: any programmatic scroll
 * cancels that, and ScrollTrigger.refresh() does one (jump to 0, measure,
 * restore). The landing page's effects load and refresh as sections come into
 * range, which is exactly during an anchor jump, so the jump stopped partway.
 * Driving it per frame, and re-reading the target each frame, survives both
 * the refresh and any layout shift. Any user input hands control back.
 */
function nativeScrollTo(target: number | string | HTMLElement, options?: ScrollToOptions) {
  const element = typeof target === "string" ? document.querySelector<HTMLElement>(target) : target;
  if (element === null) return;
  const resolve = () => {
    // Match Lenis, which honours the CSS anchor offsets (scroll-margin-top on
    // the section, scroll-padding-top on the root) that clear the fixed header.
    const top = typeof element === "number" ? element : element.getBoundingClientRect().top + window.scrollY
      - (parseFloat(getComputedStyle(element).scrollMarginTop) || 0)
      - (parseFloat(getComputedStyle(document.documentElement).scrollPaddingTop) || 0);
    const max = document.documentElement.scrollHeight - window.innerHeight;
    return Math.max(0, Math.min(max, top + (options?.offset ?? 0)));
  };
  // `instant` overrides the root's CSS `scroll-behavior: smooth`.
  const jump = (top: number) => window.scrollTo({ top, behavior: "instant" });

  cancelNativeScroll?.();
  if (options?.immediate || window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
    jump(resolve());
    return;
  }

  const from = window.scrollY;
  const duration = (options?.duration ?? 1.2) * 1000;
  const startedAt = performance.now();
  let frame = 0;
  const inputs = ["wheel", "touchstart", "keydown"] as const;
  const cancel = () => {
    window.cancelAnimationFrame(frame);
    inputs.forEach((type) => window.removeEventListener(type, cancel));
    if (cancelNativeScroll === cancel) cancelNativeScroll = null;
  };
  const step = (now: number) => {
    const progress = Math.min(1, (now - startedAt) / duration);
    jump(from + (resolve() - from) * easeOutExpo(progress));
    if (progress < 1) frame = window.requestAnimationFrame(step);
    else cancel();
  };
  inputs.forEach((type) => window.addEventListener(type, cancel, { passive: true }));
  cancelNativeScroll = cancel;
  frame = window.requestAnimationFrame(step);
}

/**
 * The element a URL fragment points at, or null.
 *
 * Not `querySelector(hash)`: a fragment is an id, not a selector. Auth
 * providers also hand errors back in it (`#error=server_error&error_code=...`),
 * which is not a valid selector and made every one of those landings throw a
 * SyntaxError out of the timers below.
 */
function elementForHash(hash: string): HTMLElement | null {
  const id = hash.startsWith("#") ? hash.slice(1) : hash;
  if (!id) return null;
  try {
    return document.getElementById(decodeURIComponent(id));
  } catch {
    // Malformed percent-encoding: the raw fragment is still a legal id.
    return document.getElementById(id);
  }
}

const SmoothScrollContext = createContext<SmoothScrollContextValue>({
  getLenis: () => null, scrollTo: nativeScrollTo, stop: () => {}, start: () => {}, refresh: () => {},
});
export function useSmoothScroll() { return useContext(SmoothScrollContext); }

export function SmoothScrollProvider({ children }: { children: ReactNode }) {
  const pathname = usePathname();
  const lenisRef = useRef<Lenis | null>(null);
  const refreshRef = useRef<() => void>(() => {});
  const previousPath = useRef(pathname);
  const lockedOverflow = useRef<string | null>(null);

  useEffect(() => {
    let cancelled = false;
    let cleanup: (() => void) | undefined;
    // Touch scrolling is already native. Desktop wheel smoothing is an
    // enhancement loaded after typography, with native navigation ready now.
    if (!window.matchMedia("(hover: hover) and (pointer: fine)").matches) return;
    void document.fonts.ready.then(() => Promise.all([
      import("lenis"), import("gsap"), import("gsap/ScrollTrigger"),
    ])).then(([{ default: Lenis }, { default: gsap }, { ScrollTrigger }]) => {
      if (cancelled) return;
      gsap.registerPlugin(ScrollTrigger);
      const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
      const lenis = new Lenis({
        duration: reduced ? 0 : 1.2, easing: (t) => Math.min(1, 1.001 - Math.pow(2, -10 * t)),
        orientation: "vertical", gestureOrientation: "vertical", smoothWheel: !reduced,
        wheelMultiplier: 1, touchMultiplier: 1.5, autoResize: true, autoToggle: true, respectReducedMotion: true,
      });
      lenisRef.current = lenis;
      if (lockedOverflow.current !== null) lenis.stop();
      lenis.on("scroll", ScrollTrigger.update);
      const tick = (time: number) => lenis.raf(time * 1000);
      gsap.ticker.add(tick);
      gsap.ticker.lagSmoothing(0);
      refreshRef.current = () => { lenis.resize(); ScrollTrigger.refresh(); };
      refreshRef.current();
      cleanup = () => {
        gsap.ticker.remove(tick);
        lenis.destroy();
        lenisRef.current = null;
        refreshRef.current = () => {};
      };
    }, () => {});
    return () => { cancelled = true; cleanup?.(); };
  }, []);

  const scrollTo = useCallback((target: number | string | HTMLElement, options?: ScrollToOptions) => {
    if (lenisRef.current) lenisRef.current.scrollTo(target, options);
    else nativeScrollTo(target, options);
  }, []);

  useEffect(() => {
    // Capture phase, so this runs before next/link's own click handler. A
    // <Link href="#x"> otherwise calls preventDefault and routes the hash
    // itself, which scrolls only when the hash changes: once the URL already
    // ends in #x, every later click on that link silently did nothing.
    const onAnchor = (event: MouseEvent) => {
      const anchor = (event.target as Element)?.closest("a");
      const href = anchor?.getAttribute("href");
      if (!href || event.defaultPrevented || event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
      const home = window.location.pathname === "/";
      const hash = href.startsWith("#") ? href : home && href.startsWith("/#") ? href.slice(1) : null;
      if (hash && hash !== "#") {
        const target = elementForHash(hash);
        if (!target) return;
        event.preventDefault();
        scrollTo(target, { duration: 1.2 });
        if (window.location.hash !== hash) window.history.pushState(null, "", hash);
      } else if (home && (href === "/" || href === "/#")) {
        event.preventDefault(); scrollTo(0); window.history.pushState(null, "", "/");
      }
    };
    const onHash = () => {
      const target = elementForHash(window.location.hash);
      if (target) scrollTo(target, { duration: 1.2 });
    };
    document.addEventListener("click", onAnchor, true);
    window.addEventListener("hashchange", onHash);
    return () => { document.removeEventListener("click", onAnchor, true); window.removeEventListener("hashchange", onHash); };
  }, [scrollTo]);

  useEffect(() => {
    if (previousPath.current !== pathname && !window.location.hash) scrollTo(0, { immediate: true });
    previousPath.current = pathname;
    const timer = window.setTimeout(() => {
      refreshRef.current();
      const target = elementForHash(window.location.hash);
      if (target) scrollTo(target, { duration: 1 });
    }, 100);
    return () => window.clearTimeout(timer);
  }, [pathname, scrollTo]);

  const stop = useCallback(() => {
    if (lockedOverflow.current === null) lockedOverflow.current = document.documentElement.style.overflow;
    document.documentElement.style.overflow = "hidden";
    lenisRef.current?.stop();
  }, []);
  const start = useCallback(() => {
    if (lockedOverflow.current !== null) {
      document.documentElement.style.overflow = lockedOverflow.current;
      lockedOverflow.current = null;
    }
    lenisRef.current?.start();
  }, []);
  useEffect(() => () => {
    if (lockedOverflow.current !== null) document.documentElement.style.overflow = lockedOverflow.current;
  }, []);
  const refresh = useCallback(() => refreshRef.current(), []);
  const getLenis = useCallback(() => lenisRef.current, []);

  return <SmoothScrollContext.Provider value={{ getLenis, scrollTo, stop, start, refresh }}>{children}</SmoothScrollContext.Provider>;
}
