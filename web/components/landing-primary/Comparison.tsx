import Link from "next/link";
import {
  ArrowRight,
  Check,
  DollarSign,
  EyeOff,
  FileText,
  Lock,
  Minus,
  Monitor,
  Radio,
  ShieldCheck,
  Smartphone,
  Sparkles,
  X,
  Zap,
  type LucideIcon,
} from "lucide-react";
import { SectionBadge } from "./SectionBadge";

/* ────────────────────────────────────────────────────────────────────────────
   Concise Feature Matrix
   ──────────────────────────────────────────────────────────────────────────── */

type StatusKind = "yes" | "no" | "partial" | "price";

type FeatureRow = {
  icon: LucideIcon;
  name: string;
  us: { kind: StatusKind; price?: string };
  them: { kind: StatusKind; price?: string }[];
};

const RIVALS = ["Cluely", "Final Round", "LockedIn", "Meeting Bots"];

const FEATURES: FeatureRow[] = [
  {
    icon: Radio,
    name: "Universal Meeting Support",
    us: { kind: "yes" },
    them: [{ kind: "partial" }, { kind: "no" }, { kind: "no" }, { kind: "partial" }],
  },
  {
    icon: Zap,
    name: "Real-Time Teleprompter",
    us: { kind: "yes" },
    them: [{ kind: "yes" }, { kind: "yes" }, { kind: "yes" }, { kind: "no" }],
  },
  {
    icon: EyeOff,
    name: "Invisible on Screen Share",
    us: { kind: "yes" },
    them: [{ kind: "partial" }, { kind: "yes" }, { kind: "partial" }, { kind: "no" }],
  },
  {
    icon: ShieldCheck,
    name: "Zero Bot Attendees",
    us: { kind: "yes" },
    them: [{ kind: "yes" }, { kind: "yes" }, { kind: "yes" }, { kind: "no" }],
  },
  {
    icon: Lock,
    name: "On-Device Audio Privacy",
    us: { kind: "yes" },
    them: [{ kind: "no" }, { kind: "no" }, { kind: "no" }, { kind: "no" }],
  },
  {
    icon: FileText,
    name: "Context & Resume Grounding",
    us: { kind: "yes" },
    them: [{ kind: "yes" }, { kind: "yes" }, { kind: "partial" }, { kind: "no" }],
  },
  {
    icon: Smartphone,
    name: "Mobile Companion Mirror",
    us: { kind: "yes" },
    them: [{ kind: "partial" }, { kind: "no" }, { kind: "no" }, { kind: "no" }],
  },
  {
    icon: Sparkles,
    name: "Free Tier with Stealth",
    us: { kind: "yes" },
    them: [{ kind: "partial" }, { kind: "no" }, { kind: "partial" }, { kind: "yes" }],
  },
  {
    icon: Monitor,
    name: "Windows 11 Support",
    us: { kind: "partial" },
    them: [{ kind: "yes" }, { kind: "yes" }, { kind: "yes" }, { kind: "yes" }],
  },
  {
    icon: DollarSign,
    name: "Starting Monthly Price",
    us: { kind: "price", price: "$9.99/mo" },
    them: [
      { kind: "price", price: "$19.99/mo" },
      { kind: "price", price: "$90.00/mo" },
      { kind: "price", price: "$49.99/mo" },
      { kind: "price", price: "$10–19/mo" },
    ],
  },
];

/* ────────────────────────────────────────────────────────────────────────────
   Clean Centered Cell Mark
   ──────────────────────────────────────────────────────────────────────────── */

function CellMark({
  cell,
  isUs,
}: {
  cell: { kind: StatusKind; price?: string };
  isUs?: boolean;
}) {
  if (cell.kind === "price") {
    return (
      <span
        className={`tabular font-mono text-[13.5px] font-bold ${
          isUs ? "text-brand-300" : "text-[#d4d4d8]"
        }`}
      >
        {cell.price}
      </span>
    );
  }

  if (isUs) {
    if (cell.kind === "yes") {
      return (
        <span className="inline-flex size-6 items-center justify-center rounded-full border border-brand-400/35 bg-brand-400/15 text-brand-300 shadow-[0_0_8px_rgba(255,85,0,0.18)]">
          <Check className="size-3" strokeWidth={2.5} />
        </span>
      );
    }
    return (
      <span className="inline-flex size-5.5 items-center justify-center rounded-full border border-white/[0.06] bg-white/[0.02] text-ink-tertiary">
        <Minus className="size-2.5" strokeWidth={2} />
      </span>
    );
  }

  // Competitor marks
  if (cell.kind === "yes") {
    return (
      <span className="inline-flex size-5.5 items-center justify-center rounded-full border border-white/[0.08] bg-white/[0.04] text-ink-secondary">
        <Check className="size-3" strokeWidth={2} />
      </span>
    );
  }

  if (cell.kind === "no") {
    return (
      <span className="inline-flex size-5.5 items-center justify-center rounded-full border border-white/[0.04] bg-white/[0.015] text-[#52525b]">
        <X className="size-2.5" strokeWidth={2} />
      </span>
    );
  }

  return (
    <span className="inline-flex size-5.5 items-center justify-center rounded-full border border-white/[0.04] bg-white/[0.015] text-[#52525b]">
      <Minus className="size-2.5" strokeWidth={2} />
    </span>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   Comparison Component
   ──────────────────────────────────────────────────────────────────────────── */

export function Comparison() {
  return (
    <section
      id="compare"
      className="mf-seam relative isolate scroll-mt-24 border-b border-white/[0.06] bg-[#07070a] px-6 py-24 md:px-10 lg:py-28"
    >
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="absolute left-1/2 top-0 h-[340px] w-[820px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.03),transparent_70%)]" />
        <div className="absolute inset-0 bg-lattice opacity-20" />
      </div>

      <div className="mx-auto max-w-[64rem]">
        {/* ── Section Header ─────────────────────────────────────────────── */}
        <div className="mf-enter max-w-2xl">
          <SectionBadge className="mb-4">Comparison</SectionBadge>
          <h2 className="font-display text-[clamp(2.2rem,4.5vw,3.4rem)] font-extrabold leading-[1.04] tracking-[-0.035em] text-[#f5f5f7]">
            Meeting Flow vs. the{" "}
            <span className="bg-gradient-to-r from-[#ff8a65] via-[#ff7043] to-[#f4511e] bg-clip-text text-transparent">
              interview copilots
            </span>
          </h2>
          <p className="mt-4 text-[15px] leading-relaxed text-[#a1a1aa]">
            Cluely, Final Round AI, and LockedIn AI focus strictly on job interviews.
            Meeting Flow assists you across every call on your calendar, with stealth
            included on every tier.
          </p>
        </div>

        {/* ── Desktop: Scorecard Table ────────────────────────────────────── */}
        <div className="mf-enter mt-10 hidden overflow-hidden rounded-2xl border border-white/[0.04] bg-[#0c0c10] shadow-[0_24px_60px_rgba(0,0,0,0.85)] md:block">
          <table className="w-full border-collapse text-left">
            <caption className="sr-only">
              Feature comparison between Meeting Flow, Cluely, Final Round AI, LockedIn AI, and Meeting Bots
            </caption>
            <thead>
              <tr className="border-b border-white/[0.04] bg-white/[0.015]">
                <th
                  scope="col"
                  className="w-[36%] px-6 py-3.5 font-mono text-[10.5px] font-semibold uppercase tracking-[0.14em] text-ink-tertiary"
                >
                  Features &amp; Capabilities
                </th>
                <th
                  scope="col"
                  className="w-[16%] border-x border-brand-400/20 bg-gradient-to-b from-brand-400/10 via-brand-400/[0.04] to-transparent px-3 py-3.5 text-center font-display text-[13.5px] font-bold text-brand-300 shadow-[inset_0_1px_0_rgba(255,85,0,0.15)]"
                >
                  Meeting Flow
                </th>
                {RIVALS.map((rival) => (
                  <th
                    key={rival}
                    scope="col"
                    className="w-[12%] px-3 py-3.5 text-center font-display text-[12.5px] font-semibold text-ink-secondary"
                  >
                    {rival}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody className="divide-y divide-white/[0.03]">
              {FEATURES.map((feature, i) => {
                const Icon = feature.icon;
                return (
                  <tr
                    key={feature.name}
                    className={`group/row transition-colors hover:bg-white/[0.015] ${
                      i % 2 === 1 ? "bg-white/[0.008]" : ""
                    }`}
                  >
                    {/* Feature Name (Single Line) */}
                    <th
                      scope="row"
                      className="px-6 py-2.75"
                    >
                      <div className="flex items-center gap-2.5 whitespace-nowrap">
                        <span className="flex size-6.5 shrink-0 items-center justify-center rounded-md border border-white/[0.04] bg-white/[0.02] text-ink-tertiary transition-colors group-hover/row:border-white/[0.08] group-hover/row:bg-white/[0.04] group-hover/row:text-ink">
                          <Icon className="size-3.5" />
                        </span>
                        <span className="text-[13.5px] font-medium text-[#f5f5f7]">
                          {feature.name}
                        </span>
                      </div>
                    </th>

                    {/* Meeting Flow Highlighted Pillar */}
                    <td className="border-x border-brand-400/20 bg-brand-400/[0.025] px-3 py-2.75 text-center">
                      <CellMark cell={feature.us} isUs />
                    </td>

                    {/* Competitors */}
                    {feature.them.map((cell, j) => (
                      <td key={RIVALS[j]} className="px-3 py-2.75 text-center">
                        <CellMark cell={cell} />
                      </td>
                    ))}
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>

        {/* ── Mobile: Clean Capability Cards ─────────────────────────────── */}
        <div className="mf-cascade mt-6 space-y-3 md:hidden">
          {FEATURES.map((feature) => {
            const Icon = feature.icon;
            return (
              <article
                key={feature.name}
                className="overflow-hidden rounded-xl border border-white/[0.04] bg-[#0c0c10] p-3.5 shadow-sm"
              >
                <div className="flex items-center gap-2.5 whitespace-nowrap">
                  <span className="flex size-6 shrink-0 items-center justify-center rounded-md border border-white/[0.04] bg-white/[0.02] text-ink-tertiary">
                    <Icon className="size-3" />
                  </span>
                  <h3 className="text-[13px] font-semibold text-[#f5f5f7]">
                    {feature.name}
                  </h3>
                </div>

                <div className="mt-3 flex items-center justify-between rounded-lg border border-brand-400/20 bg-brand-400/[0.05] px-3 py-2">
                  <span className="font-display text-[12.5px] font-bold text-brand-300">
                    Meeting Flow
                  </span>
                  <CellMark cell={feature.us} isUs />
                </div>

                <dl className="mt-2 divide-y divide-white/[0.03]">
                  {feature.them.map((cell, i) => (
                    <div
                      key={RIVALS[i]}
                      className="flex items-center justify-between py-1.5 text-[11.5px]"
                    >
                      <dt className="font-medium text-ink-tertiary">{RIVALS[i]}</dt>
                      <dd>
                        <CellMark cell={cell} />
                      </dd>
                    </div>
                  ))}
                </dl>
              </article>
            );
          })}
        </div>

        {/* ── Transparent Verified Source Footer ──────────────────────────── */}
        <div className="mt-6 flex flex-col gap-3 sm:flex-row sm:items-end sm:justify-between">
          <p className="max-w-xl text-[11.5px] leading-relaxed text-[#a1a1aa]">
            Competitor names are trademarks of their owners. Figures reflect
            published list prices from each vendor&rsquo;s pricing page, verified
            August 2026.
          </p>
          <Link
            href="/pricing"
            className="group inline-flex shrink-0 items-center gap-2 text-[13px] font-semibold text-brand-300 transition-colors hover:text-brand-200"
          >
            See our plans in full
            <ArrowRight className="size-3.5 transition-transform duration-200 group-hover:translate-x-0.5" />
          </Link>
        </div>
      </div>
    </section>
  );
}
