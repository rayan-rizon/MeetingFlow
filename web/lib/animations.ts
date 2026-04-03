import gsap from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";

// Register GSAP plugins
if (typeof window !== "undefined") {
  gsap.registerPlugin(ScrollTrigger);
}

// Brand color
export const BRAND = "#f6a50d";

// Spring configuration for smooth animations
export const springConfig = {
  type: "spring",
  stiffness: 100,
  damping: 15,
  mass: 1,
};

// Fade in up animation config
export const fadeInUp = {
  initial: { opacity: 0, y: 40 },
  animate: { opacity: 1, y: 0 },
  transition: { duration: 0.6, ease: [0.22, 1, 0.36, 1] },
};

// Stagger children configuration
export const staggerContainer = {
  animate: {
    transition: {
      staggerChildren: 0.08,
      delayChildren: 0.1,
    },
  },
};

// Scale on hover
export const scaleOnHover = {
  whileHover: { scale: 1.02 },
  whileTap: { scale: 0.98 },
  transition: { type: "spring", stiffness: 400, damping: 17 },
};

// GSAP ScrollTrigger reveal animation
export const scrollReveal = (element: string | Element, options?: {
  y?: number;
  duration?: number;
  delay?: number;
  start?: string;
  once?: boolean;
}) => {
  const {
    y = 30,
    duration = 0.8,
    delay = 0,
    start = "top 85%",
    once = true,
  } = options || {};

  return gsap.fromTo(
    element,
    { opacity: 0, y },
    {
      opacity: 1,
      y: 0,
      duration,
      delay,
      ease: "power3.out",
      scrollTrigger: {
        trigger: element as Element,
        start,
        toggleActions: once ? "play none none none" : "play reverse play reverse",
      },
    }
  );
};

// GSAP stagger reveal for multiple elements
export const staggerReveal = (elements: string | Element[], options?: {
  y?: number;
  duration?: number;
  stagger?: number;
  start?: string;
}) => {
  const {
    y = 30,
    duration = 0.6,
    stagger = 0.08,
    start = "top 85%",
  } = options || {};

  return gsap.fromTo(
    elements,
    { opacity: 0, y },
    {
      opacity: 1,
      y: 0,
      duration,
      stagger,
      ease: "power3.out",
      scrollTrigger: {
        trigger: Array.isArray(elements) ? elements[0] : elements,
        start,
        toggleActions: "play none none none",
      },
    }
  );
};

// Parallax effect configuration
export const parallaxConfig = (speed: number = 0.5) => ({
  scrollTrigger: {
    trigger: "#parallax-container",
    start: "top bottom",
    end: "bottom top",
    scrub: speed,
  },
});

// Floating animation for ambient effects
export const floatingAnimation = (element: string | Element) => {
  return gsap.to(element, {
    y: "-10px",
    duration: 2,
    ease: "sine.inOut",
    yoyo: true,
    repeat: -1,
  });
};

// Card lift effect on hover
export const cardLift = {
  whileHover: {
    y: -8,
    boxShadow: "0 20px 40px rgba(246, 165, 13, 0.15)",
  },
  transition: { type: "spring", stiffness: 300, damping: 20 },
};

// Text reveal animation (for headlines)
export const textReveal = {
  initial: { opacity: 0, y: 20, filter: "blur(10px)" },
  animate: { opacity: 1, y: 0, filter: "blur(0px)" },
  transition: { duration: 0.8, ease: [0.22, 1, 0.36, 1] },
};

// Glow pulse animation
export const glowPulse = {
  animate: {
    boxShadow: [
      "0 0 20px rgba(246, 165, 13, 0.2)",
      "0 0 40px rgba(246, 165, 13, 0.4)",
      "0 0 20px rgba(246, 165, 13, 0.2)",
    ],
  },
  transition: {
    duration: 2,
    ease: "easeInOut",
    repeat: Infinity,
  },
};

// Slide in from side
export const slideIn = (direction: "left" | "right" = "left") => ({
  initial: { opacity: 0, x: direction === "left" ? -50 : 50 },
  animate: { opacity: 1, x: 0 },
  transition: { duration: 0.6, ease: [0.22, 1, 0.36, 1] },
});
