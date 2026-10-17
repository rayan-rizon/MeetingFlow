"use client";

import { useState } from "react";
import Image from "next/image";
import Link from "next/link";
import { ArrowRight, Check, ChevronDown, Minus, ShieldCheck, X } from "lucide-react";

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
  <Image
    src="/logo.svg"
    alt=""
    width={32}
    height={32}
    unoptimized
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
      <div className="flex flex-col items-start gap-0.5">
        <span
          className={`tabular-nums font-display text-lg font-semibold tracking-[-0.02em] ${
            isUs ? "text-brand-300" : "text-ink"
          }`}
        >
          {cell.label}
        </span>
        {cell.detail ? (
          <span
            className={`text-xs leading-snug ${
              isUs ? "font-medium text-brand-200" : "text-ink-secondary"
            }`}
          >
            {cell.detail}
          </span>
        ) : null}
      </div>
    );
  }

  if (isUs) {
    return (
      <span className="inline-flex items-center gap-2.5 text-[13.5px] font-semibold leading-snug text-ink">
        <span className="flex size-5 shrink-0 items-center justify-center rounded-full bg-brand-400/15 text-brand-300">
          <Check className="size-3" strokeWidth={2.75} aria-hidden="true" />
        </span>
        <span>{cell.label}</span>
      </span>
    );
  }

  if (cell.kind === "yes") {
    return (
      <span className="inline-flex items-center gap-2 text-[13.5px] font-medium leading-snug text-ink">
        <Check className="size-4 shrink-0 text-ok" strokeWidth={2} aria-hidden="true" />
        <span>{cell.label}</span>
      </span>
    );
  }

  if (cell.kind === "partial") {
    return (
      <span className="inline-flex items-center gap-2 text-[13.5px] font-normal leading-snug text-ink-secondary">
        <Minus className="size-4 shrink-0 text-warn" strokeWidth={2} aria-hidden="true" />
        <span>{cell.label}</span>
      </span>
    );
  }

  return (
    <span className="inline-flex items-center gap-2 text-[13.5px] font-normal leading-snug text-ink-secondary">
      <X className="size-4 shrink-0 text-ink-tertiary" strokeWidth={1.75} aria-hidden="true" />
      <span>{cell.label}</span>
    </span>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Comparison Sub-Components
   ──────────────────────────────────────────────────────────────────────────── */

function ComparisonHeader() {
  return (
    <div className="mf-enter flex flex-col gap-6 lg:flex-row lg:items-end lg:justify-between">
      <div className="max-w-2xl">
        {/* Same type and brand gradient as SectionHeading, so every section title matches. */}
        <h2 className="font-display text-[clamp(2.2rem,4.6vw,3.5rem)] font-extrabold leading-[1.08] tracking-[-0.03em] text-balance text-ink">
          Built for every call, <span className="text-gradient-brand">not just interviews</span>
        </h2>
        <p className="mt-5 max-w-[56ch] text-base leading-relaxed text-ink-secondary">
          Live, private answers across every meeting—with screen-share stealth included on the free plan.
        </p>
      </div>
      <div aria-label="Comparison status legend" className="flex flex-wrap items-center gap-x-5 gap-y-2 text-xs text-ink-secondary lg:pb-1">
        <span className="inline-flex items-center gap-1.5"><Check className="size-4 text-ok" aria-hidden="true" /> Included</span>
        <span className="inline-flex items-center gap-1.5"><Minus className="size-4 text-warn" aria-hidden="true" /> Limited</span>
        <span className="inline-flex items-center gap-1.5"><X className="size-4 text-ink-secondary" aria-hidden="true" /> Not available</span>
      </div>
    </div>
  );
}

function ComparisonDesktopTable({ startingPrice }: { startingPrice: string }) {
  return (
    <div
      data-compare-table
      className="relative mt-10 hidden overflow-hidden rounded-2xl border border-white/10 bg-[#09090b] lg:block"
    >
      <div className="relative">
        <table className="relative z-10 w-full table-fixed border-collapse text-left">
          <caption className="sr-only">
            Feature and pricing comparison between Meeting Flow, Cluely, Final Round AI, LockedIn AI, and Otter or Fireflies
          </caption>
          <colgroup>
            <col className="w-[22%]" />
            <col className="w-[18%] bg-brand-400/[0.08]" />
            <col className="w-[15%]" />
            <col className="w-[15%]" />
            <col className="w-[15%]" />
            <col className="w-[15%]" />
          </colgroup>
          <thead>
            <tr className="border-b border-white/10 bg-white/[0.02]">
              <th
                scope="col"
                className="pb-6 ps-6 pe-4 pt-6 align-bottom"
              >
                <span className="block font-display text-xs font-semibold uppercase tracking-[0.08em] text-ink-secondary">
                  Capability
                </span>
              </th>
              <th
                scope="col"
                className="border-x border-brand-300/15 px-4 py-6 align-bottom"
              >
                <div className="flex flex-col items-start gap-2.5">
                  {MEETING_FLOW_MARK}
                  <div>
                    <span className="block font-display text-sm font-bold tracking-[-0.015em] text-ink">
                      Meeting Flow
                    </span>
                    <span className="mt-0.5 block text-xs font-medium text-brand-300">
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
                    {rival.icon}
                    <div>
                      <span className="block font-display text-sm font-semibold tracking-[-0.015em] text-ink">
                        <a href={rival.source} target="_blank" rel="noopener noreferrer" className="underline decoration-white/20 underline-offset-4 hover:decoration-white/60">{rival.name}</a>
                      </span>
                      <span className="mt-0.5 block text-xs font-normal text-ink-secondary">
                        {rival.tag}
                      </span>
                    </div>
                  </div>
                </th>
              ))}
            </tr>
          </thead>
          <tbody className="divide-y divide-white/[0.06]">
            {CAPABILITIES.map(row => row.name === "Starting price" ? { ...row, us: { ...row.us, label: `${startingPrice} / mo` } } : row).map((row) => (
              <tr
                key={row.name}
                className={`group/row transition-colors duration-150 hover:bg-white/[0.03] ${row.us.kind === "price" ? "bg-white/[0.025]" : ""}`}
              >
                <th
                  scope="row"
                  className="py-5 ps-6 pe-4 align-middle"
                >
                  <div className="text-sm font-semibold leading-snug text-ink">
                    {row.name}
                  </div>
                  <div className="mt-0.5 text-xs font-normal text-ink-secondary">
                    {row.hint}
                  </div>
                </th>

                <td className="border-x border-brand-300/15 px-4 py-5 align-middle">
                  <CellSpec cell={row.us} isUs />
                </td>

                {row.them.map((cell, j) => (
                  <td key={RIVALS[j].name} className="px-4 py-5 align-middle">
                    <CellSpec cell={cell} />
                  </td>
                ))}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  );
}

function ComparisonMobileCards({ startingPrice }: { startingPrice: string }) {
  const [selected, setSelected] = useState(0);
  const rival = RIVALS[selected];
  return (
    <div className="mt-8 lg:hidden">
      <div className="mb-5 flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
        <label htmlFor="comparison-rival" className="text-sm font-medium text-ink-secondary">Compare Meeting Flow with</label>
        <div className="relative sm:w-64">
          <select id="comparison-rival" value={selected} onChange={(e) => setSelected(Number(e.target.value))} className="min-h-12 w-full appearance-none rounded-xl border border-white/20 bg-[#111114] py-3 pl-4 pr-10 text-base font-medium text-white focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-brand-300">
            {RIVALS.map((item, i) => <option value={i} key={item.name}>{item.name}</option>)}
          </select>
          <ChevronDown className="pointer-events-none absolute right-4 top-1/2 size-4 -translate-y-1/2 text-ink-secondary" aria-hidden="true" />
        </div>
      </div>
      <div className="overflow-hidden rounded-2xl border border-white/15 bg-[#09090b]">
        <div className="grid grid-cols-2 border-b border-white/10">
          <div className="flex min-w-0 flex-col items-start gap-3 border-r border-brand-300/20 bg-brand-400/[0.08] p-4 sm:flex-row sm:items-center">
            {MEETING_FLOW_MARK}<div><span className="block text-sm font-semibold text-white">Meeting Flow</span><span className="mt-1 block text-xs text-brand-200">All-call AI copilot</span></div>
          </div>
          <div className="flex min-w-0 flex-col items-start gap-3 p-4 sm:flex-row sm:items-center">
            {rival.icon}<div><a href={rival.source} target="_blank" rel="noopener noreferrer" className="block text-sm font-semibold text-white underline decoration-white/20 underline-offset-4">{rival.name}</a><span className="mt-1 block text-xs text-ink-secondary">{rival.tag}</span></div>
          </div>
        </div>
        <dl className="divide-y divide-white/10">
          {CAPABILITIES.map(row => row.name === "Starting price" ? { ...row, us: { ...row.us, label: `${startingPrice} / mo` } } : row).map((row) => (
            <div key={row.name}>
              <dt className="bg-white/[0.025] px-4 py-3 text-sm font-semibold text-white">
                {row.name}<span className="mt-1 block text-xs font-normal text-ink-secondary sm:ml-3 sm:mt-0 sm:inline">{row.hint}</span>
              </dt>
              <dd className="grid grid-cols-2">
                <div className="min-w-0 border-r border-brand-300/20 bg-brand-400/[0.06] px-4 py-4"><span className="sr-only">Meeting Flow: </span><CellSpec cell={row.us} isUs /></div>
                <div className="min-w-0 px-4 py-4"><span className="sr-only">{rival.name}: </span><CellSpec cell={row.them[selected]} /></div>
              </dd>
            </div>
          ))}
        </dl>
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
        <ShieldCheck className="size-3.5 shrink-0 text-brand-300" strokeWidth={1.75} aria-hidden="true" />
        <p>
          Checked against official pages on 17 October 2026. Prices are in USD; billing periods and limits vary. “Not stated” means the source did not confirm it.
        </p>
      </div>
      <Link
        href="/pricing"
        className="group inline-flex min-h-11 shrink-0 items-center gap-1.5 rounded-lg py-1.5 ps-2.5 pe-2 text-sm font-semibold text-brand-300 transition-[color,scale] duration-150 ease-out hover:text-brand-200 active:scale-[0.96]"
      >
        <span>Compare plans in detail</span>
        <ArrowRight className="size-3.5 transition-transform duration-150 ease-out group-hover:translate-x-0.5" strokeWidth={2} aria-hidden="true" />
      </Link>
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
      className="mf-seam relative isolate overflow-hidden scroll-mt-24 border-b border-white/[0.05] bg-[#000000] px-4 py-16 sm:px-6 md:px-10 lg:py-24"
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



