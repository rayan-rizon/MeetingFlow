import gsap from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";
gsap.registerPlugin(ScrollTrigger);

export function initializeFeatureStory(root: HTMLElement, setActive: (index: number) => void) {
  const scope = gsap.context(() => {
      const mm = gsap.matchMedia();

      // The sticky stage only exists at lg+, so the step tracking does too.
      mm.add("(min-width: 1024px)", () => {
        const steps = gsap.utils.toArray<HTMLElement>("[data-story-step]");

        steps.forEach((step, i) => {
          ScrollTrigger.create({
            trigger: step,
            start: "top 55%",
            end: "bottom 55%",
            onToggle: (self) => {
              if (self.isActive) setActive(i);
            },
          });
        });

        gsap.fromTo(
          "[data-story-progress]",
          { scaleY: 0 },
          {
            scaleY: 1,
            ease: "none",
            scrollTrigger: {
              trigger: "[data-story-steps]",
              start: "top 55%",
              end: "bottom 55%",
              scrub: 0.4,
            },
          },
        );
      });

      mm.add(
        "(min-width: 1024px) and (prefers-reduced-motion: no-preference)",
        () => {
          // The stage drifts against the scroll so it reads as a layer above
          // the copy rather than a panel glued to the viewport.
          gsap.fromTo(
            "[data-story-stage]",
            { yPercent: 6, rotateX: 6 },
            {
              yPercent: -6,
              rotateX: -3,
              ease: "none",
              scrollTrigger: {
                trigger: "[data-story-steps]",
                start: "top bottom",
                end: "bottom top",
                scrub: true,
              },
            },
          );
        },
      );

      return () => mm.revert();
  }, root);
  return () => scope.revert();
}
