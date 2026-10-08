"use client";

import { useRef, useState, type ReactNode } from "react";
import Image from "next/image";
import gsap from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";
import { useGSAP } from "@gsap/react";
import {
  AudioLines,
  BarChart3,
  Check,
  EyeOff,
  Sparkles,
  type LucideIcon,
} from "lucide-react";
import { cn } from "@/lib/utils";
import { SectionHeading } from "./SectionHeading";
import {
  HybridSTTVisual,
  InvisibleOverlayVisual,
  RealTimeCoachingVisual,
  SessionReportsVisual,
} from "./feature-visuals";

if (typeof window !== "undefined") {
  gsap.registerPlugin(ScrollTrigger, useGSAP);
}

/**
 * Features are told in two tiers.
 *
 * The four things that decide an install get a scroll story: on wide screens
 * the copy scrolls past a sticky stage that swaps its product vignette as each
 * step reaches the middle of the viewport, so a reader sees one feature at a
 * time at a size where the vignette is legible. Below that, the supporting
 * capabilities sit in a short row of cards. On narrow screens the story
 * collapses to plain stacked cards with the vignette under each.
 */

type Tone = "brand" | "blue" | "purple" | "emerald";

const TONE: Record<
  Tone,
  { chip: string; glow: string; dot: string; text: string }
> = {
  brand: {
    chip: "border-brand-400/25 bg-brand-400/10 text-brand-300",
    glow: "rgb(255 85 0 / 0.22)",
    dot: "bg-brand-400",
    text: "text-brand-300",
  },
  blue: {
    chip: "border-blue-500/25 bg-blue-500/10 text-blue-400",
    glow: "rgb(59 130 246 / 0.2)",
    dot: "bg-blue-400",
    text: "text-blue-400",
  },
  purple: {
    chip: "border-purple-500/25 bg-purple-500/10 text-purple-400",
    glow: "rgb(168 85 247 / 0.2)",
    dot: "bg-purple-400",
    text: "text-purple-400",
  },
  emerald: {
    chip: "border-emerald-500/25 bg-emerald-500/10 text-emerald-400",
    glow: "rgb(16 185 129 / 0.18)",
    dot: "bg-emerald-400",
    text: "text-emerald-400",
  },
};

interface StoryStep {
  id: string;
  kicker: string;
  title: string;
  body: string;
  points: string[];
  icon: LucideIcon;
  tone: Tone;
  stageLabel: string;
  /** How much the vignette is enlarged on the sticky stage so each fills it. */
  stageZoom: number;
  visual: ReactNode;
}

const STORY: StoryStep[] = [
  {
    id: "answers",
    kicker: "Live answers",
    title: "The right answer, while the question is still being asked",
    body: "Meeting Flow hears the question, pulls from your profile, documents and the screen in front of you, and streams a grounded reply into your overlay.",
    points: [
      "Grounded in your résumé, deal notes and uploaded docs",
      "Handles questions, pushback and sudden topic changes",
      "One click to Elaborate, Give Example or move to the Next Point",
    ],
    icon: Sparkles,
    tone: "brand",
    stageLabel: "Meeting Flow — Live session",
    stageZoom: 1.05,
    visual: <RealTimeCoachingVisual />,
  },
  {
    id: "transcription",
    kicker: "Transcription",
    title: "Every word, on-device or streamed",
    body: "Choose fully local Whisper when privacy comes first, or low-latency cloud streaming for busy multi-speaker calls.",
    points: [
      "Your voice and the call are captured on separate channels",
      "On-device mode keeps raw audio on your machine",
      "Speaker-labelled transcript you can scroll mid-call",
    ],
    icon: AudioLines,
    tone: "blue",
    stageLabel: "Transcript — Streaming",
    stageZoom: 1.35,
    visual: <HybridSTTVisual />,
  },
  {
    id: "overlay",
    kicker: "Invisible overlay",
    title: "On your screen. Not in the screen share.",
    body: "The response panel floats above your meeting window while the operating system excludes it from shares, window captures and recordings.",
    points: [
      "Hidden from Zoom, Meet and Teams screen share",
      "Show or hide instantly with ⌥ Space",
      "Included on every plan — the free one too",
    ],
    icon: EyeOff,
    tone: "purple",
    stageLabel: "Overlay — Excluded from capture",
    stageZoom: 1.5,
    visual: <InvisibleOverlayVisual />,
  },
  {
    id: "reports",
    kicker: "After the call",
    title: "A report waiting the moment you hang up",
    body: "Talk balance, speaking pace and the questions you were asked, alongside the full transcript — kept locally with retention you control.",
    points: [
      "Talk ratio and words-per-minute for every session",
      "Summary, questions and commitments in one place",
      "Local history you can keep, export or clear",
    ],
    icon: BarChart3,
    tone: "emerald",
    stageLabel: "Session report",
    stageZoom: 1,
    visual: <SessionReportsVisual />,
  },
];

const EXTRAS = [
  {
    title: "Understands your screen",
    body: "Slides, documents or a coding question on screen become part of the answer's context.",
    image: "/images/features/screen-context-v1.webp",
  },
  {
    title: "Answers on your phone",
    body: "Mirror suggestions to a phone or tablet on the same Wi-Fi for a second, off-camera screen.",
    image: "/images/features/phone-companion-v1.webp",
  },
  {
    title: "Private by default",
    body: "Call audio is never stored, transcription can stay on your Mac, and failed answers are refunded.",
    image: "/images/features/local-privacy-v1.webp",
  },
];

/* ────────────────────────────────────────────────────────────────────────────
   Scroll story
   ──────────────────────────────────────────────────────────────────────────── */

function StepCopy({ step, index }: { step: StoryStep; index: number }) {
  const tone = TONE[step.tone];
  const Icon = step.icon;

  return (
    <>
      <div className="flex items-center gap-3">
        <span
          className={cn(
            "flex size-10 items-center justify-center rounded-xl border shadow-sm",
            tone.chip,
          )}
        >
          <Icon className="size-5" />
        </span>
        <span className="font-mono text-[11px] font-semibold uppercase tracking-[0.18em] text-ink-tertiary">
          {String(index + 1).padStart(2, "0")}
          <span className="mx-2 text-white/20">/</span>
          <span className={tone.text}>{step.kicker}</span>
        </span>
      </div>

      <h3 className="mt-5 font-display text-[clamp(1.6rem,2.6vw,2.25rem)] font-extrabold leading-[1.12] tracking-[-0.025em] text-white text-balance">
        {step.title}
      </h3>
      <p className="mt-4 max-w-[46ch] text-[15.5px] leading-[1.65] text-ink-secondary text-pretty">
        {step.body}
      </p>

      <ul className="mt-6 space-y-2.5">
        {step.points.map((point) => (
          <li
            key={point}
            className="flex items-start gap-2.5 text-[14px] leading-snug text-ink"
          >
            <span
              className={cn(
                "mt-0.5 flex size-4.5 shrink-0 items-center justify-center rounded-full border",
                tone.chip,
              )}
            >
              <Check className="size-2.5" strokeWidth={3} />
            </span>
            {point}
          </li>
        ))}
      </ul>
    </>
  );
}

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

function FeatureStory() {
  const rootRef = useRef<HTMLDivElement>(null);
  const [active, setActive] = useState(0);

  useGSAP(
    () => {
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
    },
    { scope: rootRef },
  );

  const current = STORY[active];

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
          {STORY.map((step, i) => (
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
              <StepCopy step={step} index={i} />

              {/* Stacked layout: the vignette lives under its own copy. */}
              <div className="mt-7 lg:hidden">
                <StageFrame label={step.stageLabel} tone={step.tone}>
                  {step.visual}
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
                {STORY.map((step, i) => (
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
                    <div style={{ zoom: step.stageZoom }}>{step.visual}</div>
                  </div>
                ))}
              </div>
            </StageFrame>

            {/* Step pager */}
            <div className="mt-6 flex items-center justify-center gap-2">
              {STORY.map((step, i) => (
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

/* ────────────────────────────────────────────────────────────────────────────
   Features Section
   ──────────────────────────────────────────────────────────────────────────── */

export function Features() {
  return (
    <section
      id="features"
      className="mf-seam relative isolate scroll-mt-24 border-b border-white/[0.035] bg-[#000000] px-6 pt-20 pb-20 md:px-10 md:pt-24 md:pb-24 lg:pt-28 lg:pb-28"
    >
      {/* Ambient background */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
        <span
          data-drift
          className="absolute top-2 left-1/2 -translate-x-1/2 select-none whitespace-nowrap font-display text-[clamp(5.5rem,14vw,14rem)] leading-none font-extrabold tracking-widest text-white/[0.04] uppercase md:top-4"
        >
          Features
        </span>
        <div className="absolute top-1/4 left-1/2 size-[650px] -translate-x-1/2 rounded-full bg-[radial-gradient(circle,rgba(255,85,0,0.08),transparent_70%)] blur-3xl" />
        <div className="absolute inset-0 bg-lattice opacity-20" />
      </div>

      <div className="mx-auto max-w-content">
        {/* ── Section Header ─────────────────────────────────────────────── */}
        <SectionHeading
          badge="Features"
          title="A real-time AI assistant for"
          accent="every meeting"
          description="From sales calls and team syncs to client reviews and interviews, Meeting Flow listens, transcribes, and drafts answers while staying hidden from screen share."
        />

        <FeatureStory />

        {/* ── Also included ──────────────────────────────────────────────── */}
        <div id="more-features" className="mt-20 scroll-mt-24 lg:mt-24">
          <p className="mf-enter-soft text-center font-mono text-[11px] font-semibold tracking-[0.2em] text-ink-tertiary uppercase">
            Also built in
          </p>
          <div className="mf-cascade mt-8 grid grid-cols-1 gap-5 md:grid-cols-3">
            {EXTRAS.map((extra) => (
              <article
                key={extra.title}
                className="flex flex-col overflow-hidden rounded-[24px] border border-white/[0.07] bg-[#090909]"
              >
                <div aria-hidden="true" className="relative aspect-[3/2] overflow-hidden border-b border-white/[0.05] bg-[#101010]">
                  <Image
                    src={extra.image}
                    alt=""
                    fill
                    sizes="(max-width: 767px) calc(100vw - 48px), (max-width: 1279px) calc((100vw - 120px) / 3), 384px"
                    loading="lazy"
                    className="object-cover"
                  />
                </div>
                <div className="flex flex-1 flex-col px-6 py-7">
                  <h3 className="font-display text-[21px] leading-snug font-bold tracking-[-0.025em] text-ink">
                    {extra.title}
                  </h3>
                  <p className="mt-3 text-[15px] leading-[1.65] text-pretty text-ink-secondary">
                    {extra.body}
                  </p>
                </div>
              </article>
            ))}
          </div>
        </div>
      </div>
    </section>
  );
}
