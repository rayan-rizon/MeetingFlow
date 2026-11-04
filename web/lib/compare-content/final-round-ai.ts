import type { ComparePageContent, CompareGroup, CompareRow, ComparisonContext } from "../compare-pages";
import { COMPARE_REVIEWED, COMPARE_REVIEWED_LABEL } from "../seo-pages";
import { REPORT_CELL, NO_BOT } from "./shared";

const DETAILS: Pick<ComparePageContent, "slug" | "name" | "path" | "metaTitle" | "metaDescription" | "secondaryKeywords" | "headline" | "blurb" | "facts" | "sources" | "chooseThem" | "reviewed"> = {
  slug: "final-round-ai-alternative",
  name: "Final Round AI",
  path: "/compare/final-round-ai-alternative",
  metaTitle: "Final Round AI Alternative: Free to Start",
  metaDescription: `A Final Round AI alternative with live answers and a hidden overlay on the free plan. Meeting Flow vs Final Round AI on price, usage limits and platforms.`,
  secondaryKeywords: [
    "final round ai alternative",
    "final round ai alternatives",
    "final round ai vs meeting flow",
    "final round ai competitor",
    "cheaper than final round ai",
    "final round ai free",
  ],
  headline: "The Final Round AI alternative that's free to start.",
  blurb: "Live help and the overlay on Free, not only on Pro.",
  facts: {
    builtFor: "Interviews, every type",
    from: "$25/mo listed",
    fromMonthly: 25,
    free: "Prep tools only, no live sessions",
    stealth: "Pro plan only",
    stealthState: "partial",
    platforms: "macOS 14.4+ and Windows",
  },
  sources: [
    { label: "finalroundai.com/pricing", url: "https://www.finalroundai.com/pricing", note: "Plans, features, platforms" },
    {
      label: "OphyAI review",
      url: "https://ophyai.com/blog/career-advice/final-round-ai-pricing",
      note: "Third party, itself a competitor: monthly and yearly billing",
    },
  ],
  chooseThem: [
    "You only do job interviews and want every interview type covered.",
    "You want unlimited live sessions on one paid plan.",
    "You want mock interviews inside the same app.",
  ],
  reviewed: COMPARE_REVIEWED,
};

function priceRows(context: ComparisonContext): CompareRow[] {
  const { freeUs, price, usage } = context;
  return [
    {
      feature: "Free plan",
      us: freeUs,
      them: {
        value: "Prep only: goals, résumé and job-description parsing, checklist",
        state: "partial",
        note: "Live sessions need Pro. No free trial of them.",
      },
      edge: "us",
    },
    {
      feature: "Cheapest paid plan",
      us: { value: `${price}/mo (Starter)`, state: "yes" },
      them: {
        value: "$25/mo (Pro)",
        state: "yes",
        note: "Reviews report $25 is the yearly rate ($300 up front) and month to month is nearer $150. Check their checkout.",
      },
      edge: "us",
    },
    {
      feature: "Usage on paid plans",
      us: usage,
      them: { value: "Unlimited live sessions on Pro", state: "yes" },
      edge: "them",
    },
  ];
}

function priceGroup(context: ComparisonContext): CompareGroup {
  const { } = context;
  return {
    title: "Price and plans",
    rows: priceRows(context),
  };
}

function assistanceRows(context: ComparisonContext): CompareRow[] {
  const { mf } = context;
  return [
    {
      feature: "Screen and code help",
      us: {
        value: "Screen capture on every plan",
        state: "yes",
        note: "Advanced screen and code analysis on Pro.",
      },
      them: { value: "Screen help with auto-capture on Pro", state: "yes" },
      edge: "level",
    },
    {
      feature: "After the call",
      us: REPORT_CELL,
      them: { value: "Automatic AI debriefs on Pro", state: "yes" },
      edge: "level",
    },
    {
      feature: "Practice interviews",
      us: { value: "Not offered", state: "no" },
      them: { value: "Included with Pro", state: "yes" },
      edge: "them",
    },
    {
      feature: "Built for",
      us: { value: mf.builtFor, state: "yes" },
      them: { value: "Job interviews", state: "partial" },
      edge: "us",
    },
  ];
}

function assistanceGroup(context: ComparisonContext): CompareGroup {
  const { } = context;
  return {
    title: "Help during and after",
    rows: assistanceRows(context),
  };
}

function comparisonGroups(context: ComparisonContext): CompareGroup[] {
  const { mf, windowsLive } = context;
  return [
    priceGroup(context),
    {
      title: "Stealth",
      rows: [
        {
          feature: "Overlay hidden on the free plan",
          us: { value: "Yes", state: "yes" },
          them: { value: "Not listed for Free", state: "no" },
          edge: "us",
        },
        {
          feature: "Overlay hidden on paid plans",
          us: { value: "Every paid plan", state: "yes" },
          them: { value: "Included with Pro", state: "yes" },
          edge: "level",
        },
        { feature: "Joins the call as a bot", us: NO_BOT, them: { value: "No bot; desktop app", state: "yes" }, edge: "level" },
      ],
    },
    assistanceGroup(context),
    {
      title: "Platforms",
      rows: [
        {
          feature: "Desktop apps",
          us: { value: mf.platforms, state: "yes" },
          them: { value: "macOS 14.4+ and Windows", state: "yes" },
          edge: windowsLive ? "level" : "them",
        },
      ],
    },
  ];
}

export function finalRoundAiComparison(context: ComparisonContext): ComparePageContent {
  const { price, freeCredits } = context;
  return {
    ...DETAILS,
    verdict: `Final Round AI keeps live sessions and the hidden overlay on its paid Pro plan, with unlimited sessions. Meeting Flow runs both on the free plan and from ${price}/mo, but is metered in credits. Choose Final Round AI for interview-only, unlimited use; choose Meeting Flow to try live help first.`,
    groups: comparisonGroups(context),
    plans: [
      { name: "Free", price: "$0", monthly: 0, detail: "Interview prep tools, no live sessions", stealth: "no" },
      {
        name: "Pro",
        price: "$25/mo",
        monthly: 25,
        detail: "Unlimited live sessions, Stealth Mode, debriefs, practice interviews",
        stealth: "yes",
      },
    ],
    chooseUs: [
      "You want live answers and the overlay on a free plan first.",
      "You also take sales or client calls.",
      `You want to pay from ${price}/mo instead of $25 and up.`,
    ],
    faqs: [
      {
        q: "What is a good Final Round AI alternative?",
        a: `Meeting Flow, if you want live answers and a hidden overlay without paying first. The free plan has ${freeCredits} credits a month, and paid plans start at ${price}/mo.`,
      },
      {
        q: "Is Meeting Flow cheaper than Final Round AI?",
        a: `At the entry level, yes: ${price}/mo against the $25/mo Pro price Final Round AI lists. They offer unlimited live sessions on Pro, while Meeting Flow is metered in credits, so heavy daily use costs more on our higher plans. Prices checked ${COMPARE_REVIEWED_LABEL}.`,
      },
      {
        q: "Does Final Round AI have a free plan?",
        a: "Yes, for preparation: goals, résumé and job-description parsing and a checklist. Live interview sessions and Stealth Mode need the paid Pro plan.",
      },
    ],
  };
}
