import type { ComparePageContent, CompareGroup, CompareRow, ComparisonContext } from "../compare-pages";
import { COMPARE_REVIEWED, COMPARE_REVIEWED_LABEL } from "../seo-pages";
import { REPORT_CELL, NO_BOT } from "./shared";

const DETAILS: Pick<ComparePageContent, "slug" | "name" | "path" | "metaTitle" | "secondaryKeywords" | "headline" | "blurb" | "facts" | "sources" | "chooseThem" | "chooseUs" | "reviewed"> = {
  slug: "interview-copilot-alternative",
  name: "Interview Copilot",
  path: "/compare/interview-copilot-alternative",
  metaTitle: "Interview Copilot Alternative: Free to Start",
  secondaryKeywords: [
    "interviewcopilot ai alternative",
    "interview copilot ai alternative",
    "interview copilot vs meeting flow",
    "interview copilot pricing",
  ],
  headline: "The Interview Copilot alternative that starts free.",
  blurb: "Free to start; paid from a fifth of the price.",
  facts: {
    builtFor: "Job interviews",
    from: "$49/mo, one plan",
    fromMonthly: 49,
    free: "Practice-interview download",
    stealth: "Hidden on window or monitor share",
    stealthState: "yes",
    platforms: "macOS and Windows",
  },
  sources: [
    { label: "interviewcopilot.ai", url: "https://interviewcopilot.ai/", note: "Price, features, platforms, refund" },
  ],
  chooseThem: [
    "You want unlimited use on one flat plan.",
    "You want a 7-day money-back guarantee.",
    "You only do job interviews and want a single, simple plan.",
  ],
  chooseUs: [
    "You want to start on a free plan with live help.",
    "You want a smaller plan, or boost packs when a week gets busy.",
    "You also take client or sales calls.",
  ],
  reviewed: COMPARE_REVIEWED,
};

function priceRows(context: ComparisonContext): CompareRow[] {
  const { freeUs, price, ours, usage } = context;
  return [
    {
      feature: "Free plan",
      us: freeUs,
      them: {
        value: "A practice interview in the desktop app",
        state: "partial",
        note: "No card needed. No free live-interview tier is described.",
      },
      edge: "us",
    },
    {
      feature: "Cheapest paid plan",
      us: { value: `${price}/mo (Starter)`, state: "yes" },
      them: { value: "$49/mo, the only plan", state: "yes", note: "75% off yearly billing is advertised; the yearly price is not shown." },
      edge: "us",
    },
    {
      feature: "Plan sizes",
      us: { value: `${ours.length - 1} paid sizes plus credit boost packs`, state: "yes" },
      them: { value: "One plan, everything included", state: "partial" },
      edge: "us",
    },
    {
      feature: "Usage",
      us: usage,
      them: { value: "Unlimited use", state: "yes" },
      edge: "them",
    },
    {
      feature: "Refund terms",
      us: { value: "48 hours if under 5% of credits used", state: "partial" },
      them: { value: "100% money back within 7 days by email", state: "yes", note: "A refund ends access for the period it covers." },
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
      feature: "Coding help",
      us: { value: "Screen capture on every plan", state: "yes", note: "Advanced code analysis on Pro." },
      them: { value: "Coding mode: approach, code and complexity from one shortcut", state: "yes" },
      edge: "level",
    },
    {
      feature: "Résumé context",
      us: { value: "Résumé and job-description matching", state: "yes" },
      them: { value: "Résumé context", state: "yes" },
      edge: "level",
    },
    { feature: "After the call", us: REPORT_CELL, them: { value: "Not described", state: "no" }, edge: "us" },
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
          feature: "Overlay hidden on screen share",
          us: { value: "Every plan, Free included", state: "yes" },
          them: { value: "Hidden when you share a window or your whole monitor", state: "yes", note: "No technical detail is published." },
          edge: "level",
        },
        { feature: "Joins the call as a bot", us: NO_BOT, them: { value: "No bot; only you see answers", state: "yes" }, edge: "level" },
      ],
    },
    assistanceGroup(context),
    {
      title: "Platforms",
      rows: [
        {
          feature: "Desktop apps",
          us: { value: mf.platforms, state: "yes" },
          them: { value: "Native macOS and Windows apps", state: "yes", note: "Not a browser extension." },
          edge: windowsLive ? "level" : "them",
        },
      ],
    },
  ];
}

export function interviewCopilotComparison(context: ComparisonContext): ComparePageContent {
  const { price } = context;
  return {
    ...DETAILS,
    metaDescription: `An Interview Copilot alternative that starts free. Meeting Flow vs InterviewCopilot.ai: one $49/mo plan against a free plan and paid tiers from ${price}/mo.`,
    verdict: `InterviewCopilot.ai is one $49/mo plan with unlimited use and a 7-day money-back guarantee. Meeting Flow starts free with the overlay included and paid plans from ${price}/mo, but is metered in credits. Choose InterviewCopilot.ai for flat-rate unlimited interviews, Meeting Flow to start free or pay less.`,
    groups: comparisonGroups(context),
    plans: [
      { name: "Practice", price: "$0", monthly: 0, detail: "Practice interview in the desktop app", stealth: "partial" },
      {
        name: "Interview Copilot",
        price: "$49/mo",
        monthly: 49,
        detail: "One plan: unlimited use, screen analysis, coding mode",
        stealth: "yes",
      },
    ],
    faqs: [
      {
        q: "Is Meeting Flow an alternative to InterviewCopilot.ai?",
        a: `Yes. Both avoid meeting bots and stream answers into a private overlay. Meeting Flow adds a free plan and paid tiers from ${price}/mo.`,
      },
      {
        q: "How do the prices compare?",
        a: `InterviewCopilot.ai lists one $49/mo plan (checked ${COMPARE_REVIEWED_LABEL}). Meeting Flow has a free plan and paid plans from ${price}/mo, metered in credits where theirs is unlimited.`,
      },
    ],
  };
}
