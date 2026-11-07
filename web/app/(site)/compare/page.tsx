import type { Metadata } from "next";
import Link from "next/link";
import {
  ArrowUpRight,
  Code2,
  Coins,
  EyeOff,
  Gift,
  Infinity as InfinityIcon,
  ShieldCheck,
  Smartphone,
  type LucideIcon,
} from "lucide-react";
import { CTASection } from "@/components/landing-primary/CTASection";
import { HeroActions, HeroShell, HubPriceChart, StatusMark } from "@/components/seo/compare-parts";
import { JsonLd } from "@/components/seo/json-ld";
import { Breadcrumbs, FaqSection, SeamSection } from "@/components/seo/sections";
import { comparePages, meetingFlowFacts, type CompareFacts, type ComparePageContent } from "@/lib/compare-pages";
import {
  breadcrumbJsonLd,
  faqJsonLd,
  itemListJsonLd,
  pageMetadata,
  webPageJsonLd,
  type Crumb,
} from "@/lib/seo";
import { getPageContext } from "@/lib/seo-context";
import { COMPARE_REVIEWED, COMPARE_REVIEWED_LABEL, type Faq } from "@/lib/seo-pages";
import { cn } from "@/lib/utils";

const PATH = "/compare";
const TITLE = "AI Interview Assistant Alternatives Compared";
const DESCRIPTION =
  "Cluely, Final Round AI, LockedIn AI, Interview Copilot and Parakeet AI alternatives compared with Meeting Flow: price, free plan, hidden overlay, platforms.";

export const metadata: Metadata = pageMetadata({
  title: TITLE,
  description: DESCRIPTION,
  path: PATH,
  keywords: [
    "ai interview assistant alternatives",
    "interview copilot comparison",
    "best ai interview assistant",
    "final round ai alternative",
    "cluely alternative",
    "cluely alternatives",
    "lockedin ai alternative",
    "real time ai assistant for job interviews and sales calls",
  ],
});

type Pick = { name: string; slug: string; note?: string };

/** "If you care most about…" cards. Each pick links to that product's comparison. */
const PICKS: { need: string; icon: LucideIcon; picks: Pick[] }[] = [
  {
    need: "A hidden overlay at the lowest price",
    icon: EyeOff,
    picks: [
      { name: "Meeting Flow", slug: "", note: "from $0" },
      { name: "Final Round AI", slug: "final-round-ai-alternative", note: "$25/mo" },
      { name: "Parakeet AI", slug: "parakeet-ai-alternative", note: "$33.33/mo" },
      { name: "Interview Copilot", slug: "interview-copilot-alternative", note: "$49/mo" },
      { name: "Cluely", slug: "cluely-alternative", note: "$149.99/mo" },
    ],
  },
  {
    need: "Unlimited use on a flat price",
    icon: InfinityIcon,
    picks: [
      { name: "Final Round AI", slug: "final-round-ai-alternative", note: "Pro" },
      { name: "Parakeet AI", slug: "parakeet-ai-alternative", note: "Unlimited" },
      { name: "Interview Copilot", slug: "interview-copilot-alternative", note: "$49/mo" },
      { name: "Cluely", slug: "cluely-alternative", note: "overlay not hidden" },
    ],
  },
  {
    need: "A free plan with live answers",
    icon: Gift,
    picks: [
      { name: "Meeting Flow", slug: "", note: "120 credits a month" },
      { name: "Cluely", slug: "cluely-alternative", note: "limited" },
    ],
  },
  {
    need: "A phone or web app too",
    icon: Smartphone,
    picks: [
      { name: "LockedIn AI", slug: "lockedin-ai-alternative", note: "iOS, Android" },
      { name: "Cluely", slug: "cluely-alternative", note: "iOS" },
      { name: "Parakeet AI", slug: "parakeet-ai-alternative", note: "web, mobile web" },
    ],
  },
  {
    need: "A coding-interview mode",
    icon: Code2,
    picks: [
      { name: "LockedIn AI", slug: "lockedin-ai-alternative", note: "dedicated product" },
      { name: "Parakeet AI", slug: "parakeet-ai-alternative" },
      { name: "Interview Copilot", slug: "interview-copilot-alternative" },
    ],
  },
  {
    need: "Credits instead of a subscription",
    icon: Coins,
    picks: [
      { name: "Parakeet AI", slug: "parakeet-ai-alternative", note: "$25 a credit" },
      { name: "LockedIn AI", slug: "lockedin-ai-alternative", note: "never expire" },
    ],
  },
];

function hubFaqs(startingPrice: string): Faq[] {
  return [
    {
      q: "Which AI interview assistant has a free plan?",
      a: `Meeting Flow's free plan includes live answers and the hidden overlay. Final Round AI's free plan is preparation only, Cluely's Starter plan is limited, Parakeet AI gives a free first mock interview, and Interview Copilot offers a practice-interview download. Paid Meeting Flow plans start at ${startingPrice}/mo.`,
    },
    {
      q: "Which ones hide the overlay from screen sharing?",
      a: "Meeting Flow on every plan, free included. Final Round AI and Interview Copilot hide it on their paid plan, and Parakeet AI on Unlimited and Credits. Cluely hides it only on its $149.99/mo Pro + Undetectability tier. LockedIn AI says its desktop app is private when you share your screen but does not say which plans.",
    },
    {
      q: "Are these comparisons independent?",
      a: "No. We make Meeting Flow. To keep them fair, every competitor cell comes from that product's own public pages, figures from reviews are labelled as reported, and we only mark a row as ahead when both sides publish an answer. Where a competitor is better, such as unlimited usage or more platforms, the table says so.",
    },
    {
      q: "How current are the prices?",
      a: `Competitor details were read on ${COMPARE_REVIEWED_LABEL}. Vendors change prices and promotions often, so confirm on their pricing page before you buy.`,
    },
  ];
}

function Matrix({ rows }: { rows: { name: string; href?: string; facts: CompareFacts }[] }) {
  return (
    <div className="overflow-x-auto rounded-[22px] border border-white/[0.08] bg-[#07070a] shadow-card [scrollbar-width:thin] [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:shadow-panel">
      <table className="w-full min-w-[880px] border-collapse text-left">
        <caption className="sr-only">
          Meeting Flow and five alternatives: starting price, free plan, hidden overlay and platforms
        </caption>
        <thead>
          <tr className="border-b border-white/[0.08] text-[13px] font-semibold text-ink-tertiary [html[data-theme=light]_&]:border-black/[0.06]">
            <th scope="col" className="sticky left-0 z-10 w-[22%] bg-[#07070a] px-6 py-4 [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:text-[#171717]">
              Product
            </th>
            <th scope="col" className="w-[14%] px-4 py-4">Starts at</th>
            <th scope="col" className="w-[22%] px-4 py-4">Free plan</th>
            <th scope="col" className="w-[20%] px-4 py-4">Hidden from screen share</th>
            <th scope="col" className="w-[16%] px-4 py-4">Runs on</th>
            <th scope="col" className="w-[6%] px-4 py-4">
              <span className="sr-only">Comparison</span>
            </th>
          </tr>
        </thead>
        <tbody>
          {rows.map((row, index) => {
            const us = index === 0;
            return (
              <tr
                key={row.name}
                className={cn(
                  "border-b border-white/[0.05] last:border-b-0 align-top [html[data-theme=light]_&]:border-black/[0.06]",
                  us && "bg-brand-400/[0.06] [html[data-theme=light]_&]:bg-brand-50",
                )}
              >
                <th
                  scope="row"
                  className={cn(
                    "sticky left-0 z-10 px-6 py-5 text-left",
                    us ? "bg-[#140a05] shadow-[inset_2px_0_0_0_#ff5500] [html[data-theme=light]_&]:bg-brand-50" : "bg-[#07070a] [html[data-theme=light]_&]:bg-white",
                  )}
                >
                  {row.href ? (
                    <Link
                      href={row.href}
                      className="block font-display text-[16px] font-bold tracking-[-0.015em] text-white transition-colors duration-150 hover:text-brand-300 [html[data-theme=light]_&]:text-[#171717] [html[data-theme=light]_&]:hover:text-brand-400"
                    >
                      {row.name}
                    </Link>
                  ) : (
                    <span className="block font-display text-[16px] font-bold tracking-[-0.015em] text-white [html[data-theme=light]_&]:text-[#171717]">
                      {row.name}
                    </span>
                  )}
                  <span className="mt-0.5 block text-[12.5px] leading-snug font-normal text-ink-tertiary">
                    {row.facts.builtFor}
                  </span>
                </th>
                <td className={cn("px-4 py-5 text-[14px] leading-snug", us ? "font-semibold text-white [html[data-theme=light]_&]:text-[#171717]" : "text-ink-secondary")}>
                  {row.facts.from}
                </td>
                <td className={cn("px-4 py-5 text-[14px] leading-snug", us ? "text-white [html[data-theme=light]_&]:text-[#171717]" : "text-ink-secondary")}>
                  {row.facts.free}
                </td>
                <td className={cn("px-4 py-5 text-[14px] leading-snug", us ? "text-white [html[data-theme=light]_&]:text-[#171717]" : "text-ink-secondary")}>
                  <span className="flex gap-2">
                    <StatusMark state={row.facts.stealthState} />
                    <span>{row.facts.stealth}</span>
                  </span>
                </td>
                <td className={cn("px-4 py-5 text-[14px] leading-snug", us ? "text-white [html[data-theme=light]_&]:text-[#171717]" : "text-ink-secondary")}>
                  {row.facts.platforms}
                </td>
                <td className="px-4 py-5 text-right">
                  {row.href ? (
                    <Link
                      href={row.href}
                      aria-label={`Meeting Flow vs ${row.name}`}
                      className="group inline-flex size-11 items-center justify-center rounded-full border border-white/10 bg-white/[0.04] text-brand-300 transition-[transform,border-color,background-color] duration-150 ease-out active:scale-[0.94] [@media(hover:hover)]:hover:border-white/20 [@media(hover:hover)]:hover:bg-white/[0.08] [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-black/[0.02] [html[data-theme=light]_&]:text-brand-400 [html[data-theme=light]_&]:hover:bg-black/[0.05]"
                    >
                      <ArrowUpRight
                        className="size-4 transition-transform duration-150 ease-out group-hover:-translate-y-px group-hover:translate-x-px"
                        aria-hidden="true"
                      />
                    </Link>
                  ) : null}
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>
    </div>
  );
}

export default async function ComparePage() {
  const ctx = await getPageContext();
  const pages = comparePages(ctx);
  const faqs = hubFaqs(ctx.startingPrice);
  const crumbs: Crumb[] = [
    { name: "Home", path: "/" },
    { name: "Compare", path: PATH },
  ];
  const bySlug = new Map(pages.map((page) => [page.slug, page]));
  const rows = [
    { name: "Meeting Flow", facts: meetingFlowFacts(ctx) },
    ...pages.map((page) => ({ name: page.name, href: page.path, facts: page.facts })),
  ];

  return (
    <>
      <JsonLd
        graphs={[
          webPageJsonLd({
            path: PATH,
            name: TITLE,
            description: DESCRIPTION,
            dateModified: COMPARE_REVIEWED,
          }),
          breadcrumbJsonLd(crumbs),
          itemListJsonLd(
            pages.map((page) => ({ name: `${page.name} alternative`, path: page.path })),
          ),
          faqJsonLd(faqs),
        ]}
      />

      <ComparisonHero crumbs={crumbs} rows={rows} />

      <SeamSection id="matrix" className="py-12 sm:py-16 lg:py-20">
        <div className="max-w-2xl">
          <h2 className="font-display text-[clamp(1.75rem,4vw,2.5rem)] leading-[1.1] font-extrabold tracking-[-0.03em] text-balance text-white [html[data-theme=light]_&]:text-[#171717]">
            All six at a glance
          </h2>
          <p className="mt-3 text-[15px] leading-relaxed text-ink-secondary sm:text-base">
            Open a row for the full comparison.
          </p>
        </div>
        <div className="mt-9 lg:mt-12">
          <Matrix rows={rows} />
        </div>
      </SeamSection>

      <ComparisonPicks bySlug={bySlug} />

      <ComparisonMethod />

      <FaqSection faqs={faqs} />

      <CTASection
        badge="Try it first"
        title={<>Judge it on your own call.</>}
        description="Start on the free plan and run a real session before you decide."
      />
    </>
  );
}

function ComparisonHero({ crumbs, rows }: { crumbs: Crumb[]; rows: { name: string; href?: string; facts: CompareFacts }[] }) {
  return (
    <HeroShell>
      <div className="grid items-center gap-10 lg:grid-cols-[minmax(0,1.1fr)_minmax(0,0.9fr)] lg:gap-12">
        <div>
          <Breadcrumbs crumbs={crumbs} align="left" />
          <h1 className="font-display text-[clamp(2.1rem,4.4vw,3.4rem)] leading-[1.08] font-extrabold tracking-[-0.04em] text-balance text-white [html[data-theme=light]_&]:text-[#171717]">
            AI interview assistant alternatives, compared
          </h1>
          <p className="mt-4 max-w-md font-display text-[clamp(1rem,1.7vw,1.2rem)] leading-snug font-semibold tracking-[-0.015em] text-pretty text-ink-secondary">
            Price, free plan and hidden overlay, side by side.
          </p>
          <HeroActions />
          <a
            href="#method"
            className="mt-6 inline-flex items-center gap-2 text-[13px] text-ink-tertiary transition-colors duration-150 hover:text-white [html[data-theme=light]_&]:hover:text-[#171717]"
          >
            <ShieldCheck className="size-4 text-ink-secondary" aria-hidden="true" />
            Checked {COMPARE_REVIEWED_LABEL}
          </a>
        </div>
        <HubPriceChart rows={rows.map((row, index) => ({ ...row, us: index === 0 }))} />
      </div>
    </HeroShell>
  );
}

function ComparisonPicks({ bySlug }: { bySlug: Map<string, ComparePageContent> }) {
  return (
    <SeamSection glow="left">
      <div className="max-w-2xl">
        <h2 className="font-display text-[clamp(1.75rem,4vw,2.5rem)] leading-[1.1] font-extrabold tracking-[-0.03em] text-balance text-white [html[data-theme=light]_&]:text-[#171717]">
          If you care most about
        </h2>
        <p className="mt-3 text-[15px] leading-relaxed text-ink-secondary sm:text-base">
          Start from the one thing you won&rsquo;t compromise on.
        </p>
      </div>
      <ul className="mt-9 grid gap-4 md:grid-cols-2 lg:mt-12 lg:grid-cols-3">
        {PICKS.map((row) => {
          const Icon = row.icon;
          return (
            <li
              key={row.need}
              className="flex flex-col rounded-[22px] border border-white/[0.08] bg-gradient-to-b from-[#0b0b0f] to-[#060608] p-5 shadow-card sm:p-6 [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-panel"
            >
              <span className="flex size-10 items-center justify-center rounded-xl border border-brand-400/25 bg-brand-400/10 text-brand-300">
                <Icon className="size-[18px]" aria-hidden="true" />
              </span>
              <h3 className="mt-4 font-display text-[17px] leading-snug font-bold tracking-[-0.015em] text-white [html[data-theme=light]_&]:text-[#171717]">
                {row.need}
              </h3>
              <ul className="mt-4 -mx-2 flex flex-col">
                {row.picks.map((pick) => {
                  const target = pick.slug ? bySlug.get(pick.slug)?.path : "/pricing";
                  const first = pick.name === "Meeting Flow";
                  return (
                    <li key={`${row.need}-${pick.name}`}>
                      <Link
                        href={target ?? "/pricing"}
                        className="group/row flex min-h-11 items-center justify-between gap-3 rounded-xl px-2 py-2 transition-[background-color,transform] duration-150 ease-out active:scale-[0.985] [@media(hover:hover)]:hover:bg-white/[0.04] [html[data-theme=light]_&]:hover:bg-black/[0.03]"
                      >
                        <span className="flex items-center gap-2.5 text-[14.5px] font-semibold text-white [html[data-theme=light]_&]:text-[#171717]">
                          <span
                            aria-hidden="true"
                            className={cn(
                              "size-1.5 shrink-0 rounded-full",
                              first ? "bg-brand-400 shadow-[0_0_8px_#ff5500]" : "bg-white/25 [html[data-theme=light]_&]:bg-black/25",
                            )}
                          />
                          {pick.name}
                        </span>
                        <span className="flex items-center gap-2 text-[13px] text-ink-tertiary">
                          {pick.note}
                          <ArrowUpRight
                            className="size-3.5 opacity-0 transition-[opacity,transform] duration-150 ease-out group-hover/row:translate-x-px group-hover/row:-translate-y-px group-hover/row:opacity-100 group-focus-visible/row:opacity-100"
                            aria-hidden="true"
                          />
                        </span>
                      </Link>
                    </li>
                  );
                })}
              </ul>
            </li>
          );
        })}
      </ul>
    </SeamSection>
  );
}

function ComparisonMethod() {
  return (
    <SeamSection id="method">
      <div className="max-w-2xl">
        <h2 className="font-display text-[clamp(1.75rem,4vw,2.5rem)] leading-[1.1] font-extrabold tracking-[-0.03em] text-balance text-white [html[data-theme=light]_&]:text-[#171717]">
          How we compared
        </h2>
        <p className="mt-3 text-[15px] leading-relaxed text-ink-secondary sm:text-base">
          We make Meeting Flow, so every rival fact is sourced.
        </p>
      </div>
      <ul className="mt-9 grid gap-3 sm:grid-cols-2 lg:mt-12 lg:grid-cols-4">
        {[
          ["Public pages only", `Read on ${COMPARE_REVIEWED_LABEL}. Sources are linked.`],
          ["Reports are labelled", "Review-site figures are marked as reported."],
          ["Two answers to lead", "A row is marked ahead only when both sides publish."],
          ["Their wins are listed", "Where a rival is ahead, the table says so."],
        ].map(([title, body]) => (
          <li
            key={title}
            className="rounded-2xl border border-white/[0.08] bg-gradient-to-b from-[#0b0b0f] to-[#060608] px-5 py-5 [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-panel"
          >
            <h3 className="font-display text-[15.5px] font-bold tracking-[-0.015em] text-white [html[data-theme=light]_&]:text-[#171717]">{title}</h3>
            <p className="mt-1.5 text-[14px] leading-snug text-ink-secondary">{body}</p>
          </li>
        ))}
      </ul>
    </SeamSection>
  );
}
