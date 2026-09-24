"use client";

import { useEffect, useRef } from "react";
import gsap from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";
import { useGSAP } from "@gsap/react";

if (typeof window !== "undefined") {
  gsap.registerPlugin(ScrollTrigger, useGSAP);
  // Throttle callback execution during rapid scroll flings for consistent 60-120fps
  ScrollTrigger.config({ limitCallbacks: true });
}

interface LandingScrollRevealProps {
  children: React.ReactNode;
}

/**
 * LandingScrollReveal orchestrates fluid, GPU-accelerated entrance animations
 * across every landing page section, title, and card using GSAP ScrollTrigger.
 *
 * Performance-engineered to /gsap-performance & /gsap-core standards:
 * 1. Batch Reads vs Writes: All DOM queries are executed first in a single batch pass,
 *    preventing layout thrashing.
 * 2. Pure Compositor Motion: Only transforms (y, x, scale) and autoAlpha are animated.
 *    Zero layout-triggering properties (width, height, top, margin) are modified.
 * 3. Minimal GPU Layer Footprint: Uses clearProps: "transform,will-change" on finish
 *    so the browser immediately tears down compositor layers once an element has arrived.
 * 4. Fast Scroll Protection: Configures fastScrollEnd so rapid fling-scrolling snaps
 *    passed sections directly to their final state without queuing CPU/GPU load.
 * 5. Font & Asset-Aware Refresh: Hooks document.fonts.ready and window.onload rather than
 *    arbitrary polling timeouts, recalculating trigger positions precisely when glyphs settle.
 * 6. Accessibility Compliant: Smoothly respects prefers-reduced-motion without breaking layout.
 */
export function LandingScrollReveal({ children }: LandingScrollRevealProps) {
  const containerRef = useRef<HTMLDivElement>(null);

  useGSAP(
    () => {
      const container = containerRef.current;
      if (!container) return;

      const prefersReducedMotion =
        typeof window !== "undefined" &&
        window.matchMedia("(prefers-reduced-motion: reduce)").matches;

      // ── PHASE 1: BATCH READS (Zero layout thrashing) ──────────────────────
      const sectionIds = [
        "#why",
        "#how-it-works",
        "#features",
        "#stealth",
        "#use-cases",
        "#compare",
        "#faq",
      ];

      const headerConfigs = sectionIds
        .map((id) => {
          const section = container.querySelector(id);
          if (!section) return null;

          const header = section.querySelector(".mf-enter") as HTMLElement | null;
          if (!header) return null;

          // Select the top-level semantic units: badge, h2, p, and link
          const badge = header.querySelector(
            "span.inline-flex, .mb-3, .mb-4"
          ) as HTMLElement | null;
          const h2 = header.querySelector("h2") as HTMLElement | null;
          const p = header.querySelector("p") as HTMLElement | null;
          const link = header.querySelector("a") as HTMLElement | null;

          const targets = [badge, h2, p, link].filter(Boolean) as HTMLElement[];
          return targets.length > 0 ? { header, targets } : null;
        })
        .filter(Boolean) as Array<{ header: HTMLElement; targets: HTMLElement[] }>;

      const logoBarText = container.querySelector(".mf-enter-soft") as HTMLElement | null;
      const logoBarRail = container.querySelector(".mask-rail") as HTMLElement | null;

      const whyCascade = container.querySelector("#why .mf-cascade");
      const whyCards = gsap.utils.toArray<HTMLElement>("#why article", container);

      const howCascade = container.querySelector("#how-it-works .mf-cascade");
      const stepCards = gsap.utils.toArray<HTMLElement>("#how-it-works article", container);

      const bentoCards = gsap.utils.toArray<HTMLElement>("#features article", container);

      const stealthCascade = container.querySelector("#stealth .mf-cascade");
      const leftDisplay = container.querySelector("#stealth figure:first-of-type") as HTMLElement | null;
      const rightDisplay = container.querySelector("#stealth figure:last-of-type") as HTMLElement | null;
      const centerMedallion = container.querySelector("#stealth .mf-cascade > div") as HTMLElement | null;

      const useCasesTabs = container.querySelector("#use-cases .overflow-x-auto") as HTMLElement | null;
      const useCasesStage = container.querySelector("#use-cases .mf-cascade") as HTMLElement | null;

      const compareTable = container.querySelector("#compare .overflow-hidden.rounded-2xl") as HTMLElement | null;
      const compareMobileCards = gsap.utils.toArray<HTMLElement>("#compare article", container);
      const compareFooter = container.querySelector("#compare .mt-6.flex") as HTMLElement | null;

      const faqDetails = gsap.utils.toArray<HTMLElement>("#faq details", container);

      const ctaCard = container.querySelector("#cta-master-card") as HTMLElement | null;
      const ctaChildren = gsap.utils.toArray<HTMLElement>(
        "#cta-master-card .relative.z-10 > *",
        container
      );

      // ── PHASE 2: ACCESSIBLE REDUCED MOTION CHECK ──────────────────────────
      if (prefersReducedMotion) {
        const allTargets = [
          ...headerConfigs.flatMap((h) => h.targets),
          logoBarText,
          logoBarRail,
          ...whyCards,
          ...stepCards,
          ...bentoCards,
          leftDisplay,
          rightDisplay,
          centerMedallion,
          useCasesTabs,
          useCasesStage,
          compareTable,
          ...compareMobileCards,
          compareFooter,
          ...faqDetails,
          ctaCard,
          ...ctaChildren,
        ].filter(Boolean) as HTMLElement[];

        gsap.set(allTargets, { autoAlpha: 1, y: 0, x: 0, scale: 1, clearProps: "all" });
        return;
      }

      // ── PHASE 3: BATCH WRITES & ANIMATIONS (Compositor only) ──────────────

      // 1. Section Headers (Badge -> H2 -> Description -> Action)
      headerConfigs.forEach(({ header, targets }) => {
        gsap.set(targets, { autoAlpha: 0, y: 26 });
        gsap.to(targets, {
          y: 0,
          autoAlpha: 1,
          duration: 0.72,
          stagger: 0.08,
          ease: "power2.out",
          fastScrollEnd: true,
          scrollTrigger: {
            trigger: header,
            start: "top 88%",
            once: true,
            invalidateOnRefresh: true,
          },
          clearProps: "transform,will-change",
        });
      });

      // 2. Logo Bar
      if (logoBarText) {
        gsap.set(logoBarText, { autoAlpha: 0, y: 16 });
        gsap.to(logoBarText, {
          y: 0,
          autoAlpha: 1,
          duration: 0.65,
          ease: "power2.out",
          fastScrollEnd: true,
          scrollTrigger: { trigger: logoBarText, start: "top 92%", once: true },
          clearProps: "transform,will-change",
        });
      }

      if (logoBarRail) {
        gsap.set(logoBarRail, { autoAlpha: 0, y: 18 });
        gsap.to(logoBarRail, {
          y: 0,
          autoAlpha: 1,
          duration: 0.7,
          ease: "power2.out",
          fastScrollEnd: true,
          scrollTrigger: { trigger: logoBarRail, start: "top 90%", once: true },
          clearProps: "transform,will-change",
        });
      }

      // 3. Value Pillars (#why) Cards Cascade
      if (whyCards.length > 0 && whyCascade) {
        gsap.set(whyCards, { autoAlpha: 0, y: 40, scale: 0.98 });
        gsap.to(whyCards, {
          y: 0,
          scale: 1,
          autoAlpha: 1,
          duration: 0.75,
          stagger: 0.1,
          ease: "power2.out",
          fastScrollEnd: true,
          scrollTrigger: {
            trigger: whyCascade,
            start: "top 86%",
            once: true,
            invalidateOnRefresh: true,
          },
          clearProps: "transform,will-change",
        });
      }

      // 4. How It Works (#how-it-works) Steps Cascade
      if (stepCards.length > 0 && howCascade) {
        gsap.set(stepCards, { autoAlpha: 0, y: 40, scale: 0.98 });
        gsap.to(stepCards, {
          y: 0,
          scale: 1,
          autoAlpha: 1,
          duration: 0.75,
          stagger: 0.09,
          ease: "power2.out",
          fastScrollEnd: true,
          scrollTrigger: {
            trigger: howCascade,
            start: "top 86%",
            once: true,
            invalidateOnRefresh: true,
          },
          clearProps: "transform,will-change",
        });
      }

      // 5. Features Bento Grid (#features)
      if (bentoCards.length > 0) {
        gsap.set(bentoCards, { autoAlpha: 0, y: 36, scale: 0.985 });
        ScrollTrigger.batch(bentoCards, {
          start: "top 88%",
          once: true,
          interval: 0.08,
          batchMax: 3,
          onEnter: (batch) => {
            gsap.to(batch, {
              autoAlpha: 1,
              y: 0,
              scale: 1,
              duration: 0.7,
              stagger: 0.07,
              ease: "power2.out",
              overwrite: "auto",
              fastScrollEnd: true,
              clearProps: "transform,will-change",
            });
          },
        });
      }

      // 6. Stealth Mode (#stealth) Dual Display
      if (stealthCascade && leftDisplay && rightDisplay) {
        gsap.set(leftDisplay, { autoAlpha: 0, x: -36 });
        gsap.set(rightDisplay, { autoAlpha: 0, x: 36 });
        if (centerMedallion) {
          gsap.set(centerMedallion, { autoAlpha: 0, scale: 0.85 });
        }

        const stealthTl = gsap.timeline({
          fastScrollEnd: true,
          scrollTrigger: {
            trigger: stealthCascade,
            start: "top 82%",
            once: true,
            invalidateOnRefresh: true,
          },
        });

        stealthTl
          .to(leftDisplay, {
            x: 0,
            autoAlpha: 1,
            duration: 0.75,
            ease: "power2.out",
            clearProps: "transform,will-change",
          })
          .to(
            rightDisplay,
            {
              x: 0,
              autoAlpha: 1,
              duration: 0.75,
              ease: "power2.out",
              clearProps: "transform,will-change",
            },
            "<"
          );

        if (centerMedallion) {
          stealthTl.to(
            centerMedallion,
            {
              scale: 1,
              autoAlpha: 1,
              duration: 0.6,
              ease: "back.out(1.4)",
              clearProps: "transform,will-change",
            },
            "-=0.35"
          );
        }
      }

      // 7. Use Cases (#use-cases) Tabs & Interactive Stage
      if (useCasesTabs) {
        gsap.set(useCasesTabs, { autoAlpha: 0, y: 20 });
        gsap.to(useCasesTabs, {
          y: 0,
          autoAlpha: 1,
          duration: 0.65,
          ease: "power2.out",
          fastScrollEnd: true,
          scrollTrigger: {
            trigger: useCasesTabs,
            start: "top 88%",
            once: true,
            invalidateOnRefresh: true,
          },
          clearProps: "transform,will-change",
        });
      }

      if (useCasesStage) {
        gsap.set(useCasesStage, { autoAlpha: 0, y: 40, scale: 0.985 });
        gsap.to(useCasesStage, {
          y: 0,
          scale: 1,
          autoAlpha: 1,
          duration: 0.8,
          ease: "power2.out",
          fastScrollEnd: true,
          scrollTrigger: {
            trigger: useCasesStage,
            start: "top 85%",
            once: true,
            invalidateOnRefresh: true,
          },
          clearProps: "transform,will-change",
        });
      }

      // 8. Comparison Section (#compare) Table & Mobile Cards
      if (compareTable) {
        gsap.set(compareTable, { autoAlpha: 0, y: 40, scale: 0.985 });
        gsap.to(compareTable, {
          y: 0,
          scale: 1,
          autoAlpha: 1,
          duration: 0.8,
          ease: "power2.out",
          fastScrollEnd: true,
          scrollTrigger: {
            trigger: compareTable,
            start: "top 85%",
            once: true,
            invalidateOnRefresh: true,
          },
          clearProps: "transform,will-change",
        });
      }

      if (compareMobileCards.length > 0) {
        gsap.set(compareMobileCards, { autoAlpha: 0, y: 30 });
        ScrollTrigger.batch(compareMobileCards, {
          start: "top 88%",
          once: true,
          interval: 0.06,
          onEnter: (batch) => {
            gsap.to(batch, {
              autoAlpha: 1,
              y: 0,
              duration: 0.65,
              stagger: 0.06,
              ease: "power2.out",
              fastScrollEnd: true,
              clearProps: "transform,will-change",
            });
          },
        });
      }

      if (compareFooter) {
        gsap.set(compareFooter, { autoAlpha: 0, y: 16 });
        gsap.to(compareFooter, {
          y: 0,
          autoAlpha: 1,
          duration: 0.65,
          ease: "power2.out",
          fastScrollEnd: true,
          scrollTrigger: {
            trigger: compareFooter,
            start: "top 92%",
            once: true,
            invalidateOnRefresh: true,
          },
          clearProps: "transform,will-change",
        });
      }

      // 9. FAQ Section (#faq) Accordions
      if (faqDetails.length > 0) {
        gsap.set(faqDetails, { autoAlpha: 0, y: 24 });
        ScrollTrigger.batch(faqDetails, {
          start: "top 88%",
          once: true,
          interval: 0.05,
          batchMax: 4,
          onEnter: (batch) => {
            gsap.to(batch, {
              autoAlpha: 1,
              y: 0,
              duration: 0.6,
              stagger: 0.05,
              ease: "power2.out",
              fastScrollEnd: true,
              clearProps: "transform,will-change",
            });
          },
        });
      }

      // 10. CTA Final Download Section (#cta-section)
      if (ctaCard) {
        gsap.set(ctaCard, { autoAlpha: 0, y: 44, scale: 0.98 });
        if (ctaChildren.length > 0) {
          gsap.set(ctaChildren, { autoAlpha: 0, y: 20 });
        }

        gsap.to(ctaCard, {
          y: 0,
          scale: 1,
          autoAlpha: 1,
          duration: 0.8,
          ease: "power2.out",
          fastScrollEnd: true,
          scrollTrigger: {
            trigger: "#cta-section",
            start: "top 84%",
            once: true,
            invalidateOnRefresh: true,
          },
          clearProps: "transform,will-change",
        });

        if (ctaChildren.length > 0) {
          gsap.to(ctaChildren, {
            y: 0,
            autoAlpha: 1,
            duration: 0.6,
            stagger: 0.06,
            delay: 0.1,
            ease: "power2.out",
            fastScrollEnd: true,
            scrollTrigger: {
              trigger: "#cta-section",
              start: "top 84%",
              once: true,
              invalidateOnRefresh: true,
            },
            clearProps: "transform,will-change",
          });
        }
      }

      // Initial layout calculations
      ScrollTrigger.refresh();
    },
    { scope: containerRef }
  );

  // Synchronize ScrollTrigger accurately as web fonts and images finish loading
  useEffect(() => {
    // 1. Native Font Loading API: Fires precisely when typography metrics settle
    if (typeof document !== "undefined" && "fonts" in document) {
      document.fonts.ready.then(() => {
        ScrollTrigger.refresh();
      });
    }

    // 2. Full Image & Asset Settlement
    const onWindowLoad = () => ScrollTrigger.refresh();
    window.addEventListener("load", onWindowLoad);

    // 3. Fallback layout safety pass
    const safetyTimer = setTimeout(() => {
      ScrollTrigger.refresh();
    }, 400);

    return () => {
      clearTimeout(safetyTimer);
      window.removeEventListener("load", onWindowLoad);
    };
  }, []);

  return (
    <div ref={containerRef} className="relative w-full">
      {children}
    </div>
  );
}
