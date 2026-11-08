"use client";

import { BrandMark } from "@/components/brand-mark";

import { useRef, useState } from "react";
import Link from "next/link";
import { motion, useReducedMotion } from "framer-motion";
import { cn } from "@/lib/utils";
import { ArrowRight, Check, Minus, ShieldCheck, X } from "lucide-react";

/* ────────────────────────────────────────────────────────────────────────────
   Accurate Capability Matrix
   ──────────────────────────────────────────────────────────────────────────── */

type CellStatus = "yes" | "no" | "partial" | "price";

type CellValue = {
  kind: CellStatus;
  label: string;
  detail?: string;
};

type CapabilityRow = {
  name: string;
  hint: string;
  us: CellValue;
  them: [CellValue, CellValue, CellValue, CellValue];
};

type RivalInfo = {
  name: string;
  tag: string;
  source: string;
  icon: React.ReactNode;
};

const MEETING_FLOW_MARK = (
  <BrandMark
    alt=""
    size={32}
    className="size-8 shrink-0 object-contain"
  />
);

const RIVALS: RivalInfo[] = [
  {
    name: "Cluely",
    source: "https://cluely.com/pricing",
    tag: "Meeting AI",
    icon: (
      <span className="flex size-8 shrink-0 items-center justify-center rounded-xl bg-[linear-gradient(180deg,#5b6cf9_0%,#3b46e0_100%)] text-white shadow-[0_2px_8px_rgba(79,70,229,0.28)] outline-1 -outline-offset-1 outline-white/15">
        <svg viewBox="0 0 14 14" fill="currentColor" className="size-4.5" aria-hidden="true">
          <path
            fillRule="evenodd"
            clipRule="evenodd"
            d="M11.9497 2.05026C9.21608 -0.683418 4.78393 -0.683418 2.05026 2.05026C-0.683418 4.78393 -0.683418 9.21608 2.05026 11.9497C4.78393 14.6834 9.21608 14.6834 11.9497 11.9497C14.6834 9.21608 14.6834 4.78393 11.9497 2.05026ZM3.17804 3.17804C5.28885 1.06723 8.71116 1.06723 10.822 3.17804C12.9328 5.28885 12.9328 8.71116 10.822 10.822C10.5853 11.0586 10.3323 11.2687 10.0664 11.4522L10.0701 11.4485C8.30532 9.68373 8.30532 6.82247 10.0701 5.05769L10.3207 4.80707L9.19293 3.67929L8.94232 3.92991C7.17754 5.69469 4.31627 5.69469 2.55149 3.92991L2.54779 3.93361C2.73135 3.66773 2.94144 3.41465 3.17804 3.17804ZM3.78324 11.3445C5.18177 12.3827 6.96794 12.6587 8.57252 12.1724C7.56099 10.964 7.08953 9.4567 7.15811 7.96969L3.78324 11.3445ZM1.82764 5.42748C3.03602 6.43901 4.5433 6.91047 6.03031 6.84189L2.65546 10.2168C1.61726 8.81823 1.34132 7.03206 1.82764 5.42748Z"
          />
        </svg>
      </span>
    ),
  },
  {
    name: "Final Round AI",
    source: "https://www.finalroundai.com/",
    tag: "Interview copilot",
    icon: (
      <span className="flex size-8 shrink-0 items-center justify-center rounded-xl bg-[#141519] shadow-[0_2px_8px_rgba(0,0,0,0.4)] outline-1 -outline-offset-1 outline-white/12">
        <svg viewBox="0 0 64 56" fill="none" className="size-4.5" aria-hidden="true">
          <path
            d="M60 44H20.16C17.68 44 15.31 44.98 13.55 46.74L6.14 54.15C3.89 56.4 0 54.81 0 51.62V7.14C0 3.15 3.23 0 7.23 0H60C63.19 0 64.78 3.85 62.53 6.1L50.31 18.28C48.23 20.35 48.23 23.73 50.31 25.81L62.53 37.99C64.79 40.24 63.19 44 60 44Z"
            fill="#FF4800"
          />
          <path
            d="M19.1 12.2H23.14L30.75 32.52H26.4L24.97 28.4H17.05L15.62 32.52H11.53L19.1 12.2ZM18.2 25.12H23.82L21.02 17.1L18.21 25.12H18.2Z"
            fill="#FFFFFF"
          />
          <path d="M38.62 32.52H34.6V12.2H38.62V32.52Z" fill="#FFFFFF" />
        </svg>
      </span>
    ),
  },
  {
    name: "LockedIn AI",
    source: "https://www.lockedinai.com/pricing",
    tag: "Interview copilot",
    icon: (
      <span className="flex size-8 shrink-0 items-center justify-center rounded-xl bg-[#0A1019] shadow-[0_2px_8px_rgba(0,0,0,0.45)] outline-1 -outline-offset-1 outline-white/12">
        <svg viewBox="305 351 567 568" fill="none" className="size-4.5" aria-hidden="true">
          <path
            d="M460.654 648.892H418.754C425.657 731.556 491.61 797.516 574.281 804.418V762.519C574.281 754.707 580.644 748.315 588.484 748.315C596.324 748.315 602.687 754.707 602.687 762.519V804.418C685.35 797.544 751.339 731.584 758.213 648.892H716.314C708.473 648.892 702.11 642.501 702.11 634.689C702.11 626.877 708.473 620.486 716.314 620.486H758.213C751.339 537.815 685.35 471.862 602.687 464.96V506.859C602.687 514.671 596.324 521.063 588.484 521.063C580.644 521.063 574.281 514.671 574.281 506.859V464.96C491.61 471.806 425.657 537.766 418.754 620.486H460.654C468.466 620.486 474.857 626.877 474.857 634.689C474.857 642.501 468.466 648.892 460.654 648.892ZM588.484 592.079C611.976 592.079 631.094 611.19 631.094 634.689C631.094 658.181 611.976 677.299 588.484 677.299C564.985 677.299 545.874 658.181 545.874 634.689C545.874 611.19 564.985 592.079 588.484 592.079Z"
            fill="#FFFFFF"
          />
          <path
            d="M574.281 634.689C574.281 626.842 580.637 620.486 588.484 620.486C596.331 620.486 602.687 626.842 602.687 634.689C602.687 642.536 596.331 648.892 588.484 648.892C580.637 648.892 574.281 642.536 574.281 634.689Z"
            fill="#06b6d4"
          />
          <path
            d="M574.281 832.825C475.994 825.837 397.336 747.208 390.348 648.892H305.128C312.343 794.164 428.953 910.801 574.281 918.045V832.825Z"
            fill="#FFFFFF"
          />
          <path
            d="M602.687 436.553C700.974 443.541 779.632 522.171 786.62 620.486H871.84C864.596 475.214 747.987 358.577 602.687 351.333V436.553Z"
            fill="#FFFFFF"
          />
          <path
            d="M786.62 648.892C779.632 747.208 701.002 825.837 602.687 832.825V918.045C747.959 910.83 864.596 794.192 871.84 648.892H786.62Z"
            fill="#FFFFFF"
          />
          <path
            d="M390.348 620.486C397.336 522.171 475.965 443.541 574.281 436.553V351.333C429.038 358.548 312.343 475.158 305.128 620.486H390.348Z"
            fill="#FFFFFF"
          />
        </svg>
      </span>
    ),
  },
  {
    name: "Otter.ai",
    source: "https://otter.ai/pricing",
    tag: "Meeting transcription",
    icon: (
      <span className="flex size-8 shrink-0 items-center justify-center rounded-xl bg-[#144fff] text-white shadow-[0_2px_8px_rgba(20,79,255,0.3)] outline-1 -outline-offset-1 outline-white/15">
        <svg viewBox="0 0 57 22" fill="currentColor" className="w-5 h-auto" aria-hidden="true">
          <path
            fillRule="evenodd"
            clipRule="evenodd"
            d="M36.1707 0.304565C34.6356 0.304565 33.3867 1.55337 33.3867 3.08845V18.7112C33.3867 20.2463 34.6356 21.4951 36.1707 21.4951C37.7058 21.4951 38.9546 20.2463 38.9546 18.7112V3.08845C38.9546 1.55337 37.7058 0.304565 36.1707 0.304565Z"
          />
          <path
            fillRule="evenodd"
            clipRule="evenodd"
            d="M30.3725 3.08857C30.3725 1.55349 29.1237 0.304688 27.5886 0.304688C26.0535 0.304688 24.8047 1.55349 24.8047 3.08857V18.7113C24.8047 20.2464 26.0535 21.4952 27.5886 21.4952C29.1237 21.4952 30.3725 20.2464 30.3725 18.7113V3.08857Z"
          />
          <path
            fillRule="evenodd"
            clipRule="evenodd"
            d="M44.7468 7.35156C43.2117 7.35156 41.9629 8.60037 41.9629 10.1354V11.9747C41.9629 13.5098 43.2117 14.7586 44.7468 14.7586C46.2819 14.7586 47.5307 13.5098 47.5307 11.9747V10.1354C47.5307 8.60037 46.2819 7.35156 44.7468 7.35156Z"
          />
          <path
            fillRule="evenodd"
            clipRule="evenodd"
            d="M53.323 4.28906C51.7879 4.28906 50.5391 5.53787 50.5391 7.07295V14.7305C50.5391 16.2655 51.7879 17.5144 53.323 17.5144C54.8581 17.5144 56.1069 16.2655 56.1069 14.7305V7.07295C56.1069 5.53787 54.8581 4.28906 53.323 4.28906Z"
          />
          <path d="M10.8996 0C4.88799 0 0 4.8915 0 10.8994C0 16.9073 4.89156 21.7989 10.8996 21.7989C16.9075 21.7989 21.7991 16.9073 21.7991 10.8994C21.7991 4.8915 16.9075 0 10.8996 0ZM10.9103 16.4887C7.78999 16.4887 5.24938 13.9481 5.24938 10.8279C5.24938 7.7076 7.78999 5.16702 10.9103 5.16702C14.0306 5.16702 16.5712 7.7076 16.5712 10.8279C16.5712 13.9481 14.0306 16.4887 10.9103 16.4887Z" />
        </svg>
      </span>
    ),
  },
];

const CAPABILITIES: CapabilityRow[] = [
  {
    name: "Works on every call",
    hint: "Sales, client & interviews",
    us: { kind: "yes", label: "Every call" },
    them: [
      { kind: "yes", label: "All calls" },
      { kind: "partial", label: "Interviews" },
      { kind: "partial", label: "Interviews" },
      { kind: "yes", label: "Meetings" },
    ],
  },
  {
    name: "Real-time answers",
    hint: "Live in-call responses",
    us: { kind: "yes", label: "Live HUD" },
    them: [
      { kind: "yes", label: "Yes" },
      { kind: "yes", label: "Yes" },
      { kind: "yes", label: "Yes" },
      { kind: "partial", label: "AI Chat" },
    ],
  },
  {
    name: "Screen-share stealth",
    hint: "OS-level capture exclusion",
    us: { kind: "yes", label: "Free & paid" },
    them: [
      { kind: "partial", label: "$149.99/mo tier" },
      { kind: "partial", label: "Paid only" },
      { kind: "partial", label: "Desktop only" },
      { kind: "no", label: "Visible" },
    ],
  },
  {
    name: "No meeting bots",
    hint: "Direct system audio",
    us: { kind: "yes", label: "Bot-free" },
    them: [
      { kind: "yes", label: "Yes" },
      { kind: "yes", label: "Yes" },
      { kind: "yes", label: "Yes" },
      { kind: "partial", label: "App or bot" },
    ],
  },
  {
    name: "On-device Whisper",
    hint: "Optional 100% local mode",
    us: { kind: "yes", label: "Included" },
    them: [
      { kind: "partial", label: "Not stated" },
      { kind: "partial", label: "Not stated" },
      { kind: "partial", label: "Not stated" },
      { kind: "partial", label: "Not stated" },
    ],
  },
  {
    name: "Screen & code context",
    hint: "Resume, documents & active window",
    us: { kind: "yes", label: "Screen & code" },
    them: [
      { kind: "yes", label: "Screen" },
      { kind: "yes", label: "Screen & code" },
      { kind: "partial", label: "Coding support" },
      { kind: "no", label: "None" },
    ],
  },
  {
    name: "Starting price",
    hint: "Published entry paid plan; billing varies",
    us: {
      kind: "price",
      label: "$9.99 / mo",
      detail: "Free plan included",
    },
    them: [
      { kind: "price", label: "$19.99 / mo", detail: "Pro · monthly" },
      { kind: "price", label: "From $25 / mo", detail: "Billing varies · live requires Pro" },
      { kind: "price", label: "See plans", detail: "Price depends on selected plan" },
      { kind: "price", label: "$16.99 / mo", detail: "Pro · monthly · free plan available" },
    ],
  },
];

/* ────────────────────────────────────────────────────────────────────────────
   Cell Value Spec Label (Cohesive Brand + Neutral/Status Hierarchy)
   ──────────────────────────────────────────────────────────────────────────── */

function CellSpec({
  cell,
  isUs,
}: {
  cell: CellValue;
  isUs?: boolean;
}) {
  if (cell.kind === "price") {
    return (
      <div className="flex flex-col items-start gap-1">
        <span
          className={`tabular-nums font-display text-base sm:text-lg font-bold tracking-tight ${
            isUs ? "text-white [html[data-theme=light]_&]:text-[#FF5500]" : "text-zinc-200 [html[data-theme=light]_&]:text-[#171717]"
          }`}
        >
          {cell.label}
        </span>
        {cell.detail ? (
          <span
            className={
              isUs
                ? "inline-flex items-center rounded-full border border-brand-400/25 bg-brand-400/10 px-2 py-0.5 text-[10.5px] font-semibold text-brand-300 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.08)] [html[data-theme=light]_&]:border-brand-500/20 [html[data-theme=light]_&]:bg-brand-50 [html[data-theme=light]_&]:text-brand-600"
                : "text-[11px] sm:text-xs leading-snug text-zinc-400 [html[data-theme=light]_&]:text-[#52525B]"
            }
          >
            {cell.detail}
          </span>
        ) : null}
      </div>
    );
  }

  if (isUs) {
    return (
      <span className="inline-flex items-center gap-2 text-[12.5px] sm:text-[13.5px] font-semibold leading-snug text-zinc-100 [html[data-theme=light]_&]:text-[#171717]">
        <span className="flex size-4.5 shrink-0 items-center justify-center rounded-full border border-brand-400/35 bg-gradient-to-b from-brand-400/25 via-brand-500/15 to-transparent text-brand-300 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.25),0_0_10px_rgba(255,85,0,0.25)] [html[data-theme=light]_&]:border-brand-500/40 [html[data-theme=light]_&]:bg-brand-50 [html[data-theme=light]_&]:text-brand-600 [html[data-theme=light]_&]:shadow-xs">
          <Check className="size-2.5 sm:size-3" strokeWidth={3} aria-hidden="true" />
        </span>
        <span className="min-w-0">{cell.label}</span>
      </span>
    );
  }

  if (cell.kind === "yes") {
    return (
      <span className="inline-flex items-center gap-2 text-[12.5px] sm:text-[13.5px] font-medium leading-snug text-zinc-200 [html[data-theme=light]_&]:text-[#171717]">
        <span className="flex size-4.5 shrink-0 items-center justify-center rounded-full border border-emerald-500/25 bg-emerald-500/10 text-emerald-400 [html[data-theme=light]_&]:border-emerald-600/25 [html[data-theme=light]_&]:bg-emerald-50 [html[data-theme=light]_&]:text-emerald-700">
          <Check className="size-2.5 sm:size-3" strokeWidth={2.75} aria-hidden="true" />
        </span>
        <span className="min-w-0">{cell.label}</span>
      </span>
    );
  }

  if (cell.kind === "partial") {
    return (
      <span className="inline-flex items-center gap-2 text-[12px] sm:text-[13px] font-normal leading-snug text-zinc-400 [html[data-theme=light]_&]:text-[#52525B]">
        <span className="flex size-4.5 shrink-0 items-center justify-center rounded-full border border-amber-500/25 bg-amber-500/10 text-amber-400 [html[data-theme=light]_&]:border-amber-600/25 [html[data-theme=light]_&]:bg-amber-50 [html[data-theme=light]_&]:text-amber-700">
          <Minus className="size-2.5 sm:size-3" strokeWidth={2.75} aria-hidden="true" />
        </span>
        <span className="min-w-0">{cell.label}</span>
      </span>
    );
  }

  return (
    <span className="inline-flex items-center gap-2 text-[12px] sm:text-[13px] font-normal leading-snug text-zinc-500 [html[data-theme=light]_&]:text-[#71717A]">
      <span className="flex size-4.5 shrink-0 items-center justify-center rounded-full border border-white/[0.08] bg-white/[0.03] text-zinc-500 [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-black/[0.03] [html[data-theme=light]_&]:text-[#71717A]">
        <X className="size-2.5 sm:size-3" strokeWidth={2.25} aria-hidden="true" />
      </span>
      <span className="min-w-0">{cell.label}</span>
    </span>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Comparison Sub-Components
   ──────────────────────────────────────────────────────────────────────────── */

function ComparisonHeader() {
  return (
    <div className="mf-enter flex flex-col items-center text-center lg:items-end lg:text-left gap-6 lg:flex-row lg:justify-between">
      <div className="mx-auto max-w-2xl lg:mx-0">
        {/* Same type and brand gradient as SectionHeading, so every section title matches. */}
        <h2 className="font-display text-[clamp(2.35rem,6.8vw,3.6rem)] font-extrabold leading-[1.08] tracking-[-0.03em] text-balance text-ink">
          Built for every call, <span className="text-gradient-brand">not just interviews</span>
        </h2>
        <p className="mt-3.5 sm:mt-5 max-w-[56ch] mx-auto lg:mx-0 text-[15px] sm:text-base leading-relaxed text-ink-secondary">
          Live, private answers across every meeting—with screen-share stealth included on the free plan.
        </p>
      </div>
      <div
        aria-label="Comparison status legend"
        className="flex flex-wrap items-center justify-center gap-x-4 gap-y-2 text-[11.5px] font-medium text-zinc-400 [html[data-theme=light]_&]:text-[#52525B] lg:justify-start lg:pb-1"
      >
        <span className="inline-flex items-center gap-1.5">
          <span className="flex size-3.5 items-center justify-center rounded-full border border-emerald-500/30 bg-emerald-500/10 text-emerald-400 [html[data-theme=light]_&]:border-emerald-600/30 [html[data-theme=light]_&]:bg-emerald-50 [html[data-theme=light]_&]:text-emerald-700">
            <Check className="size-2" strokeWidth={3} aria-hidden="true" />
          </span>
          Included
        </span>
        <span className="inline-flex items-center gap-1.5">
          <span className="flex size-3.5 items-center justify-center rounded-full border border-amber-500/30 bg-amber-500/10 text-amber-400 [html[data-theme=light]_&]:border-amber-600/30 [html[data-theme=light]_&]:bg-amber-50 [html[data-theme=light]_&]:text-amber-700">
            <Minus className="size-2" strokeWidth={3} aria-hidden="true" />
          </span>
          Limited
        </span>
        <span className="inline-flex items-center gap-1.5">
          <span className="flex size-3.5 items-center justify-center rounded-full border border-white/[0.1] bg-white/[0.04] text-zinc-500 [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-black/[0.03] [html[data-theme=light]_&]:text-[#71717A]">
            <X className="size-2" strokeWidth={2.5} aria-hidden="true" />
          </span>
          Not available
        </span>
      </div>
    </div>
  );
}

function ComparisonDesktopTable({ startingPrice }: { startingPrice: string }) {
  return (
    <div
      data-compare-table
      className="group/matrix relative mt-10 hidden overflow-hidden rounded-2xl border border-white/[0.08] bg-gradient-to-b from-[#0c0d12]/85 via-[#08080b]/75 to-[#050507]/90 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.08),0_20px_50px_-12px_rgba(0,0,0,0.7)] backdrop-blur-xl lg:block [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-[0_12px_40px_rgba(0,0,0,0.05)]"
    >
      {/* Specular hairline across top edge of glass */}
      <div
        aria-hidden="true"
        className="pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-transparent via-white/[0.22] to-transparent [html[data-theme=light]_&]:via-black/[0.08]"
      />

      <div className="relative">
        <table className="relative z-10 w-full table-fixed border-collapse text-left">
          <caption className="sr-only">
            Feature and pricing comparison between Meeting Flow, Cluely, Final Round AI, LockedIn AI, and Otter or Fireflies
          </caption>
          <colgroup>
            <col className="w-[22%]" />
            <col className="w-[18%]" />
            <col className="w-[15%]" />
            <col className="w-[15%]" />
            <col className="w-[15%]" />
            <col className="w-[15%]" />
          </colgroup>
          <thead>
            <tr className="border-b border-white/[0.08] bg-white/[0.02] [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-black/[0.015]">
              <th
                scope="col"
                className="pb-6 ps-6 pe-4 pt-6 align-bottom"
              >
                <span className="block font-display text-xs font-semibold uppercase tracking-[0.08em] text-zinc-400 [html[data-theme=light]_&]:text-[#71717A]">
                  Capability
                </span>
              </th>
              <th
                scope="col"
                className="relative border-x border-brand-400/20 bg-gradient-to-b from-brand-500/[0.08] via-brand-500/[0.025] to-transparent px-4 py-6 align-bottom [html[data-theme=light]_&]:border-brand-400/30 [html[data-theme=light]_&]:from-brand-100/50 [html[data-theme=light]_&]:via-brand-50/25"
              >
                {/* Subtle top amber hairline shine */}
                <div
                  aria-hidden="true"
                  className="pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-brand-400/0 via-brand-400/50 to-brand-400/0"
                />
                <div className="flex flex-col items-start gap-2.5">
                  <div className="relative flex size-8 shrink-0 items-center justify-center rounded-xl border border-brand-400/30 bg-gradient-to-b from-brand-400/20 via-brand-500/10 to-transparent p-1 shadow-[0_2px_10px_rgba(255,85,0,0.2),inset_0_1px_0_0_rgba(255,255,255,0.2)]">
                    {MEETING_FLOW_MARK}
                  </div>
                  <div>
                    <span className="block font-display text-sm font-bold tracking-[-0.015em] text-white [html[data-theme=light]_&]:text-[#171717]">
                      Meeting Flow
                    </span>
                    <span className="mt-0.5 inline-block text-xs font-semibold text-brand-300 [html[data-theme=light]_&]:text-brand-600">
                      All-call AI copilot
                    </span>
                  </div>
                </div>
              </th>
              {RIVALS.map((rival) => (
                <th
                  key={rival.name}
                  scope="col"
                  className="px-4 py-6 align-bottom"
                >
                  <div className="flex flex-col items-start gap-2.5">
                    <div className="flex size-8 shrink-0 items-center justify-center rounded-xl border border-white/[0.08] bg-white/[0.03] p-1 [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-black/[0.03]">
                      {rival.icon}
                    </div>
                    <div>
                      <span className="block font-display text-[13.5px] font-semibold tracking-[-0.015em] text-zinc-100 [html[data-theme=light]_&]:text-[#171717]">
                        <a
                          href={rival.source}
                          target="_blank"
                          rel="noopener noreferrer"
                          className="underline decoration-white/20 underline-offset-4 hover:decoration-white/60 [html[data-theme=light]_&]:decoration-black/20 [html[data-theme=light]_&]:hover:decoration-black/60 transition-colors"
                        >
                          {rival.name}
                        </a>
                      </span>
                      <span className="mt-0.5 block text-[11.5px] font-normal text-zinc-400 [html[data-theme=light]_&]:text-[#71717A]">
                        {rival.tag}
                      </span>
                    </div>
                  </div>
                </th>
              ))}
            </tr>
          </thead>
          <tbody className="divide-y divide-white/[0.05] [html[data-theme=light]_&]:divide-black/[0.06]">
            {CAPABILITIES.map((row) => {
              const isPrice = row.name === "Starting price";
              const formattedRow = isPrice
                ? { ...row, us: { ...row.us, label: `${startingPrice} / mo` } }
                : row;

              return (
                <tr
                  key={row.name}
                  className={cn(
                    "group/row transition-colors duration-150 ease-out hover:bg-white/[0.03] [html[data-theme=light]_&]:hover:bg-brand-50/40",
                    isPrice && "bg-white/[0.015] [html[data-theme=light]_&]:bg-brand-50/20",
                  )}
                >
                  <th
                    scope="row"
                    className="py-4.5 ps-6 pe-4 align-middle font-normal"
                  >
                    <div className="text-[13.5px] font-semibold leading-snug text-zinc-100 [html[data-theme=light]_&]:text-[#171717]">
                      {row.name}
                    </div>
                    <div className="mt-0.5 text-[11.5px] text-zinc-400 leading-relaxed [html[data-theme=light]_&]:text-[#71717A]">
                      {row.hint}
                    </div>
                  </th>

                  <td
                    className={cn(
                      "border-x border-brand-400/15 px-4 align-middle transition-colors duration-150 group-hover/row:bg-brand-500/[0.06] [html[data-theme=light]_&]:border-brand-400/30 [html[data-theme=light]_&]:group-hover/row:bg-brand-100/60",
                      isPrice
                        ? "bg-gradient-to-b from-brand-500/[0.07] to-brand-500/[0.03] py-5 border-brand-400/25 [html[data-theme=light]_&]:from-brand-100/50 [html[data-theme=light]_&]:to-brand-50/25"
                        : "bg-gradient-to-b from-brand-500/[0.035] to-brand-500/[0.015] py-4.5 [html[data-theme=light]_&]:from-brand-50/40 [html[data-theme=light]_&]:to-brand-50/10",
                    )}
                  >
                    <CellSpec cell={formattedRow.us} isUs />
                  </td>

                  {formattedRow.them.map((cell, j) => (
                    <td key={RIVALS[j].name} className="px-4 py-4.5 align-middle">
                      <CellSpec cell={cell} />
                    </td>
                  ))}
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
    </div>
  );
}

function ComparisonMobileCards({ startingPrice }: { startingPrice: string }) {
  const [selected, setSelected] = useState(0);
  const pillContainerRef = useRef<HTMLDivElement>(null);
  const pillRefs = useRef<(HTMLButtonElement | null)[]>([]);
  const shouldReduceMotion = useReducedMotion();

  const rival = RIVALS[selected];
  const priceRow = CAPABILITIES.find((r) => r.name === "Starting price");
  const rivalPrice = priceRow?.them[selected] ?? { kind: "price", label: "See plans" };
  const featureRows = CAPABILITIES.filter((r) => r.name !== "Starting price");

  return (
    <div className="mt-8 lg:hidden">
      {/* Competitor selector pills with sliding active indicator */}
      <div
        ref={pillContainerRef}
        className="mb-4 flex items-center gap-2 overflow-x-auto pb-1.5 pt-1 -mx-4 px-4 sm:mx-0 sm:px-0 sm:flex-wrap [-ms-overflow-style:none] [scrollbar-width:none] [&::-webkit-scrollbar]:hidden"
        role="tablist"
        aria-label="Compare with competitor"
      >
        {RIVALS.map((item, i) => {
          const isActive = selected === i;
          return (
            <button
              key={item.name}
              ref={(el) => {
                pillRefs.current[i] = el;
              }}
              type="button"
              role="tab"
              aria-selected={isActive}
              onClick={() => {
                setSelected(i);
                const container = pillContainerRef.current;
                const pill = pillRefs.current[i];
                if (container && pill) {
                  const targetLeft = pill.offsetLeft - container.clientWidth / 2 + pill.offsetWidth / 2;
                  container.scrollTo({
                    left: Math.max(0, targetLeft),
                    behavior: "smooth",
                  });
                }
              }}
              className={cn(
                "relative inline-flex shrink-0 items-center justify-center rounded-full px-3.5 py-1.5 text-xs font-semibold tracking-[-0.01em] transition-[color,transform] duration-150 ease-out cursor-pointer select-none active:scale-[0.96] sm:px-4 sm:py-2 sm:text-[13px]",
                isActive
                  ? "text-white [html[data-theme=light]_&]:text-[#171717]"
                  : "text-zinc-400 hover:text-white [html[data-theme=light]_&]:text-[#71717A] [html[data-theme=light]_&]:hover:text-[#171717]"
              )}
            >
              {/* Subtle idle border & fill */}
              <span className="absolute inset-0 rounded-full border border-white/[0.08] bg-white/[0.03] transition-colors duration-150 hover:border-white/20 hover:bg-white/[0.06] [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-black/[0.03] [html[data-theme=light]_&]:hover:border-black/[0.15] [html[data-theme=light]_&]:hover:bg-black/[0.06]" />

              {/* Physical sliding active pill indicator */}
              {isActive && (
                <motion.span
                  layoutId="activeComparisonRivalPill"
                  className="absolute inset-0 rounded-full border border-white/20 bg-gradient-to-b from-white/[0.12] to-white/[0.04] shadow-[0_2px_12px_rgba(0,0,0,0.5),inset_0_1px_0_0_rgba(255,255,255,0.18)] backdrop-blur-md [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:shadow-[0_2px_8px_rgba(0,0,0,0.08),0_1px_2px_rgba(0,0,0,0.04)]"
                  transition={
                    shouldReduceMotion
                      ? { duration: 0 }
                      : {
                          type: "spring",
                          stiffness: 420,
                          damping: 32,
                        }
                  }
                />
              )}

              {/* Label text placed above the sliding indicator */}
              <span className="relative z-10">vs {item.name}</span>
            </button>
          );
        })}
      </div>

      {/* 3-Column side-by-side comparison table with refined liquid glass vibe */}
      <div className="relative overflow-hidden rounded-2xl border border-white/[0.08] bg-gradient-to-b from-[#0c0d12]/85 via-[#08080b]/75 to-[#050507]/90 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.08),0_16px_36px_-8px_rgba(0,0,0,0.65)] backdrop-blur-xl [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-[0_12px_40px_rgba(0,0,0,0.05)]">
        {/* Specular hairline on mobile */}
        <div
          aria-hidden="true"
          className="pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-transparent via-white/[0.22] to-transparent [html[data-theme=light]_&]:via-black/[0.08]"
        />

        <table className="w-full table-fixed border-collapse text-left">
          <colgroup>
            <col className="w-[30%] sm:w-[28%]" />
            <col className="w-[36%] sm:w-[36%]" />
            <col className="w-[34%] sm:w-[36%]" />
          </colgroup>
          <thead>
            <tr className="border-b border-white/[0.08] bg-white/[0.02] [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-black/[0.015]">
              <th scope="col" className="p-2.5 sm:p-4 align-bottom">
                <span className="block font-display text-[11px] font-semibold uppercase tracking-[0.08em] text-zinc-400 [html[data-theme=light]_&]:text-[#71717A]">
                  Capability
                </span>
              </th>
              <th scope="col" className="relative border-x border-brand-400/20 bg-gradient-to-b from-brand-500/[0.08] via-brand-500/[0.03] to-transparent p-2.5 sm:p-4 align-bottom [html[data-theme=light]_&]:border-brand-400/30 [html[data-theme=light]_&]:from-brand-100/50 [html[data-theme=light]_&]:via-brand-50/25">
                <div
                  aria-hidden="true"
                  className="pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-brand-400/0 via-brand-400/40 to-brand-400/0"
                />
                <div className="flex flex-col items-start gap-2">
                  <div className="flex items-center gap-2">
                    <div className="flex size-7 items-center justify-center rounded-lg border border-brand-400/25 bg-gradient-to-b from-brand-400/20 to-brand-500/10 p-0.5 shadow-[0_2px_8px_rgba(255,85,0,0.15)]">
                      {MEETING_FLOW_MARK}
                    </div>
                    <div>
                      <span className="block font-display text-[13.5px] font-bold text-white [html[data-theme=light]_&]:text-[#171717] leading-tight">Meeting Flow</span>
                      <span className="block text-[10.5px] font-semibold text-brand-300 [html[data-theme=light]_&]:text-brand-600">All-call AI</span>
                    </div>
                  </div>
                  <div className="mt-1">
                    <div className="flex items-baseline gap-1">
                      <span className="font-display text-base sm:text-lg font-bold tracking-tight text-white [html[data-theme=light]_&]:text-[#171717]">{startingPrice}</span>
                      <span className="text-[11px] text-zinc-400 [html[data-theme=light]_&]:text-[#71717A]">/ mo</span>
                    </div>
                    <span className="inline-block mt-0.5 rounded-full border border-brand-400/25 bg-brand-400/10 px-1.5 py-0.5 text-[9.5px] font-semibold text-brand-300 [html[data-theme=light]_&]:border-brand-500/30 [html[data-theme=light]_&]:bg-brand-50 [html[data-theme=light]_&]:text-brand-600 leading-tight">Free tier included</span>
                  </div>
                </div>
              </th>
              <th scope="col" className="p-2.5 sm:p-4 align-bottom">
                <motion.div
                  key={`rival-hdr-${selected}`}
                  initial={shouldReduceMotion ? false : { opacity: 0, y: 3 }}
                  animate={{ opacity: 1, y: 0 }}
                  transition={{ duration: 0.16, ease: [0.23, 1, 0.32, 1] }}
                  className="flex flex-col items-start gap-2"
                >
                  <div className="flex items-center gap-2">
                    <div className="flex size-7 shrink-0 items-center justify-center rounded-lg border border-white/[0.08] bg-white/[0.03] p-0.5 [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-black/[0.03]">
                      {rival.icon}
                    </div>
                    <div className="min-w-0">
                      <a href={rival.source} target="_blank" rel="noopener noreferrer" className="block font-display text-[13.5px] font-bold text-white [html[data-theme=light]_&]:text-[#171717] leading-tight hover:underline truncate">
                        {rival.name}
                      </a>
                      <span className="block text-[10.5px] text-zinc-400 [html[data-theme=light]_&]:text-[#71717A] truncate">{rival.tag}</span>
                    </div>
                  </div>
                  <div className="mt-1">
                    <div className="flex items-baseline gap-1">
                      <span className="font-display text-base sm:text-lg font-bold tracking-tight text-white [html[data-theme=light]_&]:text-[#171717]">
                        {rivalPrice.label}
                      </span>
                    </div>
                    {rivalPrice.detail ? (
                      <span className="block text-[10.5px] text-zinc-400 [html[data-theme=light]_&]:text-[#71717A] leading-tight truncate">{rivalPrice.detail}</span>
                    ) : null}
                  </div>
                </motion.div>
              </th>
            </tr>
          </thead>
          <tbody className="divide-y divide-white/[0.05] [html[data-theme=light]_&]:divide-black/[0.06]">
            {featureRows.map((row) => (
              <tr key={row.name} className="transition-colors duration-150 hover:bg-white/[0.02] [html[data-theme=light]_&]:hover:bg-brand-50/40">
                <th scope="row" className="p-2.5 sm:p-4 align-top font-normal">
                  <span className="block text-[12px] sm:text-[13px] font-semibold text-zinc-100 [html[data-theme=light]_&]:text-[#171717] leading-snug">
                    {row.name}
                  </span>
                  <span className="mt-0.5 block text-[10.5px] sm:text-[11px] text-zinc-400 [html[data-theme=light]_&]:text-[#71717A] leading-tight">
                    {row.hint}
                  </span>
                </th>
                <td className="border-x border-brand-400/15 bg-gradient-to-b from-brand-500/[0.035] to-brand-500/[0.015] p-2.5 sm:p-4 align-top [html[data-theme=light]_&]:border-brand-400/30 [html[data-theme=light]_&]:from-brand-50/40 [html[data-theme=light]_&]:to-brand-50/10">
                  <CellSpec cell={row.us} isUs />
                </td>
                <td className="p-2.5 sm:p-4 align-top">
                  <motion.div
                    key={`rival-cell-${row.name}-${selected}`}
                    initial={shouldReduceMotion ? false : { opacity: 0, y: 3 }}
                    animate={{ opacity: 1, y: 0 }}
                    transition={{ duration: 0.16, ease: [0.23, 1, 0.32, 1] }}
                  >
                    <CellSpec cell={row.them[selected]} />
                  </motion.div>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  );
}

function ComparisonFooter() {
  return (
    <div
      data-compare-footer
      className="mt-8 flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between"
    >
      <div className="flex items-center gap-2 text-xs text-ink-secondary">
        <ShieldCheck className="size-3.5 shrink-0 text-brand-300 [html[data-theme=light]_&]:text-brand-600" strokeWidth={1.75} aria-hidden="true" />
        <p>
          Checked against official pages on 17 October 2026. Prices are in USD; billing periods and limits vary. “Not stated” means the source did not confirm it.
        </p>
      </div>
      <div className="flex shrink-0 flex-wrap items-center gap-x-2 sm:justify-end">
        <Link
          href="/compare"
          className="group inline-flex min-h-11 items-center gap-1.5 rounded-lg py-1.5 ps-2.5 pe-2 text-sm font-semibold text-brand-300 transition-[color,scale] duration-150 ease-out hover:text-brand-200 [html[data-theme=light]_&]:text-brand-600 [html[data-theme=light]_&]:hover:text-brand-700 active:scale-[0.96]"
        >
          <span>See every comparison</span>
          <ArrowRight className="size-3.5 transition-transform duration-150 ease-out group-hover:translate-x-0.5" strokeWidth={2} aria-hidden="true" />
        </Link>
        <Link
          href="/pricing"
          className="group inline-flex min-h-11 items-center gap-1.5 rounded-lg py-1.5 ps-2.5 pe-2 text-sm font-semibold text-ink-secondary transition-[color,scale] duration-150 ease-out hover:text-white [html[data-theme=light]_&]:hover:text-[#171717] active:scale-[0.96]"
        >
          <span>Compare plans</span>
        </Link>
      </div>
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Comparison Component
   ──────────────────────────────────────────────────────────────────────────── */

export function Comparison({ startingPrice }: { startingPrice: string }) {
  return (
    <section
      id="compare"
      className="mf-seam relative isolate overflow-hidden scroll-mt-24 border-b border-white/[0.05] bg-[#000000] px-4 py-16 sm:px-6 md:px-10 lg:py-24 [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-[#FFF7ED]"
    >
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="absolute left-1/2 top-0 h-[420px] w-[860px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.07),transparent_70%)]" />
        <div className="absolute inset-0 bg-lattice opacity-20" />
      </div>

      <div className="mx-auto max-w-content">
        <ComparisonHeader />
        <ComparisonDesktopTable startingPrice={startingPrice} />
        <ComparisonMobileCards startingPrice={startingPrice} />
        <ComparisonFooter />
      </div>
    </section>
  );
}



