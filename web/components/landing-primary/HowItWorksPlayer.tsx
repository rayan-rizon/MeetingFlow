"use client";

import { useCallback, useState } from "react";
import { cn } from "@/lib/utils";
import { SiteClip } from "./SiteClip";

/*
 * One interview from prep to follow-up, as four chapters. Each chapter is a
 * clip rendered from the real app UI (videos/site-clips); when one ends the
 * next starts, and clicking a chapter jumps to it. The clips stack so the
 * switch is a crossfade rather than a flash of black.
 */

const STEPS = [
  { clip: "context", title: "Add your context", line: "Add your agenda, client facts or résumé.", label: "Meeting Flow settings: a résumé is dragged in and Parse & Autofill fills the profile." },
  { clip: "join", title: "Start your call", line: "One click when the meeting begins.", label: "A video call with the Meeting Flow control bar; Start Meeting is clicked and the timer runs." },
  { clip: "answer", title: "Get answers live", line: "A reply appears as they ask.", label: "The interviewer asks a question and Meeting Flow writes a suggested answer in its panel." },
  { clip: "report", title: "Review the call", line: "Your report is ready when you hang up.", label: "The session report: questions, talk balance and personal feedback." },
] as const;

export function HowItWorksPlayer() {
  const [step, setStep] = useState(0);
  const [progress, setProgress] = useState(0);
  const [canAnimate, setCanAnimate] = useState(true);

  const goTo = (next: number) => {
    setStep(next);
    setProgress(0);
  };
  const onCanAnimate = useCallback((ok: boolean) => setCanAnimate(ok), []);

  return (
    <div className="mt-14 lg:mt-16">
      {/* Stage: a Mac screen */}
      <div className="relative mx-auto max-w-[1080px] rounded-[20px] border border-white/[0.06] bg-[#050506] p-1.5 shadow-[0_50px_120px_-40px_rgba(255,85,0,0.3),inset_0_1px_0_rgba(255,255,255,0.06)] sm:rounded-[26px] sm:p-2.5 [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:shadow-[0_30px_90px_-20px_rgba(255,85,0,0.18),0_10px_30px_rgba(0,0,0,0.06)]">
        <div className="relative aspect-[16/10] overflow-hidden rounded-[14px] bg-black sm:rounded-[18px]">
          {STEPS.map((s, i) => (
            <div
              key={s.clip}
              className={cn(
                "absolute inset-0 transition-opacity duration-500",
                i === step ? "opacity-100" : "pointer-events-none opacity-0",
              )}
            >
              <SiteClip
                name={s.clip}
                label={s.label}
                play={i === step}
                onCanAnimate={i === 0 ? onCanAnimate : undefined}
                onTimeUpdate={i === step ? setProgress : undefined}
                onEnded={i === step ? () => goTo((step + 1) % STEPS.length) : undefined}
              />
            </div>
          ))}
        </div>
      </div>

      {/* Chapters */}
      <ol className="mx-auto mt-6 grid max-w-[1080px] grid-cols-2 gap-x-5 gap-y-6 lg:grid-cols-4 lg:gap-6">
        {STEPS.map((s, i) => {
          const active = i === step;
          const fill = active ? (canAnimate ? progress : 1) : i < step ? 1 : 0;
          return (
            <li key={s.clip}>
              <button
                type="button"
                onClick={() => goTo(i)}
                aria-current={active ? "step" : undefined}
                className="group w-full rounded-lg text-left focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-brand-400"
              >
                <span className="block h-[3px] overflow-hidden rounded-full bg-white/[0.08] [html[data-theme=light]_&]:bg-black/[0.08]">
                  <span
                    className={cn(
                      "block h-full origin-left rounded-full transition-transform duration-300 ease-linear",
                      active ? "bg-brand-400" : "bg-white/25 [html[data-theme=light]_&]:bg-black/20",
                    )}
                    style={{ transform: `scaleX(${fill})` }}
                  />
                </span>
                <span className="mt-3 flex items-baseline gap-2">
                  <span className={cn("font-display text-[13px] font-bold tabular", active ? "text-brand-300 [html[data-theme=light]_&]:text-brand-600" : "text-ink-faint")}>{i + 1}</span>
                  <span
                    className={cn(
                      "font-display text-[16px] font-bold tracking-[-0.015em] transition-colors sm:text-[17px]",
                      active ? "text-white [html[data-theme=light]_&]:text-[#171717]" : "text-ink-tertiary group-hover:text-ink-secondary [html[data-theme=light]_&]:text-[#71717A] [html[data-theme=light]_&]:group-hover:text-[#171717]",
                    )}
                  >
                    {s.title}
                  </span>
                </span>
                <span className={cn("mt-1 block pl-[18px] text-[13.5px] leading-snug transition-colors", active ? "text-ink-secondary [html[data-theme=light]_&]:text-[#52525B]" : "text-ink-faint [html[data-theme=light]_&]:text-[#71717A]")}>
                  {s.line}
                </span>
              </button>
            </li>
          );
        })}
      </ol>
    </div>
  );
}
