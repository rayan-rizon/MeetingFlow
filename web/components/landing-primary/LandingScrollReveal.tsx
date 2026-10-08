"use client";

import { useEffect, useRef } from "react";
import gsap from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";
import { SplitText } from "gsap/SplitText";
import { useGSAP } from "@gsap/react";

if (typeof window !== "undefined") {
  // Deliberately no `limitCallbacks`: it suppresses onEnter when a scroll
  // jumps clean past a trigger (anchor links, flings, restored scroll), which
  // leaves every skipped reveal stuck at opacity 0.
  gsap.registerPlugin(ScrollTrigger, SplitText, useGSAP);
}

const EASE_OUT = "expo.out";

/**
 * Entrances play once but never use ScrollTrigger's `once: true`.
 *
 * `once` kills the trigger the moment it fires. When triggers are being built
 * while the page is already scrolled down (reload mid-page, a breakpoint
 * flip re-running matchMedia, hot reload), ScrollTrigger.refresh() loops over
 * its trigger list and force-refreshes the timeline-based ones that have not
 * measured yet; a `once` trigger that is already passed fires there, removes
 * itself from the list mid-loop, and the next index reads `undefined.end`.
 * "Play on enter, do nothing after" gives the same result without the trigger
 * ever deleting itself.
 */
const PLAY_ONCE = { toggleActions: "play none none none" } as const;

/**
 * Orchestrates every scroll-linked motion on the marketing pages (the
 * landing page and /download), keyed off data attributes and `.mf-*` hooks.
 *
 * Everything lives inside `gsap.matchMedia`, so the reduced-motion story is
 * structural rather than a cleanup pass: under `prefers-reduced-motion` the
 * hiding branches never run, nothing is ever set to opacity 0, and the page
 * renders exactly as authored. When the query flips at runtime, matchMedia
 * reverts every tween, ScrollTrigger and SplitText it created.
 *
 * Two kinds of motion:
 * - Entrances (play once, see PLAY_ONCE) — section headings arrive word by word from
 *   behind a mask, cards cascade in with a little depth. These play once and
 *   clear their transforms so the compositor can drop the layers.
 * - Scrubs — tied to the scrollbar for the life of the page: the hero copy
 *   lifting away while the app window tilts flat,
 *   watermark drift, the closing card growing into place, and the logo
 *   marquee, which speeds up and reverses with scroll velocity.
 *
 * Only transforms and opacity are animated.
 */
export function LandingScrollReveal({ children }: { children: React.ReactNode }) {
  const containerRef = useRef<HTMLDivElement>(null);

  useGSAP(
    () => {
      const container = containerRef.current;
      if (!container) return;

      const q = gsap.utils.selector(container);
      const mm = gsap.matchMedia();

      mm.add(
        {
          motion: "(prefers-reduced-motion: no-preference)",
          finePointer: "(hover: hover) and (pointer: fine)",
          wide: "(min-width: 1024px)",
        },
        (context) => {
          const { motion, finePointer, wide } = context.conditions as {
            motion: boolean;
            finePointer: boolean;
            wide: boolean;
          };
          if (!motion) return;

          revealSectionHeaders(container);
          revealSoftLines(container);
          scrubHero(container);
          loopMarquee(container);
          driftWatermarks(q);
          revealCards(container);
          drawStepsRail(container, wide);
          revealStealth(container);
          revealComparison(container);
          revealClosingCta(container);
          // Listeners are not GSAP objects, so matchMedia needs the cleanup.
          return finePointer ? magnetize(q) : undefined;
        },
      );

      ScrollTrigger.refresh();
      return () => mm.revert();
    },
    { scope: containerRef },
  );

  // Recalculate trigger positions once glyphs and images have settled.
  useEffect(() => {
    let cancelled = false;
    document.fonts?.ready.then(() => {
      if (!cancelled) ScrollTrigger.refresh();
    });
    const onLoad = () => ScrollTrigger.refresh();
    window.addEventListener("load", onLoad);
    const safety = window.setTimeout(onLoad, 400);
    return () => {
      cancelled = true;
      window.clearTimeout(safety);
      window.removeEventListener("load", onLoad);
    };
  }, []);

  return (
    <div ref={containerRef} className="relative w-full">
      {children}
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Entrances
   ──────────────────────────────────────────────────────────────────────────── */

/** Badge pops, heading rises word by word from behind a mask, copy follows. */
function revealSectionHeaders(container: HTMLElement) {
  container.querySelectorAll<HTMLElement>("section").forEach((section) => {
    const header = section.querySelector<HTMLElement>(".mf-enter");
    if (!header?.querySelector("h2")) return;

    const badge = header.querySelector<HTMLElement>("span.inline-flex");
    const heading = header.querySelector<HTMLElement>("h2");
    const rest = Array.from(
      header.querySelectorAll<HTMLElement>(":scope p, :scope a"),
    );

    const tl = gsap.timeline({
      scrollTrigger: { trigger: header, start: "top 85%", ...PLAY_ONCE },
    });

    if (badge) {
      tl.from(badge, {
        autoAlpha: 0,
        y: 14,
        scale: 0.85,
        duration: 0.7,
        ease: "back.out(2)",
        clearProps: "transform",
      });
    }

    if (heading) {
      // Gradient spans keep their fill per word via .mf-word in globals.css.
      // The split is reverted when the line lands so the heading is plain
      // DOM again for selection, find-in-page and screen readers.
      const split = SplitText.create(heading, {
        type: "words",
        mask: "words",
        wordsClass: "mf-word",
      });
      tl.from(
        split.words,
        {
          yPercent: 115,
          rotate: 4,
          duration: 1.05,
          stagger: 0.045,
          ease: EASE_OUT,
          onComplete: () => split.revert(),
        },
        badge ? "-=0.45" : 0,
      );
    }

    if (rest.length) {
      tl.from(
        rest,
        {
          autoAlpha: 0,
          y: 22,
          duration: 0.9,
          stagger: 0.08,
          ease: EASE_OUT,
          clearProps: "transform",
        },
        "-=0.75",
      );
    }
  });
}

function revealSoftLines(container: HTMLElement) {
  gsap.utils.toArray<HTMLElement>(".mf-enter-soft", container).forEach((el) => {
    gsap.from(el, {
      autoAlpha: 0,
      y: 16,
      duration: 0.8,
      ease: EASE_OUT,
      clearProps: "transform",
      scrollTrigger: { trigger: el, start: "top 92%", ...PLAY_ONCE },
    });
  });
}

/** Cards rise with a slight backward tilt, batched so a row arrives together. */
function revealCards(container: HTMLElement) {
  const groups: Array<{ selector: string; max?: number }> = [
    { selector: "#why article", max: 3 },
    { selector: "#how-it-works article", max: 4 },
    { selector: "#features .mf-cascade > article", max: 3 },
    { selector: "#compare article", max: 2 },
    { selector: "#faq details", max: 4 },
    // Generic hook for pages beyond the landing page.
    { selector: "[data-cascade] > *", max: 4 },
  ];

  groups.forEach(({ selector, max }) => {
    const cards = gsap.utils.toArray<HTMLElement>(selector, container);
    if (!cards.length) return;

    gsap.set(cards, {
      autoAlpha: 0,
      y: 56,
      rotateX: -10,
      transformPerspective: 1000,
      transformOrigin: "50% 0%",
    });

    // The batch triggers stay alive (see PLAY_ONCE), so onEnter fires again on
    // every re-entry; only animate cards that have not arrived yet.
    const arrived = new WeakSet<Element>();
    ScrollTrigger.batch(cards, {
      start: "top 90%",
      interval: 0.08,
      batchMax: max,
      onEnter: (entered) => {
        const batch = entered.filter((card) => !arrived.has(card));
        if (!batch.length) return;
        batch.forEach((card) => arrived.add(card));
        gsap.to(batch, {
          autoAlpha: 1,
          y: 0,
          rotateX: 0,
          duration: 1.1,
          stagger: 0.09,
          ease: EASE_OUT,
          overwrite: true,
          clearProps: "transform",
        });
      },
    });
  });
}

/**
 * How it works: the rail between the step markers draws itself with the
 * scroll, and each marker lights as the line reaches it. Horizontal at lg,
 * vertical below, matching the layout.
 */
function drawStepsRail(container: HTMLElement, wide: boolean) {
  const steps = container.querySelector<HTMLElement>("[data-steps]");
  if (!steps) return;

  const fill = steps.querySelector<HTMLElement>(`[data-rail-fill="${wide ? "x" : "y"}"]`);
  const nodes = gsap.utils.toArray<HTMLElement>("[data-step-node]", steps);
  if (!fill || !nodes.length) return;

  const axis = wide ? "scaleX" : "scaleY";
  const tl = gsap.timeline({
    scrollTrigger: {
      trigger: steps,
      start: "top 72%",
      end: wide ? "bottom 78%" : "bottom 62%",
      scrub: 0.6,
    },
  });

  tl.fromTo(fill, { [axis]: 0 }, { [axis]: 1, ease: "none", duration: nodes.length - 1 }, 0);
  nodes.forEach((node, i) => {
    tl.fromTo(
      node,
      { autoAlpha: 0, scale: 0.3 },
      { autoAlpha: 1, scale: 1, duration: 0.3, ease: "back.out(3)" },
      Math.max(0, i - 0.15),
    );
  });
}

/** The two monitors swing in from either side, then the medallion lands. */
function revealStealth(container: HTMLElement) {
  const cascade = container.querySelector("#stealth .mf-cascade");
  const left = container.querySelector<HTMLElement>("#stealth figure:first-of-type");
  const right = container.querySelector<HTMLElement>("#stealth figure:last-of-type");
  const medallion = container.querySelector<HTMLElement>("#stealth .mf-cascade > div");
  if (!cascade || !left || !right) return;

  const tl = gsap.timeline({
    defaults: { duration: 1.2, ease: EASE_OUT, clearProps: "transform" },
    scrollTrigger: { trigger: cascade, start: "top 80%", ...PLAY_ONCE },
  });

  tl.from(left, { autoAlpha: 0, x: -90, rotateY: 14, transformPerspective: 1200 })
    .from(right, { autoAlpha: 0, x: 90, rotateY: -14, transformPerspective: 1200 }, "<");

  if (medallion) {
    tl.from(
      medallion,
      { autoAlpha: 0, scale: 0.5, rotate: -30, duration: 0.9, ease: "back.out(1.8)" },
      "-=0.7",
    );
  }
}

function revealComparison(container: HTMLElement) {
  const table = container.querySelector<HTMLElement>("#compare [data-compare-table]");
  const footer = container.querySelector<HTMLElement>("#compare [data-compare-footer]");

  if (table) {
    const rows = table.querySelectorAll<HTMLElement>("tbody tr");
    const tl = gsap.timeline({
      scrollTrigger: { trigger: table, start: "top 84%", ...PLAY_ONCE },
    });
    tl.from(table, {
      autoAlpha: 0,
      y: 60,
      scale: 0.96,
      duration: 1.1,
      ease: EASE_OUT,
      clearProps: "transform",
    });
    if (rows.length) {
      tl.from(
        rows,
        { autoAlpha: 0, x: -18, duration: 0.6, stagger: 0.05, ease: "power3.out", clearProps: "transform" },
        "-=0.7",
      );
    }
  }

  if (footer) {
    gsap.from(footer, {
      autoAlpha: 0,
      y: 18,
      duration: 0.8,
      ease: EASE_OUT,
      clearProps: "transform",
      scrollTrigger: { trigger: footer, start: "top 92%", ...PLAY_ONCE },
    });
  }
}

/** The closing card grows into place with the scroll, then its contents land. */
function revealClosingCta(container: HTMLElement) {
  const card = container.querySelector<HTMLElement>("[data-cta-card]");
  if (!card) return;

  gsap.fromTo(
    card,
    { scale: 0.88, y: 70, autoAlpha: 0.3 },
    {
      scale: 1,
      y: 0,
      autoAlpha: 1,
      ease: "none",
      scrollTrigger: {
        trigger: card,
        start: "top bottom",
        end: "top 45%",
        scrub: 0.6,
      },
    },
  );

  const icon = card.querySelector<HTMLElement>("[data-cta-icon]");
  const items = card.querySelectorAll<HTMLElement>("[data-cta-item]");
  const tl = gsap.timeline({
    scrollTrigger: { trigger: card, start: "top 70%", ...PLAY_ONCE },
  });
  if (icon) {
    tl.from(icon, {
      autoAlpha: 0,
      scale: 0.4,
      rotate: -25,
      y: 20,
      duration: 1,
      ease: "back.out(1.7)",
      clearProps: "transform",
    });
  }
  if (items.length) {
    tl.from(
      items,
      { autoAlpha: 0, y: 24, duration: 0.9, stagger: 0.08, ease: EASE_OUT, clearProps: "transform" },
      icon ? "-=0.6" : 0,
    );
  }
}

/* ────────────────────────────────────────────────────────────────────────────
   Scrubs
   ──────────────────────────────────────────────────────────────────────────── */

/**
 * The hero copy lifts and fades as the page scrolls, while the app window
 * below starts tilted back in 3D and lays flat as it reaches the reader.
 */
function scrubHero(container: HTMLElement) {
  const hero = container.querySelector<HTMLElement>("[data-hero]");
  if (!hero) return;

  const copy = hero.querySelector<HTMLElement>("[data-hero-copy]");
  const tilt = hero.querySelector<HTMLElement>("[data-hero-tilt]");
  const glow = hero.querySelector<HTMLElement>("[data-hero-glow]");

  if (copy) {
    gsap.to(copy, {
      y: -90,
      autoAlpha: 0,
      ease: "none",
      scrollTrigger: {
        trigger: hero,
        start: "top top",
        end: "45% top",
        scrub: true,
      },
    });
  }

  if (glow) {
    gsap.to(glow, {
      yPercent: 40,
      scale: 1.25,
      ease: "none",
      scrollTrigger: { trigger: hero, start: "top top", end: "bottom top", scrub: true },
    });
  }

  if (tilt) {
    gsap.fromTo(
      tilt,
      { rotateX: 22, scale: 0.9, y: 30, transformOrigin: "50% 0%" },
      {
        rotateX: 0,
        scale: 1,
        y: 0,
        ease: "none",
        scrollTrigger: {
          trigger: tilt,
          start: "top 98%",
          end: "top 18%",
          scrub: 0.5,
        },
      },
    );
  }
}

/**
 * The platform rail runs as a GSAP loop rather than a CSS animation so its
 * speed can follow the scroll: a fling speeds it up, scrolling back up
 * reverses it, and it eases back to cruising speed when the page settles.
 */
function loopMarquee(container: HTMLElement) {
  const track = container.querySelector<HTMLElement>("[data-marquee]");
  if (!track) return;

  const copies = Number(track.dataset.marqueeCopies ?? 3);
  const loop = gsap.to(track, {
    xPercent: -100 / copies,
    duration: 32,
    ease: "none",
    repeat: -1,
  });

  let direction = 1;
  ScrollTrigger.create({
    trigger: track,
    start: "top bottom",
    end: "bottom top",
    onUpdate: (self) => {
      direction = self.direction;
      const boost = Math.min(Math.abs(self.getVelocity()) / 220, 6);
      gsap
        .timeline({ overwrite: true })
        .to(loop, { timeScale: direction * (1 + boost), duration: 0.25, ease: "power2.out" })
        .to(loop, { timeScale: direction, duration: 1.4, ease: "power2.inOut" });
    },
  });
}

/** Oversized watermark words slide sideways across their section. */
function driftWatermarks(q: (selector: string) => Element[]) {
  q("[data-drift]").forEach((el) => {
    const section = el.closest("section") ?? el;
    gsap.fromTo(
      el,
      { xPercent: -8 },
      {
        xPercent: 8,
        ease: "none",
        scrollTrigger: { trigger: section, start: "top bottom", end: "bottom top", scrub: true },
      },
    );
  });
}

/** Primary buttons lean toward the cursor. Returns the listener cleanup. */
function magnetize(q: (selector: string) => Element[]) {
  const cleanups = q("[data-magnetic]").map((node) => {
    const el = node as HTMLElement;
    const xTo = gsap.quickTo(el, "x", { duration: 0.5, ease: "power3.out" });
    const yTo = gsap.quickTo(el, "y", { duration: 0.5, ease: "power3.out" });

    const onMove = (event: PointerEvent) => {
      const rect = el.getBoundingClientRect();
      xTo((event.clientX - (rect.left + rect.width / 2)) * 0.22);
      yTo((event.clientY - (rect.top + rect.height / 2)) * 0.32);
    };
    const onLeave = () => {
      xTo(0);
      yTo(0);
    };

    el.addEventListener("pointermove", onMove);
    el.addEventListener("pointerleave", onLeave);
    return () => {
      el.removeEventListener("pointermove", onMove);
      el.removeEventListener("pointerleave", onLeave);
    };
  });
  return () => cleanups.forEach((cleanup) => cleanup());
}
