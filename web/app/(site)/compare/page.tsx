import type { Metadata } from "next";
import { CTASection } from "@/components/landing-primary/CTASection";
import {
  FindYourMatch,
  HowYouPay,
  HubHero,
  RivalByRival,
  SideBySide,
  money,
  type HubRow,
  type MatchPick,
  type Need,
  type PayGroup,
  type PayProduct,
  type Verdict,
} from "@/components/seo/compare-hub";
import { JsonLd } from "@/components/seo/json-ld";
import { FaqSection } from "@/components/seo/sections";
import {
  cheapestHidden,
  comparePages,
  meetingFlowFacts,
  meetingFlowPlans,
  type ComparePageContent,
} from "@/lib/compare-pages";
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

const PATH = "/compare";
const TITLE = "AI Interview Assistant Alternatives Compared";
const DESCRIPTION =
  "Cluely, Final Round AI, Interview Coder, Interview Copilot and Parakeet AI alternatives compared with Meeting Flow: price, free plan, hidden overlay, platforms.";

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
    "interview coder alternative",
    "real time ai assistant for job interviews and sales calls",
  ],
});

function hubFaqs(startingPrice: string, cluelyTier: string): Faq[] {
  return [
    {
      q: "Which AI interview assistant has a free plan?",
      a: `Meeting Flow's free plan includes live answers and the hidden overlay. Final Round AI's free plan is preparation only, Cluely's Starter plan is limited, Parakeet AI gives a free first mock interview, Interview Copilot offers a practice-interview download, and Interview Coder's free download needs a subscription for AI. Paid Meeting Flow plans start at ${startingPrice}/mo.`,
    },
    {
      q: "Which ones hide the overlay from screen sharing?",
      a: `Meeting Flow on every plan, free included. Final Round AI and Interview Copilot hide it on their paid plan, and Parakeet AI on Unlimited and Credits. Cluely hides it only on ${cluelyTier}. Interview Coder says its overlay stays hidden when you share your screen but does not say which plans.`,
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

/** "Free" for a zero price, otherwise "$25/mo". */
function perMonth(value: number): string {
  return value === 0 ? "Free" : `${money(value)}/mo`;
}

/**
 * The "Find your match" answers. Prices and plan names come from the
 * comparison data, so a price change updates the hub with the detail pages.
 * What is written here is only the framing and which product fits which need.
 */
function buildNeeds(rows: HubRow[], pages: ComparePageContent[]): Need[] {
  const bySlug = new Map(pages.map((page) => [page.slug, page]));
  const us = rows[0];

  const rival = (slug: string, why: string, figure?: string): MatchPick | null => {
    const page = bySlug.get(slug);
    return page ? { name: page.name, href: page.path, why, figure: figure ?? undefined } : null;
  };
  const filled = (picks: (MatchPick | null | undefined)[]) => picks.filter((pick): pick is MatchPick => pick != null);
  const planOf = (slug: string, planName: string) =>
    bySlug.get(slug)?.plans.find((plan) => plan.name === planName);

  const hidden = rows
    .map((row, index) => ({ row, us: index === 0, hidden: cheapestHidden(row.plans) }))
    .filter((entry): entry is typeof entry & { hidden: NonNullable<typeof entry.hidden> } => entry.hidden !== null)
    .sort((a, b) => a.hidden.monthly - b.hidden.monthly);
  const cheapestRival = hidden.find((entry) => !entry.us);

  const monthlyOf = (href: string) => pages.find((page) => page.path === href)?.facts.fromMonthly ?? Infinity;

  const finalRound = bySlug.get("final-round-ai-alternative");
  const interviewCopilot = bySlug.get("interview-copilot-alternative");
  const parakeet = bySlug.get("parakeet-ai-alternative");
  const cluely = bySlug.get("cluely-alternative");
  const interviewCoder = bySlug.get("interview-coder-alternative");

  return [
    {
      label: "Hidden overlay, lowest price",
      answer: cheapestRival
        ? `Meeting Flow hides its overlay on every plan, Free included. Rivals start at ${perMonth(cheapestRival.hidden.monthly)}.`
        : "Meeting Flow hides its overlay on every plan, Free included.",
      picks: hidden.map((entry) =>
        entry.us
          ? { name: us.name, href: "/pricing", why: "Every plan, Free included", figure: perMonth(entry.hidden.monthly), us: true }
          : {
              name: entry.row.name,
              href: entry.row.href ?? PATH,
              why: entry.hidden.plan.name === entry.row.name ? "Its one paid plan" : entry.hidden.plan.name,
              figure: perMonth(entry.hidden.monthly),
            },
      ),
    },
    {
      label: "Unlimited, flat price",
      answer: "Meeting Flow uses monthly credits. These four offer unlimited use.",
      picks: filled([
        finalRound && rival(finalRound.slug, "Unlimited live sessions on one paid plan", finalRound.facts.from),
        interviewCopilot && rival(interviewCopilot.slug, "Unlimited use on one flat plan", interviewCopilot.facts.from),
        parakeet && rival(parakeet.slug, "Unlimited calls and mock interviews", parakeet.facts.from),
        cluely && rival(cluely.slug, "Unlimited on Pro, but the overlay is hidden only on its top tier", cluely.facts.from),
      ]).sort((a, b) => monthlyOf(a.href) - monthlyOf(b.href)),
      footnote: "Cheapest first, as listed.",
    },
    {
      label: "A free plan",
      answer: `Start free with Meeting Flow: live answers and the overlay, ${us.facts.free}.`,
      picks: filled([
        { name: us.name, href: "/download", why: "Live answers and the overlay, no card", figure: "Free", us: true },
        cluely && rival(cluely.slug, cluely.facts.free, "Free"),
      ]),
      footnote: "Other free plans are practice-only, or need a subscription for AI.",
    },
    {
      label: "Phone or web app",
      answer: `Meeting Flow runs on ${us.facts.platforms}. These add phone or web apps.`,
      picks: filled([
        cluely && rival(cluely.slug, cluely.facts.platforms),
        parakeet && rival(parakeet.slug, parakeet.facts.platforms),
      ]),
    },
    {
      label: "Coding interviews",
      answer: "Meeting Flow reads the problem from a screen capture. These three are built for coding.",
      picks: filled([
        interviewCoder && rival(interviewCoder.slug, "Built for coding, system design and more"),
        parakeet && rival(parakeet.slug, "Full coding support, reads code on your screen"),
        interviewCopilot && rival(interviewCopilot.slug, "A coding mode: approach, code and complexity from one shortcut"),
        { name: us.name, href: "/pricing", why: "Screen captures on every plan; advanced code analysis on Pro", us: true },
      ]),
    },
    {
      label: "No monthly fee",
      answer: "Want no monthly fee? These two charge by credit or once.",
      picks: filled([
        parakeet &&
          rival(
            parakeet.slug,
            planOf(parakeet.slug, "Credits")?.detail ?? "Pay per credit",
            planOf(parakeet.slug, "Credits")?.price,
          ),
        interviewCoder &&
          rival(
            interviewCoder.slug,
            "One payment for unlimited use. All sales are final.",
            planOf(interviewCoder.slug, "Lifetime Pro")?.price,
          ),
      ]),
    },
  ];
}

function buildPayGroups(rows: HubRow[], pages: ComparePageContent[]): PayGroup[] {
  const bySlug = new Map(pages.map((page) => [page.slug, page]));
  const product = (slug: string): PayProduct | null => {
    const page = bySlug.get(slug);
    return page ? { name: page.name, href: page.path } : null;
  };
  const filled = (items: (PayProduct | null)[]) => items.filter((entry): entry is PayProduct => entry !== null);
  const us: PayProduct = { name: rows[0].name, href: "/pricing", us: true };

  return [
    {
      title: "One flat price",
      blurb: "Use it as much as you like for a fixed fee.",
      products: filled([
        product("cluely-alternative"),
        product("final-round-ai-alternative"),
        product("interview-copilot-alternative"),
              ]),
    },
    {
      title: "Credits you spend",
      blurb: "What you pay follows how much you use.",
      products: filled([us, product("parakeet-ai-alternative"), product("interview-coder-alternative")]),
    },
    {
      title: "Weekly, yearly or once",
      blurb: "Parakeet AI by the week or year, Interview Coder once for life.",
      products: filled([product("parakeet-ai-alternative"), product("interview-coder-alternative")]),
    },
  ];
}

function buildVerdicts(pages: ComparePageContent[]): Verdict[] {
  return pages
    .filter((page) => page.chooseThem.length > 0 && page.chooseUs.length > 0)
    .map((page) => ({
      name: page.name,
      href: page.path,
      builtFor: page.facts.builtFor,
      from: page.facts.from,
      them: page.chooseThem.slice(0, 3),
      us: page.chooseUs.slice(0, 3),
    }));
}

export default async function ComparePage() {
  const ctx = await getPageContext();
  const pages = comparePages(ctx);
  const crumbs: Crumb[] = [
    { name: "Home", path: "/" },
    { name: "Compare", path: PATH },
  ];
  const rows: HubRow[] = [
    { name: "Meeting Flow", facts: meetingFlowFacts(ctx), plans: meetingFlowPlans(ctx) },
    ...pages.map((page) => ({ name: page.name, href: page.path, facts: page.facts, plans: page.plans })),
  ];

  const cluelyTop = pages.find((page) => page.slug === "cluely-alternative");
  const cluelyHidden = cluelyTop ? cheapestHidden(cluelyTop.plans) : null;
  const cluelyTier = cluelyHidden ? `its ${cluelyHidden.plan.price} ${cluelyHidden.plan.name} tier` : "its top tier";
  const faqs = hubFaqs(ctx.startingPrice, cluelyTier);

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
          itemListJsonLd(pages.map((page) => ({ name: `${page.name} alternative`, path: page.path }))),
          faqJsonLd(faqs),
        ]}
      />

      <HubHero crumbs={crumbs} rows={rows} />
      <FindYourMatch needs={buildNeeds(rows, pages)} />
      <SideBySide rows={rows} />
      <RivalByRival verdicts={buildVerdicts(pages)} />
      <HowYouPay groups={buildPayGroups(rows, pages)} />
      <FaqSection faqs={faqs} />

      <CTASection
        badge="Try it first"
        title={<>Judge it on your own call.</>}
        description="Start on the free plan and run a real session before you decide."
      />
    </>
  );
}
