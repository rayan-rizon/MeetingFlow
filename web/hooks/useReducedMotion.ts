"use client";

import { useEffect, useState } from "react";

export const useReducedMotion = (): boolean => {
  const [prefersReducedMotion, setPrefersReducedMotion] = useState(false);

  useEffect(() => {
    if (typeof window === "undefined") return;

    const mediaQuery = window.matchMedia("(prefers-reduced-motion: reduce)");
    setPrefersReducedMotion(mediaQuery.matches);

    const handleChange = (event: MediaQueryListEvent) => {
      setPrefersReducedMotion(event.matches);
    };

    mediaQuery.addEventListener("change", handleChange);

    return () => {
      mediaQuery.removeEventListener("change", handleChange);
    };
  }, []);

  return prefersReducedMotion;
};

// Hook to check if device is touch-based (disable some hover effects)
export const useTouchDevice = (): boolean => {
  const [isTouch, setIsTouch] = useState(false);

  useEffect(() => {
    if (typeof window === "undefined") return;
    
    setIsTouch(
      "ontouchstart" in window || navigator.maxTouchPoints > 0
    );
  }, []);

  return isTouch;
};

// Hook to check if user is on low-power mode (iOS)
export const useLowPowerMode = (): boolean => {
  const [isLowPower, setIsLowPower] = useState(false);

  useEffect(() => {
    if (typeof window === "undefined") return;

    // Check for low power mode using heuristics
    // iOS disables requestAnimationFrame in low power mode
    let rafId: number;
    let frameCount = 0;
    const startTime = performance.now();

    const checkFrameRate = () => {
      frameCount++;
      const elapsed = performance.now() - startTime;
      
      if (elapsed >= 1000) {
        // If frame rate is significantly lower than 60fps
        setIsLowPower(frameCount < 30);
        return;
      }
      
      rafId = requestAnimationFrame(checkFrameRate);
    };

    rafId = requestAnimationFrame(checkFrameRate);

    return () => {
      cancelAnimationFrame(rafId);
    };
  }, []);

  return isLowPower;
};

// Get animation preferences for current device
export const useAnimationPreferences = () => {
  const reducedMotion = useReducedMotion();
  const isTouch = useTouchDevice();
  const isLowPower = useLowPowerMode();

  return {
    // Disable complex animations if any of these conditions are true
    disableComplexAnimations: reducedMotion || isLowPower,
    // Keep simple fade animations even with reduced motion
    enableSimpleAnimations: true,
    // Parallax effects
    enableParallax: !reducedMotion && !isLowPower,
    // Floating ambient animations
    enableFloating: !reducedMotion && !isLowPower,
    // Auto-playing animations
    enableAutoPlay: !reducedMotion && !isLowPower,
    // Hover effects (disable on touch)
    enableHoverEffects: !isTouch,
    // Stagger animations
    enableStagger: !reducedMotion,
  };
};
