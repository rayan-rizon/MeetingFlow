"use client";

import { useEffect, useRef } from "react";
import gsap from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";

// Register ScrollTrigger
if (typeof window !== "undefined") {
  gsap.registerPlugin(ScrollTrigger);
}

interface UseScrollAnimationOptions {
  trigger?: string | Element;
  start?: string;
  end?: string;
  scrub?: boolean | number;
  markers?: boolean;
  toggleActions?: string;
  onEnter?: () => void;
  onLeave?: () => void;
}

export const useScrollAnimation = (options?: UseScrollAnimationOptions) => {
  const triggerRef = useRef<HTMLDivElement>(null);
  const animationRef = useRef<gsap.core.Tween | gsap.core.Timeline | null>(null);

  useEffect(() => {
    if (typeof window === "undefined") return;

    const trigger = options?.trigger || triggerRef.current;
    if (!trigger) return;

    // Store current refs for cleanup
    const currentTrigger = trigger;
    const currentAnimation = animationRef.current;

    return () => {
      // Only kill this specific animation and its ScrollTrigger
      if (currentAnimation) {
        currentAnimation.kill();
      }
      // Clean up only ScrollTriggers associated with this trigger
      ScrollTrigger.getAll().forEach((st) => {
        if (st.trigger === currentTrigger) {
          st.kill();
        }
      });
    };
  }, [options?.trigger]);

  return { triggerRef, animationRef };
};

// Hook for parallax effect
export const useParallax = (speed: number = 0.5) => {
  const elementRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (typeof window === "undefined" || !elementRef.current) return;

    const element = elementRef.current;

    const tween = gsap.to(element, {
      yPercent: speed * 100,
      ease: "none",
      scrollTrigger: {
        trigger: element,
        start: "top bottom",
        end: "bottom top",
        scrub: true,
      },
    });

    return () => {
      tween.kill();
      const st = ScrollTrigger.getById(element.id);
      if (st) st.kill();
    };
  }, [speed]);

  return elementRef;
};

// Hook for reveal on scroll
export const useReveal = (
  options?: {
    y?: number;
    duration?: number;
    delay?: number;
    start?: string;
    once?: boolean;
  }
) => {
  const elementRef = useRef<HTMLDivElement>(null);
  const tweenRef = useRef<gsap.core.Tween | null>(null);

  useEffect(() => {
    if (typeof window === "undefined" || !elementRef.current) return;

    const element = elementRef.current;
    const {
      y = 30,
      duration = 0.8,
      delay = 0,
      start = "top 85%",
      once = true,
    } = options || {};

    // Set initial state
    gsap.set(element, { opacity: 0, y });

    tweenRef.current = gsap.to(element, {
      opacity: 1,
      y: 0,
      duration,
      delay,
      ease: "power3.out",
      scrollTrigger: {
        trigger: element,
        start,
        toggleActions: once ? "play none none none" : "play reverse play reverse",
      },
    });

    return () => {
      if (tweenRef.current) {
        tweenRef.current.kill();
      }
      ScrollTrigger.getAll().forEach((st) => {
        if (st.trigger === element) {
          st.kill();
        }
      });
    };
  }, [options?.y, options?.duration, options?.delay, options?.start, options?.once]);

  return elementRef;
};

// Hook for stagger reveal
export const useStaggerReveal = (
  selector: string,
  options?: {
    y?: number;
    duration?: number;
    stagger?: number;
    start?: string;
  }
) => {
  const containerRef = useRef<HTMLDivElement>(null);
  const tweenRef = useRef<gsap.core.Tween | null>(null);

  useEffect(() => {
    if (typeof window === "undefined" || !containerRef.current) return;

    const container = containerRef.current;
    const elements = container.querySelectorAll(selector);
    
    if (elements.length === 0) return;

    const {
      y = 30,
      duration = 0.6,
      stagger = 0.08,
      start = "top 85%",
    } = options || {};

    // Set initial state
    gsap.set(elements, { opacity: 0, y });

    tweenRef.current = gsap.to(elements, {
      opacity: 1,
      y: 0,
      duration,
      stagger,
      ease: "power3.out",
      scrollTrigger: {
        trigger: container,
        start,
        toggleActions: "play none none none",
      },
    });

    return () => {
      if (tweenRef.current) {
        tweenRef.current.kill();
      }
      ScrollTrigger.getAll().forEach((st) => {
        if (st.trigger === container) {
          st.kill();
        }
      });
    };
  }, [selector, options?.y, options?.duration, options?.stagger, options?.start]);

  return containerRef;
};

// Hook for pinning section
export const usePinSection = (duration: number = 1) => {
  const sectionRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (typeof window === "undefined" || !sectionRef.current) return;

    const section = sectionRef.current;

    ScrollTrigger.create({
      trigger: section,
      start: "top top",
      end: `+=${duration * 100}%`,
      pin: true,
      pinSpacing: true,
    });

    return () => {
      ScrollTrigger.getAll().forEach((st) => {
        if (st.trigger === section) {
          st.kill();
        }
      });
    };
  }, [duration]);

  return sectionRef;
};
