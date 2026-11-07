"use client";

import { useCallback, useState } from "react";
import { EyeOff, ScanText, Smartphone, WandSparkles, type LucideIcon } from "lucide-react";
import { cn } from "@/lib/utils";
import { SiteClip } from "./SiteClip";

/*
 * One large stage, four features. Each feature's clip plays at full width so
 * the app UI stays legible; when it ends the next feature starts, and picking
 * one jumps to it. Stacked clips crossfade instead of flashing black.
 */

const FEATURES: Array<{ clip: string; icon: LucideIcon; title: string; line: string; label: string }> = [
  {
    clip: "invisible",
    icon: EyeOff,
    title: "Hidden when you share your screen",
    line: "Left out of screen shares, window captures and recordings.",
    label: "Side by side: your screen shows the Meeting Flow answer panel, while the shared view shows only the call.",
  },
  {
    clip: "refine",
    icon: WandSparkles,
    title: "Reshape any answer",
    line: "Shorter, add an example or more technical, in one click.",
    label: "Clicking Shorter, then Add example, rewrites the AI response.",
  },
  {
    clip: "screen",
    icon: ScanText,
    title: "Understands your screen",
    line: "Code, slides and docs become part of the answer.",
    label: "A shared coding problem is captured and Screen insight explains the approach and solution.",
  },
  {
    clip: "phone",
    icon: Smartphone,
    title: "Answers on your phone",
    line: "Mirror replies to a phone on your Wi-Fi, off camera.",
    label: "The answer on the laptop appears on a phone through Mobile Sync.",
  },
];

export function FeatureShowcase() {
  const [active, setActive] = useState(0);
  const [progress, setProgress] = useState(0);
  const [canAnimate, setCanAnimate] = useState(true);
  const onCanAnimate = useCallback((ok: boolean) => setCanAnimate(ok), []);

  const goTo = (next: number) => {
    setActive(next);
    setProgress(0);
  };

  return (
    <div className="grid items-center gap-5 lg:grid-cols-[minmax(0,0.85fr)_minmax(0,2fr)] lg:gap-8">
      {/* Stage */}
      <div className="rounded-[22px] border border-white/[0.06] bg-[#050506] p-1.5 shadow-[0_40px_100px_-40px_rgba(255,85,0,0.3),inset_0_1px_0_rgba(255,255,255,0.06)] sm:rounded-[26px] sm:p-2 lg:order-2 [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:shadow-[0_30px_90px_-20px_rgba(255,85,0,0.18),0_10px_30px_rgba(0,0,0,0.06)]">
        <div className="relative aspect-[16/10] overflow-hidden rounded-[16px] bg-black sm:rounded-[20px]">
          {FEATURES.map((f, i) => (
            <div
              key={f.clip}
              className={cn(
                "absolute inset-0 transition-opacity duration-500",
                i === active ? "opacity-100" : "pointer-events-none opacity-0",
              )}
            >
              <SiteClip
                name={f.clip}
                label={f.label}
                play={i === active}
                onCanAnimate={i === 0 ? onCanAnimate : undefined}
                onTimeUpdate={i === active ? setProgress : undefined}
                onEnded={i === active ? () => goTo((active + 1) % FEATURES.length) : undefined}
              />
            </div>
          ))}
        </div>
      </div>

      {/* Feature list */}
      <ol className="grid gap-1.5 sm:grid-cols-2 lg:order-1 lg:grid-cols-1 lg:gap-2">
        {FEATURES.map((f, i) => {
          const on = i === active;
          const Icon = f.icon;
          const fill = on ? (canAnimate ? progress : 1) : 0;
          return (
            <li key={f.clip}>
              <button
                type="button"
                onClick={() => goTo(i)}
                aria-current={on ? "true" : undefined}
                className={cn(
                  "group relative flex w-full items-start gap-3.5 overflow-hidden rounded-2xl border px-4 py-3.5 text-left transition-colors duration-300 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-brand-400 sm:px-5 sm:py-4",
                  on
                    ? "border-white/[0.09] bg-[#0a0a0c] [html[data-theme=light]_&]:border-brand-400/25 [html[data-theme=light]_&]:bg-[#FFF7ED] [html[data-theme=light]_&]:shadow-[0_2px_12px_rgba(255,85,0,0.06)]"
                    : "border-transparent hover:bg-white/[0.025] [html[data-theme=light]_&]:hover:bg-black/[0.025]",
                )}
              >
                <span
                  className={cn(
                    "flex size-9 shrink-0 items-center justify-center rounded-xl border transition-colors duration-300",
                    on
                      ? "border-brand-400/30 bg-brand-400/15 text-brand-300 [html[data-theme=light]_&]:border-brand-400/30 [html[data-theme=light]_&]:bg-brand-500/15 [html[data-theme=light]_&]:text-brand-600"
                      : "border-white/[0.07] bg-white/[0.03] text-ink-tertiary group-hover:text-ink-secondary [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-black/[0.03] [html[data-theme=light]_&]:text-[#71717A] [html[data-theme=light]_&]:group-hover:text-[#171717]",
                  )}
                >
                  <Icon className="size-[18px]" />
                </span>
                <span className="min-w-0">
                  <span
                    className={cn(
                      "block font-display text-[16px] font-bold tracking-[-0.015em] transition-colors sm:text-[17px]",
                      on ? "text-white [html[data-theme=light]_&]:text-[#171717]" : "text-ink-tertiary group-hover:text-ink-secondary [html[data-theme=light]_&]:text-[#71717A] [html[data-theme=light]_&]:group-hover:text-[#171717]",
                    )}
                  >
                    {f.title}
                  </span>
                  <span className={cn("mt-1 block text-[14px] leading-snug transition-colors", on ? "text-ink-secondary [html[data-theme=light]_&]:text-[#52525B]" : "text-ink-faint [html[data-theme=light]_&]:text-[#71717A]")}>
                    {f.line}
                  </span>
                </span>
                {/* Progress along the bottom edge of the active feature */}
                <span aria-hidden="true" className="absolute inset-x-4 bottom-0 h-[2px] overflow-hidden rounded-full sm:inset-x-5">
                  <span
                    className="block h-full origin-left rounded-full bg-brand-400 transition-transform duration-300 ease-linear"
                    style={{ transform: `scaleX(${fill})` }}
                  />
                </span>
              </button>
            </li>
          );
        })}
      </ol>
    </div>
  );
}
