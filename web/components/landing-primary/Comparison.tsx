import Image from "next/image";
import Link from "next/link";
import {
  ArrowRight,
  Bot,
  Check,
  EyeOff,
  FileText,
  Globe,
  LayoutGrid,
  Lock,
  Minus,
  ShieldCheck,
  Smartphone,
  Sparkles,
  Tag,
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
  subtitle?: string;
  us: { kind: StatusKind; price?: string };
  them: { kind: StatusKind; price?: string }[];
};

type RivalInfo = {
  name: string;
  badge: React.ReactNode;
  checkColor: {
    border: string;
    bg: string;
    text: string;
  };
};

const MEETING_FLOW_BADGE = (
  <span className="flex size-6 shrink-0 items-center justify-center rounded-md overflow-hidden">
    <Image
      src="/logo.svg"
      alt="Meeting Flow"
      width={24}
      height={24}
      priority
      unoptimized
      className="size-5.5 object-contain shrink-0"
    />
  </span>
);

const RIVALS: RivalInfo[] = [
  {
    name: "Cluely",
    badge: (
      <span className="flex size-5.5 shrink-0 items-center justify-center rounded-[6px] bg-[#6d28d9] shadow-[0_1px_3px_rgba(109,40,217,0.4)]">
        <svg viewBox="0 0 16 16" fill="currentColor" className="size-3.5 text-white" aria-hidden="true">
          <path
            fillRule="evenodd"
            clipRule="evenodd"
            d="M11.9497 2.05026C9.21608 -0.683418 4.78393 -0.683418 2.05026 2.05026C-0.683418 4.78393 -0.683418 9.21608 2.05026 11.9497C4.78393 14.6834 9.21608 14.6834 11.9497 11.9497C14.6834 9.21608 14.6834 4.78393 11.9497 2.05026ZM3.17804 3.17804C5.28885 1.06723 8.71116 1.06723 10.822 3.17804C12.9328 5.28885 12.9328 8.71116 10.822 10.822C10.5853 11.0586 10.3323 11.2687 10.0664 11.4522L10.0701 11.4485C8.30532 9.68373 8.30532 6.82247 10.0701 5.05769L10.3207 4.80707L9.19293 3.67929L8.94232 3.92991C7.17754 5.69469 4.31627 5.69469 2.55149 3.92991L2.54779 3.93361C2.73135 3.66773 2.94144 3.41465 3.17804 3.17804ZM3.78324 11.3445C5.18177 12.3827 6.96794 12.6587 8.57252 12.1724C7.56099 10.964 7.08953 9.4567 7.15811 7.96969L3.78324 11.3445ZM1.82764 5.42748C3.03602 6.43901 4.5433 6.91047 6.03031 6.84189L2.65546 10.2168C1.61726 8.81823 1.34132 7.03206 1.82764 5.42748Z"
          />
        </svg>
      </span>
    ),
    checkColor: {
      border: "border-purple-500/40",
      bg: "bg-purple-500/15",
      text: "text-purple-400",
    },
  },
  {
    name: "Final Round",
    badge: (
      <span className="flex size-5.5 shrink-0 items-center justify-center rounded-[6px] bg-[#1c1d20] border border-white/10 shadow-[0_1px_3px_rgba(0,0,0,0.5)]">
        <svg viewBox="0 0 70 65" fill="none" className="size-3.5" aria-hidden="true">
          <path
            d="M60 44H20.16C17.68 44 15.31 44.98 13.55 46.74L6.14 54.15C3.89 56.4 0 54.81 0 51.62V7.14C0 3.15 3.23 0 7.23 0H60C63.19 0 64.78 3.85 62.53 6.1L50.31 18.28C48.23 20.35 48.23 23.73 50.31 25.81L62.53 37.99C64.79 40.24 63.19 44 60 44Z"
            fill="#FF4800"
          />
          <path
            d="M19.1 12.2H23.14L30.75 32.52H26.4L24.97 28.4H17.05L15.62 32.52H11.53L19.1 12.2ZM18.2 25.12H23.82L21.02 17.1L18.21 25.12H18.2Z"
            fill="white"
          />
          <path d="M38.62 32.52H34.6V12.2H38.62V32.52Z" fill="white" />
        </svg>
      </span>
    ),
    checkColor: {
      border: "border-blue-500/40",
      bg: "bg-blue-500/15",
      text: "text-blue-400",
    },
  },
  {
    name: "LockedIn",
    badge: (
      <span className="flex size-5.5 shrink-0 items-center justify-center rounded-[6px] bg-[#059669] text-white shadow-[0_1px_3px_rgba(5,150,105,0.4)]">
        <Lock className="size-3 text-white" strokeWidth={2.5} />
      </span>
    ),
    checkColor: {
      border: "border-emerald-500/40",
      bg: "bg-emerald-500/15",
      text: "text-emerald-400",
    },
  },
  {
    name: "Meeting Bots",
    badge: (
      <span className="flex size-5.5 shrink-0 items-center justify-center rounded-[6px] border border-white/10 bg-[#27272a] text-zinc-300 shadow-sm">
        <Bot className="size-3.5" strokeWidth={2} />
      </span>
    ),
    checkColor: {
      border: "border-zinc-500/40",
      bg: "bg-zinc-500/15",
      text: "text-zinc-300",
    },
  },
];

const FEATURES: FeatureRow[] = [
  {
    icon: Globe,
    name: "Universal Meeting Support",
    subtitle: "Works on any platform",
    us: { kind: "yes" },
    them: [{ kind: "partial" }, { kind: "no" }, { kind: "no" }, { kind: "partial" }],
  },
  {
    icon: Zap,
    name: "Real-Time Teleprompter",
    subtitle: "AI replies, live and in-context",
    us: { kind: "yes" },
    them: [{ kind: "yes" }, { kind: "yes" }, { kind: "yes" }, { kind: "no" }],
  },
  {
    icon: EyeOff,
    name: "Invisible on Screen Share",
    subtitle: "100% stealth, always",
    us: { kind: "yes" },
    them: [{ kind: "partial" }, { kind: "yes" }, { kind: "partial" }, { kind: "no" }],
  },
  {
    icon: ShieldCheck,
    name: "Zero Bot Attendees",
    subtitle: "No bots joining your calls",
    us: { kind: "yes" },
    them: [{ kind: "yes" }, { kind: "yes" }, { kind: "yes" }, { kind: "no" }],
  },
  {
    icon: Lock,
    name: "On-Device Audio Privacy",
    subtitle: "Your data stays on your device",
    us: { kind: "yes" },
    them: [{ kind: "no" }, { kind: "no" }, { kind: "no" }, { kind: "no" }],
  },
  {
    icon: FileText,
    name: "Context & Resume Grounding",
    subtitle: "Personalized to you & the role",
    us: { kind: "yes" },
    them: [{ kind: "yes" }, { kind: "yes" }, { kind: "partial" }, { kind: "no" }],
  },
  {
    icon: Smartphone,
    name: "Mobile Companion Mirror",
    subtitle: "View prompts on your phone",
    us: { kind: "yes" },
    them: [{ kind: "partial" }, { kind: "no" }, { kind: "no" }, { kind: "no" }],
  },
  {
    icon: Sparkles,
    name: "Free Tier with Stealth",
    subtitle: "Try core features risk-free",
    us: { kind: "yes" },
    them: [{ kind: "partial" }, { kind: "no" }, { kind: "partial" }, { kind: "yes" }],
  },
  {
    icon: Tag,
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
  rivalIndex,
}: {
  cell: { kind: StatusKind; price?: string };
  isUs?: boolean;
  rivalIndex?: number;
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
        <span className="inline-flex size-6 items-center justify-center rounded-full border border-brand-400/40 bg-brand-400/20 text-brand-300 shadow-[0_0_10px_rgba(255,85,0,0.25)]">
          <Check className="size-3.5" strokeWidth={2.5} />
        </span>
      );
    }
    return (
      <span className="inline-flex size-5.5 items-center justify-center rounded-full border border-white/[0.06] bg-white/[0.02] text-ink-tertiary">
        <Minus className="size-2.5" strokeWidth={2} />
      </span>
    );
  }

  const rival = rivalIndex !== undefined ? RIVALS[rivalIndex] : undefined;

  // Competitor marks
  if (cell.kind === "yes") {
    const border = rival?.checkColor.border ?? "border-white/[0.08]";
    const bg = rival?.checkColor.bg ?? "bg-white/[0.04]";
    const text = rival?.checkColor.text ?? "text-ink-secondary";

    return (
      <span className={`inline-flex size-5.5 items-center justify-center rounded-full border ${border} ${bg} ${text}`}>
        <Check className="size-3" strokeWidth={2.2} />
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
            <span className="bg-gradient-to-r from-[#ffb37a] via-[#ff5500] to-[#e63900] bg-clip-text text-transparent">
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
        <div className="mf-enter mt-10 hidden overflow-hidden rounded-2xl border border-white/[0.06] bg-[#0c0c10] shadow-[0_24px_60px_rgba(0,0,0,0.85)] md:block">
          <table className="w-full border-collapse text-left">
            <caption className="sr-only">
              Feature comparison between Meeting Flow, Cluely, Final Round AI, LockedIn AI, and Meeting Bots
            </caption>
            <thead>
              <tr className="border-b border-white/[0.06] bg-white/[0.015]">
                <th
                  scope="col"
                  className="w-[32%] px-6 py-4 font-mono text-[11px] font-semibold uppercase tracking-[0.14em] text-ink-tertiary"
                >
                  <div className="flex items-center gap-2 whitespace-nowrap">
                    <span className="flex size-6 shrink-0 items-center justify-center rounded-md border border-white/[0.06] bg-white/[0.03] text-zinc-400">
                      <LayoutGrid className="size-3.5" />
                    </span>
                    <span className="whitespace-nowrap">Features &amp; Capabilities</span>
                  </div>
                </th>
                <th
                  scope="col"
                  className="w-[18%] border-x border-brand-400/25 bg-gradient-to-b from-brand-400/15 via-brand-400/[0.05] to-transparent px-2.5 py-4 text-center font-display text-[13.5px] font-bold text-brand-300 shadow-[inset_0_1px_0_rgba(255,85,0,0.2)]"
                >
                  <div className="flex items-center justify-center gap-1.5 whitespace-nowrap">
                    {MEETING_FLOW_BADGE}
                    <span className="whitespace-nowrap">Meeting Flow</span>
                  </div>
                </th>
                {RIVALS.map((rival) => (
                  <th
                    key={rival.name}
                    scope="col"
                    className="w-[12.5%] px-2 py-4 text-center font-display text-[12.5px] font-semibold text-ink-secondary"
                  >
                    <div className="flex items-center justify-center gap-1.5 whitespace-nowrap">
                      {rival.badge}
                      <span className="whitespace-nowrap">{rival.name}</span>
                    </div>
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
                    {/* Feature Name & Subtitle */}
                    <th
                      scope="row"
                      className="px-6 py-3.5"
                    >
                      <div className="flex items-center gap-3">
                        <span className="flex size-7 shrink-0 items-center justify-center rounded-lg border border-white/[0.06] bg-white/[0.025] text-ink-tertiary transition-colors group-hover/row:border-white/[0.1] group-hover/row:bg-white/[0.05] group-hover/row:text-ink">
                          <Icon className="size-3.5" />
                        </span>
                        <div className="min-w-0">
                          <div className="text-[13.5px] font-medium text-[#f5f5f7]">
                            {feature.name}
                          </div>
                          {feature.subtitle && (
                            <div className="text-[11.5px] text-[#71717a]">
                              {feature.subtitle}
                            </div>
                          )}
                        </div>
                      </div>
                    </th>

                    {/* Meeting Flow Highlighted Pillar */}
                    <td className="border-x border-brand-400/20 bg-brand-400/[0.025] px-3 py-3.5 text-center">
                      <CellMark cell={feature.us} isUs />
                    </td>

                    {/* Competitors */}
                    {feature.them.map((cell, j) => (
                      <td key={RIVALS[j].name} className="px-3 py-3.5 text-center">
                        <CellMark cell={cell} rivalIndex={j} />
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
                className="overflow-hidden rounded-xl border border-white/[0.06] bg-[#0c0c10] p-4 shadow-sm"
              >
                <div className="flex items-center gap-3">
                  <span className="flex size-7 shrink-0 items-center justify-center rounded-lg border border-white/[0.06] bg-white/[0.03] text-ink-tertiary">
                    <Icon className="size-3.5" />
                  </span>
                  <div>
                    <h3 className="text-[13.5px] font-semibold text-[#f5f5f7]">
                      {feature.name}
                    </h3>
                    {feature.subtitle && (
                      <p className="text-[11.5px] text-[#71717a]">{feature.subtitle}</p>
                    )}
                  </div>
                </div>

                <div className="mt-3.5 flex items-center justify-between rounded-lg border border-brand-400/25 bg-brand-400/[0.06] px-3.5 py-2.5">
                  <div className="flex items-center gap-2">
                    {MEETING_FLOW_BADGE}
                    <span className="font-display text-[13px] font-bold text-brand-300">
                      Meeting Flow
                    </span>
                  </div>
                  <CellMark cell={feature.us} isUs />
                </div>

                <dl className="mt-2 divide-y divide-white/[0.03]">
                  {feature.them.map((cell, i) => (
                    <div
                      key={RIVALS[i].name}
                      className="flex items-center justify-between py-2 text-[12px]"
                    >
                      <dt className="flex items-center gap-2 font-medium text-ink-secondary">
                        {RIVALS[i].badge}
                        <span>{RIVALS[i].name}</span>
                      </dt>
                      <dd>
                        <CellMark cell={cell} rivalIndex={i} />
                      </dd>
                    </div>
                  ))}
                </dl>
              </article>
            );
          })}
        </div>

        {/* ── Transparent Verified Source Footer ──────────────────────────── */}
        <div className="mt-6 flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
          <div className="flex items-center gap-2 text-[11.5px] leading-relaxed text-[#a1a1aa]">
            <ShieldCheck className="size-3.5 shrink-0 text-zinc-500" />
            <p>
              Competitor names are trademarks of their owners. Figures reflect
              published list prices from each vendor&rsquo;s pricing page, verified May 2026.
            </p>
          </div>
          <Link
            href="/pricing"
            className="group inline-flex shrink-0 items-center gap-1.5 text-[13px] font-semibold text-brand-300 transition-colors hover:text-brand-200"
          >
            See our plans in full
            <ArrowRight className="size-3.5 transition-transform duration-200 group-hover:translate-x-0.5" />
          </Link>
        </div>
      </div>
    </section>
  );
}
