import type { ComparePageContent, CompareGroup, ComparisonContext } from "../compare-pages";
import { COMPARE_REVIEWED, COMPARE_REVIEWED_LABEL } from "../seo-pages";
import { REPORT_CELL } from "./shared";

/**
 * Every Interview Coder fact below is from interviewcoder.co (home page plans,
 * FAQ list and refund policy), read on COMPARE_REVIEWED. Where its pages are
 * silent (mock interviews, a bot, per-plan stealth) the cell says "not stated".
 */
const DETAILS: Pick<ComparePageContent, "slug" | "name" | "path" | "metaTitle" | "metaDescription" | "secondaryKeywords" | "headline" | "blurb" | "facts" | "sources" | "chooseThem" | "chooseUs" | "reviewed"> = {
  slug: "interview-coder-alternative",
  name: "Interview Coder",
  path: "/compare/interview-coder-alternative",
  metaTitle: "Interview Coder Alternative: Free Plan and Pricing",
  metaDescription: `Looking for an Interview Coder alternative? Meeting Flow has live answers and a hidden overlay on a free plan; Interview Coder is $299/mo or $799 once, with no refunds.`,
  secondaryKeywords: [
    "interview coder alternative",
    "interview coder alternatives",
    "interview coder pricing",
    "is interview coder free",
    "interview coder vs meeting flow",
    "interview coder refund",
  ],
  headline: "The Interview Coder alternative with a free plan and a refund window.",
  blurb: "Live answers on a free plan, not a $299 month.",
  facts: {
    builtFor: "Coding and technical interviews",
    from: "$299/mo",
    fromMonthly: 299,
    free: "Free download, AI needs a subscription",
    stealth: "Hidden on screen share",
    stealthState: "yes",
    platforms: "Windows and macOS",
  },
  sources: [
    { label: "interviewcoder.co", url: "https://www.interviewcoder.co/", note: "Plans, prices, stealth, interview types" },
    { label: "interviewcoder.co/policies/refund", url: "https://www.interviewcoder.co/policies/refund", note: "No-refund policy" },
    { label: "interviewcoder.co/faq", url: "https://www.interviewcoder.co/faq", note: "Question list" },
  ],
  chooseThem: [
    "You want a one-time lifetime plan with unlimited use.",
    "You mostly sit coding and system design interviews.",
    "You are on Windows and want a desktop-only tool.",
  ],
  chooseUs: [
    "You want live answers and the overlay on a free plan.",
    "You want a refund window: 48 hours if under 5% of credits are used.",
    "You want a monthly price far under $299.",
  ],
  reviewed: COMPARE_REVIEWED,
};

function comparisonGroups(context: ComparisonContext): CompareGroup[] {
  const { freeUs, price, usage, mf, windowsLive } = context;
  return [
    {
      title: "Price and plans",
      rows: [
        {
          feature: "Free plan",
          us: freeUs,
          them: {
            value: "Free download; AI features need a subscription",
            state: "no",
            note: "No free usage limits are stated.",
          },
          edge: "us",
        },
        {
          feature: "Cheapest paid plan",
          us: { value: `${price}/mo (Starter)`, state: "yes" },
          them: { value: "$299/mo (Monthly Pro), listed down from $499", state: "yes" },
          edge: "us",
        },
        {
          feature: "Usage on paid plans",
          us: usage,
          them: {
            value: "1,000 credits a month, or unlimited on Lifetime",
            state: "partial",
            note: "Lifetime Pro is $799 once, listed down from $1,598.",
          },
          edge: "them",
        },
        {
          feature: "Money-back guarantee",
          us: { value: "48 hours if under 5% of credits used", state: "partial" },
          them: { value: "No refunds, all sales final", state: "no" },
          edge: "us",
        },
      ],
    },
    {
      title: "Stealth",
      rows: [
        {
          feature: "Hidden on screen share",
          us: { value: "Every plan, Free included", state: "yes" },
          them: {
            value: "Hidden on screen share and recording",
            state: "yes",
            note: "Which plans include it is not stated.",
          },
          edge: "level",
        },
      ],
    },
    {
      title: "Help during and after",
      rows: [
        {
          feature: "Coding interviews",
          us: { value: "Screen capture on every plan", state: "partial", note: "Advanced code analysis on Pro." },
          them: { value: "Built for coding, system design and more", state: "yes" },
          edge: "them",
        },
        {
          feature: "After the call",
          us: REPORT_CELL,
          them: { value: "Not stated", note: "Its pages mention live audio transcription." },
          edge: "level",
        },
        {
          feature: "Built for",
          us: { value: mf.builtFor, state: "yes" },
          them: { value: "Technical interviews of every type", state: "yes" },
          edge: "level",
        },
      ],
    },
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
          them: { value: "Windows and macOS", state: "yes" },
          edge: windowsLive ? "level" : "them",
        },
      ],
    },
  ];
}

export function interviewCoderComparison(context: ComparisonContext): ComparePageContent {
  const { ours, price, freeCredits } = context;
  return {
    ...DETAILS,
    verdict: `Interview Coder costs $299/mo or $799 once, and its free download needs a subscription for AI. It has no refunds. Meeting Flow runs from free to ${ours[ours.length - 1].price} with the overlay on every plan. Choose Interview Coder for a lifetime plan, Meeting Flow for a free start.`,
    groups: comparisonGroups(context),
    plans: [
      { name: "Free Download", price: "$0", monthly: 0, detail: "The app, with no AI features until you subscribe", stealth: "partial" },
      { name: "Monthly Pro", price: "$299/mo", monthly: 299, detail: "1,000 usage credits a month, audio support, all interview types", stealth: "yes" },
      { name: "Lifetime Pro", price: "$799 once", monthly: null, detail: "Unlimited lifetime access; all sales final", stealth: "yes" },
    ],
    faqs: [
      {
        q: "Is Interview Coder free?",
        a: `You can download it free, but its AI features need a subscription (checked ${COMPARE_REVIEWED_LABEL}). Meeting Flow's free plan includes live answers, the overlay and 5 screen captures: ${freeCredits} credits a month, no card.`,
      },
      {
        q: "How much does Interview Coder cost?",
        a: `Monthly Pro is $299/mo with 1,000 usage credits, and Lifetime Pro is $799 once (checked ${COMPARE_REVIEWED_LABEL}). Both are listed as discounted from $499 and $1,598. Meeting Flow's paid plans start at ${price}/mo.`,
      },
      {
        q: "Does Interview Coder offer refunds?",
        a: "No. Its refund policy says all sales are final. Meeting Flow refunds within 48 hours if you have used under 5% of your credits.",
      },
      {
        q: "What is a good Interview Coder alternative?",
        a: `Meeting Flow, if you want to start free. Paid plans start at ${price}/mo and every plan includes the hidden overlay.`,
      },
      {
        q: "Does Meeting Flow handle coding interviews?",
        a: "Yes. Capture the task for an approach and complexity. Free includes 5 captures a month, Starter and above have no cap beyond your credits, and advanced code analysis is on Pro.",
      },
    ],
  };
}
