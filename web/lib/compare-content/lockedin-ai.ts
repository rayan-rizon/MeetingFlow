import type { ComparePageContent, CompareGroup, CompareRow, ComparisonContext } from "../compare-pages";
import { COMPARE_REVIEWED, COMPARE_REVIEWED_LABEL } from "../seo-pages";
import { REPORT_CELL, NO_BOT } from "./shared";

const DETAILS: Pick<ComparePageContent, "slug" | "name" | "path" | "metaTitle" | "metaDescription" | "secondaryKeywords" | "headline" | "blurb" | "facts" | "sources" | "chooseThem" | "chooseUs" | "reviewed"> = {
  slug: "lockedin-ai-alternative",
  name: "LockedIn AI",
  path: "/compare/lockedin-ai-alternative",
  metaTitle: "LockedIn AI Alternative: Pricing and Free Plan",
  metaDescription: `Is LockedIn AI free? See its free start, pricing model and platforms against Meeting Flow, a LockedIn AI alternative with every price published.`,
  secondaryKeywords: [
    "lockedin ai alternative",
    "is lockedin ai free",
    "lockedin ai free plan",
    "lockedin ai pricing",
    "lockedin ai vs meeting flow",
    "lockedin ai competitor",
  ],
  headline: "The LockedIn AI alternative with every price published.",
  blurb: "Published prices and a free plan with live help.",
  facts: {
    builtFor: "Interviews and more",
    from: "Not on pricing page",
    fromMonthly: null,
    free: "Free start, limits not shown",
    stealth: "Private on screen share",
    stealthState: "partial",
    platforms: "Windows, macOS, iOS, Android",
  },
  sources: [
    { label: "lockedinai.com/pricing", url: "https://www.lockedinai.com/pricing", note: "Plan names, platforms, money-back guarantee" },
    {
      label: "OphyAI pricing review",
      url: "https://ophyai.com/blog/career-advice/lockedin-ai-pricing",
      note: "Third party, itself a competitor: price figures",
    },
  ],
  chooseThem: [
    "You want iOS or Android apps alongside the desktop one.",
    "You prefer credits that never expire, or a lifetime plan.",
    "You want a dedicated coding-interview product.",
  ],
  chooseUs: [
    "You want to see every price before you sign up.",
    "You want live answers and the overlay on a free plan.",
    "You also take client or sales calls.",
  ],
  reviewed: COMPARE_REVIEWED,
};

function priceRows(context: ComparisonContext): CompareRow[] {
  const { freeUs, ours } = context;
  return [
    {
      feature: "Free plan",
      us: freeUs,
      them: { value: "A free start; limits are not shown", state: "partial" },
      edge: "level",
    },
    {
      feature: "Prices published",
      us: { value: `Yes: Free, then ${ours.slice(1).map((p) => p.price.replace("/mo", "")).join(", ")} a month`, state: "yes" },
      them: {
        value: "Not on the public pricing page",
        state: "no",
        note: "Reviews report about $55/mo for Unlimited. Promotions change it, so check at checkout.",
      },
      edge: "us",
    },
    {
      feature: "How you pay",
      us: { value: "Monthly plans with credits that reset", state: "partial" },
      them: { value: "Unlimited, Credits that never expire, or Lifetime", state: "yes" },
      edge: "them",
    },
    {
      feature: "Money-back guarantee",
      us: { value: "48 hours if under 5% of credits used", state: "partial" },
      them: { value: "Mentioned; terms in their refund policy", state: "partial" },
      edge: "level",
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

function assistanceGroup(context: ComparisonContext): CompareGroup {
  const { mf } = context;
  return {
    title: "Help during and after",
    rows: [
      {
        feature: "Coding interviews",
        us: {
          value: "Screen capture on every plan",
          state: "partial",
          note: "Advanced code analysis on Pro.",
        },
        them: { value: "A dedicated Coding Interview Copilot", state: "yes" },
        edge: "them",
      },
      { feature: "After the call", us: REPORT_CELL, them: { value: "Real-time transcripts and summaries", state: "yes" }, edge: "level" },
      {
        feature: "Built for",
        us: { value: mf.builtFor, state: "yes" },
        them: { value: "Interviews, plus phone interview support", state: "yes" },
        edge: "level",
      },
    ],
  };
}

function comparisonGroups(context: ComparisonContext): CompareGroup[] {
  const { mf } = context;
  return [
    priceGroup(context),
    {
      title: "Stealth",
      rows: [
        {
          feature: "Hidden on screen share",
          us: { value: "Every plan, Free included", state: "yes" },
          them: { value: "Desktop app is private when you share your screen", state: "yes", note: "Which plans include it is not stated." },
          edge: "level",
        },
        { feature: "Joins the call as a bot", us: NO_BOT, them: { value: "Desktop and mobile apps, no bot", state: "yes" }, edge: "level" },
      ],
    },
    assistanceGroup(context),
    {
      title: "Platforms",
      rows: [
        {
          feature: "Apps",
          us: {
            value: mf.platforms,
            state: "yes",
            note: "Phone Companion shows live answers in your phone's browser over your Wi-Fi.",
          },
          them: { value: "Windows, macOS, iOS and Android", state: "yes" },
          edge: "them",
        },
      ],
    },
  ];
}

export function lockedInAiComparison(context: ComparisonContext): ComparePageContent {
  const { ours, price, freeCredits } = context;
  return {
    ...DETAILS,
    verdict: `LockedIn AI offers Unlimited, Credits and Lifetime plans on desktop and mobile, but its pricing page shows no prices. Meeting Flow publishes every plan, from free to ${ours[ours.length - 1].price}, with the overlay on all. Choose LockedIn for phone apps or never-expiring credits, Meeting Flow for clear pricing.`,
    groups: comparisonGroups(context),
    plans: [
      { name: "Free", price: "$0", monthly: 0, detail: "A free start; limits not shown", stealth: "partial" },
      {
        name: "Unlimited",
        price: "about $55/mo",
        monthly: 54.99,
        detail: "Tagged for technical interviews. Price is a review figure.",
        stealth: "partial",
        reported: true,
      },
      { name: "Credits", price: "Price not shown", monthly: null, detail: "Credits never expire", stealth: "partial" },
      { name: "Lifetime", price: "Price not shown", monthly: null, detail: "One payment", stealth: "partial" },
    ],
    faqs: [
      {
        q: "Is LockedIn AI free?",
        a: `It has a free start, but its pricing page does not say what the free tier includes, and its Unlimited, Credits and Lifetime plans are listed without prices (checked ${COMPARE_REVIEWED_LABEL}). Meeting Flow's free plan is spelled out: ${freeCredits} credits a month with live answers, the overlay and 5 screen captures, no card.`,
      },
      {
        q: "What is a good LockedIn AI alternative?",
        a: `Meeting Flow, if you want published prices and a free plan with live help. Paid plans start at ${price}/mo and every plan includes the hidden overlay.`,
      },
      {
        q: "How much does LockedIn AI cost?",
        a: `Its public pricing page lists Unlimited, Credits and Lifetime plans without prices (checked ${COMPARE_REVIEWED_LABEL}). Review sites report about $55/mo for Unlimited, with promotions that change it.`,
      },
      {
        q: "Does Meeting Flow handle coding interviews?",
        a: "Yes. Capture the task for an approach and complexity. Free includes 5 captures a month, Starter and above have no cap beyond your credits, and advanced code analysis is on Pro.",
      },
    ],
  };
}
