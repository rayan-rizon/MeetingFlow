import type { ComparePageContent, CompareGroup, CompareRow, ComparisonContext } from "../compare-pages";
import { COMPARE_REVIEWED, COMPARE_REVIEWED_LABEL } from "../seo-pages";
import { REPORT_CELL } from "./shared";

const DETAILS: Pick<ComparePageContent, "slug" | "name" | "path" | "metaTitle" | "secondaryKeywords" | "headline" | "blurb" | "facts" | "sources" | "chooseThem" | "reviewed"> = {
  slug: "parakeet-ai-alternative",
  name: "Parakeet AI",
  path: "/compare/parakeet-ai-alternative",
  metaTitle: "Parakeet AI Alternative: Free to Start",
  secondaryKeywords: [
    "parakeet ai alternative",
    "parakeet ai alternatives",
    "parakeet ai pricing",
    "is parakeet ai free",
    "parakeet ai vs meeting flow",
  ],
  headline: "The Parakeet AI alternative that starts free.",
  blurb: "Free live answers; paid from a third of the price.",
  facts: {
    builtFor: "Interviews and live calls",
    from: "$33.33/mo billed yearly",
    fromMonthly: 33.33,
    free: "First mock interview free",
    stealth: "Paid plans only",
    stealthState: "partial",
    platforms: "Windows, macOS, Chrome web",
  },
  sources: [
    { label: "parakeet-ai.com/pricing", url: "https://www.parakeet-ai.com/pricing", note: "Plans, prices, privacy mode, platforms" },
  ],
  chooseThem: [
    "You want unlimited calls and mock interviews on one plan.",
    "You want a web app, or to run it on Linux or a phone browser.",
    "You want mock interviews and full coding support in one app.",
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
        value: "First mock interview free, no card",
        state: "partial",
        note: "No free live-call tier is described.",
      },
      edge: "us",
    },
    {
      feature: "Cheapest paid plan",
      us: { value: `${price}/mo (Starter)`, state: "yes" },
      them: {
        value: "$33.33/mo billed yearly ($399.90)",
        state: "yes",
        note: "Month to month is $99.90. The weekly plan is $52.",
      },
      edge: "us",
    },
    {
      feature: "Pay as you go",
      us: { value: "Credit boost packs on paid plans", state: "partial" },
      them: {
        value: "Credits at $25 each, no subscription",
        state: "yes",
        note: "One credit covers two 30-minute sessions.",
      },
      edge: "them",
    },
    {
      feature: "Usage on subscriptions",
      us: usage,
      them: { value: "Unlimited calls and mock interviews", state: "yes" },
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

const stealthGroup: CompareGroup = {
  title: "Stealth",
  rows: [
    {
      feature: "Overlay hidden",
      us: { value: "Every plan, Free included", state: "yes" },
      them: { value: "Full privacy mode on Unlimited and Credits", state: "partial" },
      edge: "level",
    },
    {
      feature: "What it hides from",
      us: { value: "Screen sharing and recordings", state: "yes" },
      them: {
        value: "Screen share, Dock, Activity Monitor, tab switching, cursor",
        state: "yes",
        note: "Tested against Zoom, Teams, Meet, Webex, Lark and Chime, by their claim.",
      },
      edge: "them",
    },
  ],
};

function assistanceRows(context: ComparisonContext): CompareRow[] {
  const { mf } = context;
  return [
    {
      feature: "Coding help",
      us: { value: "Screen capture on every plan", state: "yes", note: "Advanced code analysis on Pro." },
      them: { value: "Full coding support; reads code on your screen", state: "yes" },
      edge: "them",
    },
    {
      feature: "Mock interviews",
      us: { value: "Not offered", state: "no" },
      them: { value: "Included", state: "yes" },
      edge: "them",
    },
    {
      feature: "Languages",
      us: {
        value: "60+ with the Soniox engine",
        state: "yes",
        note: "Choose it under Cloud Quality; it uses more credits than Smart Saver.",
      },
      them: { value: "50+ languages", state: "yes", note: "From their FAQ." },
      edge: "level",
    },
    { feature: "After the call", us: REPORT_CELL, them: { value: "Not described", state: "no" }, edge: "us" },
    {
      feature: "Built for",
      us: { value: mf.builtFor, state: "yes" },
      them: { value: "Interviews and live calls", state: "yes" },
      edge: "level",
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

function comparisonGroupsPlatformsRows(context: ComparisonContext): CompareRow[] {
  const { mf, windowsLive } = context;
  return [
    {
      feature: "Desktop apps",
      us: { value: mf.platforms, state: "yes" },
      them: { value: "Windows and macOS", state: "yes" },
      edge: windowsLive ? "level" : "them",
    },
    {
      feature: "Web and mobile",
      us: {
        value: "Desktop app, plus Phone Companion in your phone's browser",
        state: "partial",
        note: "Companion shows answers over your Wi-Fi; it does not run the call.",
      },
      them: {
        value: "Chrome web app, mobile web on iOS and Android",
        state: "yes",
        note: "A native mobile app is listed as coming.",
      },
      edge: "them",
    },
  ];
}

function comparisonGroupsPlatforms(context: ComparisonContext): CompareGroup {
  const { } = context;
  return {
    title: "Platforms",
    rows: comparisonGroupsPlatformsRows(context),
  };
}

function comparisonGroups(context: ComparisonContext): CompareGroup[] {
  const { } = context;
  return [
    priceGroup(context),
    stealthGroup,
    assistanceGroup(context),
    comparisonGroupsPlatforms(context),
  ];
}

export function parakeetAiComparison(context: ComparisonContext): ComparePageContent {
  const { price, freeCredits } = context;
  return {
    ...DETAILS,
    metaDescription: `A Parakeet AI alternative with live answers on a free plan. Meeting Flow vs Parakeet AI on price, usage limits, stealth and platforms, from ${price}/mo.`,
    verdict: `Parakeet AI sells Unlimited at $99.90/mo ($33.33/mo billed yearly) or pay-per-credit at $25 a credit, with a free first mock interview. Meeting Flow has a free plan with live answers and paid plans from ${price}/mo, but is metered in credits. Choose Parakeet for unlimited use and web access, Meeting Flow for the lower price.`,
    groups: comparisonGroups(context),
    plans: [
      { name: "Free", price: "$0", monthly: 0, detail: "First mock interview, no card", stealth: "partial" },
      { name: "Credits", price: "$39 for 3", monthly: null, detail: "$25 a credit; larger packs add bonus credits", stealth: "yes" },
      { name: "Unlimited, weekly", price: "$52/week", monthly: null, detail: "Unlimited calls and mock interviews", stealth: "yes" },
      { name: "Unlimited, yearly", price: "$33.33/mo", monthly: 33.33, detail: "Billed $399.90 a year", stealth: "yes" },
      { name: "Unlimited, monthly", price: "$99.90/mo", monthly: 99.9, detail: "Month to month", stealth: "yes" },
    ],
    chooseUs: [
      "You want live answers and the overlay on a free plan.",
      `You want paid plans from ${price}/mo, not $33.33 and up.`,
      "You want a structured report after each call.",
    ],
    faqs: [
      {
        q: "What is a good Parakeet AI alternative?",
        a: `Meeting Flow, if you want live answers and a hidden overlay on a free plan. Paid plans start at ${price}/mo, against Parakeet AI's $33.33/mo billed yearly.`,
      },
      {
        q: "Is Parakeet AI free?",
        a: `Only the first mock interview is described as free, with no card (checked ${COMPARE_REVIEWED_LABEL}). Live call sessions run on the Unlimited plan or on credits at $25 each. Meeting Flow's free plan has ${freeCredits} credits a month with live answers and the overlay.`,
      },
      {
        q: "How much does Parakeet AI cost?",
        a: "Unlimited is $99.90 a month, $399.90 a year ($33.33 a month) or $52 a week. Credits are $39 for 3, $78 for 8 and $117 for 15, so $25 each before bonuses. Prices change, so confirm on their page.",
      },
    ],
  };
}
