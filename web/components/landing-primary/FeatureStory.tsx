"use client";

import { useEffect, useRef, useState, type ReactNode } from "react";
import { TONE, type Tone } from "./feature-story-theme";
import { cn } from "@/lib/utils";

/** The window the active vignette sits in, for both the sticky and stacked layouts. */
function StageFrame({
  label,
  tone,
  children,
  className,
}: {
  label: string;
  tone: Tone;
  children: ReactNode;
  className?: string;
}) {
  return (
    <div
      className={cn(
        "relative overflow-hidden rounded-[26px] border border-white/[0.07] bg-[#060607] shadow-[0_40px_90px_-30px_rgba(0,0,0,0.9),inset_0_1px_0_0_rgba(255,255,255,0.05)]",
        className,
      )}
    >
      <div className="flex items-center gap-3 border-b border-white/[0.06] bg-white/[0.02] px-4 py-2.5">
        <span className="flex gap-1.5" aria-hidden="true">
          <span className="size-2.5 rounded-full bg-[#ff5f57]/80" />
          <span className="size-2.5 rounded-full bg-[#febc2e]/80" />
          <span className="size-2.5 rounded-full bg-[#28c840]/80" />
        </span>
        <span className="truncate font-mono text-[10.5px] text-ink-tertiary">
          {label}
        </span>
        <span
          className={cn(
            "ml-auto size-1.5 shrink-0 animate-pulse rounded-full",
            TONE[tone].dot,
          )}
        />
      </div>
      <div className="relative p-4 sm:p-5">{children}</div>
    </div>
  );
}

export function FeatureStory({ story, copies, visuals }: {
  story: { id: string; tone: Tone; stageLabel: string; stageZoom: number }[];
  copies: ReactNode[];
  visuals: ReactNode[];
}) {
  const rootRef = useRef<HTMLDivElement>(null);
  const [active, setActive] = useState(0);

  useEffect(() => {
    const root = rootRef.current;
    if (!root) return;
    let cancelled = false;
    let cleanup: (() => void) | undefined;
    const observer = new IntersectionObserver((entries) => {
      if (!entries.some((entry) => entry.isIntersecting)) return;
      observer.disconnect();
      void document.fonts.ready.then(() => import("./feature-story-effects"))
        .then(({ initializeFeatureStory }) => {
          if (!cancelled) cleanup = initializeFeatureStory(root, setActive);
        }, () => {});
    }, { rootMargin: "600px 0px" });
    observer.observe(root);
    return () => { cancelled = true; observer.disconnect(); cleanup?.(); };
  }, []);

  const current = story[active];

  return (
    <div
      ref={rootRef}
      className="relative mt-16 lg:mt-20 lg:grid lg:grid-cols-[minmax(0,0.92fr)_minmax(0,1.08fr)] lg:gap-16 xl:gap-20"
    >
      {/* ── Copy column ─────────────────────────────────────────────────── */}
      <div data-story-steps className="relative lg:pl-10">
        {/* Progress rail */}
        <div
          aria-hidden="true"
          className="absolute top-[22vh] bottom-[22vh] left-0 hidden w-px bg-white/[0.07] lg:block"
        >
          <div
            data-story-progress
            className="h-full w-full origin-top bg-gradient-to-b from-brand-400 via-brand-400/70 to-transparent shadow-[0_0_10px_rgba(255,85,0,0.6)]"
          />
        </div>

        <ol className="space-y-6 lg:space-y-0">
          {story.map((step, i) => (
            <li
              key={step.id}
              data-story-step
              className={cn(
                "relative rounded-[26px] border border-white/[0.06] bg-[#08080a] p-6 sm:p-8",
                "lg:flex lg:min-h-[78vh] lg:flex-col lg:justify-center lg:rounded-none lg:border-0 lg:bg-transparent lg:p-0",
                "lg:transition-opacity lg:duration-500",
                active === i ? "lg:opacity-100" : "lg:opacity-35",
              )}
            >
              {/* Rail marker */}
              <span
                aria-hidden="true"
                className={cn(
                  "absolute top-1/2 -left-10 hidden size-2.5 -translate-x-1/2 -translate-y-1/2 rounded-full border transition-all duration-500 lg:block",
                  active === i
                    ? "scale-125 border-brand-300 bg-brand-400 shadow-[0_0_14px_rgba(255,85,0,0.9)]"
                    : "border-white/20 bg-black",
                )}
              />
              {copies[i]}

              {/* Stacked layout: the vignette lives under its own copy. */}
              <div className="mt-7 lg:hidden">
                <StageFrame label={step.stageLabel} tone={step.tone}>
                  {visuals[i]}
                </StageFrame>
              </div>
            </li>
          ))}
        </ol>
      </div>

      {/* ── Sticky stage ────────────────────────────────────────────────── */}
      <div className="hidden lg:block">
        <div className="sticky top-0 flex h-screen items-center [perspective:1400px]">
          <div data-story-stage className="relative w-full will-change-transform">
            {/* Tinted bloom that follows the active feature's colour */}
            <div
              aria-hidden="true"
              className="pointer-events-none absolute -inset-16 -z-10 rounded-full blur-3xl transition-[background] duration-700"
              style={{
                background: `radial-gradient(closest-side, ${TONE[current.tone].glow}, transparent)`,
              }}
            />

            <StageFrame label={current.stageLabel} tone={current.tone}>
              <div className="relative grid min-h-[360px] items-center">
                {story.map((step, i) => (
                  <div
                    key={step.id}
                    aria-hidden={active !== i}
                    className={cn(
                      "col-start-1 row-start-1 transition-[opacity,transform,filter] duration-700 ease-[cubic-bezier(0.16,1,0.3,1)]",
                      active === i
                        ? "translate-y-0 scale-100 opacity-100 blur-0"
                        : cn(
                            "pointer-events-none opacity-0 blur-[6px]",
                            i < active
                              ? "-translate-y-8 scale-[0.96]"
                              : "translate-y-8 scale-[0.96]",
                          ),
                    )}
                  >
                    <div style={{ zoom: step.stageZoom }}>{visuals[i]}</div>
                  </div>
                ))}
              </div>
            </StageFrame>

            {/* Step pager */}
            <div className="mt-6 flex items-center justify-center gap-2">
              {story.map((step, i) => (
                <span
                  key={step.id}
                  className={cn(
                    "h-1 rounded-full transition-all duration-500",
                    active === i
                      ? cn("w-8", TONE[step.tone].dot)
                      : "w-2 bg-white/15",
                  )}
                />
              ))}
            </div>
          </div>
        </div>
      </div>
    </div>
  );
}
