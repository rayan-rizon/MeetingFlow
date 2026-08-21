"use client";

import { Lottie } from "lottie-react";
import animationData from "./animations/meeting-flow-listening.json";
import { useReducedMotion } from "@/hooks/useReducedMotion";

/**
 * Small, product-shaped motion accent. The static fallback keeps the visual
 * legible when motion is disabled or the client bundle has not hydrated yet.
 */
export function LottieAnimation({
  size = 64,
  className = "",
}: {
  size?: number;
  className?: string;
}) {
  const reducedMotion = useReducedMotion();

  return (
    <span
      aria-hidden="true"
      className={`relative inline-flex shrink-0 items-center justify-center ${className}`}
      style={{ width: size, height: size }}
    >
      {reducedMotion ? (
        <span className="size-3 rounded-full bg-brand-400 shadow-[0_0_20px_rgb(255_194_0/0.7)]" />
      ) : (
        <Lottie
          src={animationData}
          autoplay
          loop
          style={{ width: size, height: size }}
        />
      )}
    </span>
  );
}
