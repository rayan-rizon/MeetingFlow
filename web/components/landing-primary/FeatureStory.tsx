"use client";

import type { ReactNode } from "react";
import { TONE, type Tone } from "./feature-story-theme";

export function FeatureStory({ story, copies, visuals }: {
  story: { id: string; tone: Tone; stageLabel: string; stageZoom: number }[];
  copies: ReactNode[];
  visuals: ReactNode[];
}) {
  return (
    <ol className="mt-12 divide-y divide-white/[0.08] md:mt-16">
      {story.map((step, i) => (
        <li key={step.id} className="grid min-w-0 items-center gap-7 py-10 first:pt-0 last:pb-0 md:grid-cols-2 md:gap-10 md:py-14 lg:gap-16">
          <div className={`min-w-0 ${i % 2 ? "md:order-2" : ""}`}>{copies[i]}</div>
          <div className={`min-w-0 overflow-hidden rounded-2xl border border-white/[0.08] bg-[#09090b] ${i % 2 ? "md:order-1" : ""}`}>
            <div className="flex items-center gap-2 border-b border-white/[0.07] px-4 py-3">
              <span className={`size-1.5 shrink-0 rounded-full ${TONE[step.tone].dot}`} />
              <span className="text-xs text-ink-secondary">{step.stageLabel}</span>
            </div>
            <div className="min-w-0 p-3 sm:p-5">{visuals[i]}</div>
          </div>
        </li>
      ))}
    </ol>
  );
}
