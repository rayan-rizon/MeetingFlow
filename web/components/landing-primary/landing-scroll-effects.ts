import gsap from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";
import type { SplitText as SplitTextType } from "gsap/SplitText";

gsap.registerPlugin(ScrollTrigger);
const EASE_OUT = "expo.out";
// Keep triggers alive after entering: deletion during refresh can skip siblings
// after anchor jumps or breakpoint changes.
const PLAY_ONCE = { toggleActions: "play none none none" } as const;

export function initializeLandingScroll(container: HTMLElement) {
  const scope = gsap.context(() => {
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

          // Keep the hero immediate. Prepare offscreen sections shortly before
          // they enter, avoiding SplitText/layout work during initial hydration.
          const cleanHero = scrubHero(container);
          let active = true;
          const observer = new IntersectionObserver((entries) => {
            const entering = entries.filter((entry) => entry.isIntersecting);
            if (!entering.length) return;
            entering.forEach(({ target }) => observer.unobserve(target));
            void import("gsap/SplitText").then(({ SplitText }) => {
              if (!active) return;
              gsap.registerPlugin(SplitText);
              context.add(() => {
                entering.forEach(({ target }) => {
                  const section = target as HTMLElement;
                  revealSectionHeaders(section, SplitText);
                  revealSoftLines(section);
                  loopMarquee(section);
                  driftWatermarks(gsap.utils.selector(section));
                  revealCards(section);
                  drawStepsRail(section, wide);
                  revealStealth(section);
                  revealComparison(section);
                  revealClosingCta(section);
                });
                ScrollTrigger.refresh();
              });
            }, () => { /* Keep server-rendered content visible if effects cannot load. */ });
          }, { rootMargin: "600px 0px" });
          container.querySelectorAll<HTMLElement>("section:not([data-hero])")
            .forEach((section) => observer.observe(section));
          const cleanMagnetic = finePointer ? magnetize(q) : undefined;
          return () => {
            active = false;
            observer.disconnect();
            cleanMagnetic?.();
            cleanHero?.();
          };
        },
      );

      ScrollTrigger.refresh();
      return () => mm.revert();
  }, container);
  return () => scope.revert();
}

/** Badge pops, heading rises word by word from behind a mask, copy follows. */
function revealSectionHeaders(container: HTMLElement, SplitText: typeof SplitTextType) {
  const sections = container.matches("section") ? [container] : Array.from(container.querySelectorAll<HTMLElement>("section"));
  sections.forEach((section) => {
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

  const original = copy ? { transform: copy.style.transform, opacity: copy.style.opacity, visibility: copy.style.visibility } : null;
  if (copy) {
    let moved = false;
    ScrollTrigger.create({
      trigger: hero, start: "top top", end: "45% top",
      onUpdate: ({ progress }) => {
        // Leave first-paint styles untouched until the visitor scrolls.
        if (!moved && progress === 0) return;
        moved = true;
        copy.style.transform = `translate3d(0, ${-90 * progress}px, 0)`;
        copy.style.opacity = String(1 - progress);
        copy.style.visibility = progress === 1 ? "hidden" : original!.visibility;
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
  return () => {
    if (copy && original) {
      copy.style.transform = original.transform;
      copy.style.opacity = original.opacity;
      copy.style.visibility = original.visibility;
    }
  };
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
