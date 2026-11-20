import type { ComparePageContent, CompareGroup, CompareRow, ComparisonContext } from "../compare-pages";
import { COMPARE_REVIEWED, COMPARE_REVIEWED_LABEL } from "../seo-pages";
import { REPORT_CELL, NO_BOT } from "./shared";

const DETAILS: Pick<ComparePageContent, "slug" | "name" | "path" | "metaTitle" | "metaDescription" | "secondaryKeywords" | "headline" | "verdict" | "blurb" | "facts" | "sources" | "chooseThem" | "chooseUs" | "reviewed"> = {
  slug: "cluely-alternative",
  name: "Cluely",
  path: "/compare/cluely-alternative",
  metaTitle: "Cluely Alternative: Meeting Flow vs Cluely",
  metaDescription: `Looking for Cluely alternatives? Meeting Flow hides its overlay on every plan, free included; Cluely charges $149.99/mo for that. Price and limits compared.`,
  secondaryKeywords: [
    "cluely alternative",
    "cluely alternatives",
    "free cluely alternative",
    "cluely vs meeting flow",
    "cluely competitor",
    "cheaper cluely alternative",
  ],
  headline: "The Cluely alternative with the overlay hidden on every plan.",
  verdict: `Cluely hides its overlay from screen sharing only on a $149.99/mo plan; its $19.99 Pro does not. Meeting Flow hides it on every plan, free included, but is metered in credits where Cluely Pro is unlimited. Choose Cluely for flat-rate heavy use, Meeting Flow when stealth matters.`,
  blurb: "Stealth on every plan, not a $149.99 tier.",
  facts: {
    builtFor: "Meetings and interviews",
    from: "$19.99/mo",
    fromMonthly: 19.99,
    free: "Limited responses and notes",
    stealth: "Only on $149.99/mo",
    stealthState: "no",
    platforms: "macOS and iOS; Windows 11 reported",
  },
  sources: [
    { label: "cluely.com/pricing", url: "https://cluely.com/pricing", note: "Plans, prices, stealth tier" },
    { label: "cluely.com", url: "https://cluely.com/", note: "No bot, notes, iOS app" },
  ],
  chooseThem: [
    "You want unlimited AI responses and notes on one flat price.",
    "You want an iPhone app alongside the desktop one.",
    "You mostly sit in business meetings and can live without the hidden overlay.",
  ],
  chooseUs: [
    "You need the overlay hidden from screen sharing without a $149.99 tier.",
    "You want to test a free plan that already includes it.",
    "You want a structured report after each call.",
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
        value: "Starter: limited AI responses and notes, up to 3 files",
        state: "partial",
        note: "No exact caps published.",
      },
      edge: "level",
    },
    {
      feature: "Cheapest paid plan",
      us: { value: `${price}/mo (Starter)`, state: "yes" },
      them: { value: "$19.99/mo (Pro)", state: "yes" },
      edge: "us",
    },
    {
      feature: "Usage on paid plans",
      us: usage,
      them: { value: "Unlimited AI responses and notes on Pro", state: "yes" },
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

function stealthRows(context: ComparisonContext): CompareRow[] {
  const { price } = context;
  return [
    {
      feature: "Overlay hidden on the free plan",
      us: { value: "Yes", state: "yes" },
      them: { value: "No", state: "no" },
      edge: "us",
    },
    {
      feature: "Overlay hidden on the cheapest paid plan",
      us: { value: `Yes, from ${price}/mo`, state: "yes" },
      them: { value: "No: Pro at $19.99/mo is not hidden", state: "no" },
      edge: "us",
    },
    {
      feature: "Price of the hidden overlay",
      us: { value: `Included, from ${price}/mo`, state: "yes" },
      them: { value: "$149.99/mo (Pro + Undetectability)", state: "partial" },
      edge: "us",
    },
    { feature: "Joins the call as a bot", us: NO_BOT, them: { value: "Never joins your meetings", state: "yes" }, edge: "level" },
  ];
}

function stealthGroup(context: ComparisonContext): CompareGroup {
  const { } = context;
  return {
    title: "Stealth",
    rows: stealthRows(context),
  };
}

function assistanceRows(context: ComparisonContext): CompareRow[] {
  const { } = context;
  return [
    {
      feature: "Meeting notes",
      us: REPORT_CELL,
      them: { value: "Instant notes; limited on Starter", state: "yes" },
      edge: "level",
    },
    {
      feature: "Your own context",
      us: {
        value: "Résumé, job description, saved profiles and reference documents",
        state: "yes",
        note: "Price sheets, briefs and notes are stored encrypted on your Mac. 1 profile on Free, 3 on Starter, 10 on Pro, unlimited on Premium.",
      },
      them: { value: "Custom instructions and file uploads", state: "yes", note: "3 files on Starter, unlimited on Pro." },
      edge: "level",
    },
    {
      feature: "AI models",
      us: { value: "Several models to pick from", state: "yes", note: "Claude Sonnet on Premium." },
      them: { value: "Latest models on Pro", state: "yes" },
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

function comparisonGroups(context: ComparisonContext): CompareGroup[] {
  const { mf } = context;
  return [
    priceGroup(context),
    stealthGroup(context),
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
          them: {
            value: "Desktop app and an iOS app",
            state: "yes",
            note: "Their pages name Mac and iOS; reviews report Windows 11 only, not Windows 10.",
          },
          edge: "them",
        },
      ],
    },
  ];
}

export function cluelyComparison(context: ComparisonContext): ComparePageContent {
  const { price } = context;
  return {
    ...DETAILS,
    groups: comparisonGroups(context),
    plans: [
      { name: "Starter", price: "$0", monthly: 0, detail: "Limited AI responses and notes, 3 files", stealth: "no" },
      { name: "Pro", price: "$19.99/mo", monthly: 19.99, detail: "Unlimited AI responses, notes and files", stealth: "no" },
      {
        name: "Pro + Undetectability",
        price: "$149.99/mo",
        monthly: 149.99,
        detail: "Everything in Pro, hidden from screen sharing",
        stealth: "yes",
      },
    ],
    faqs: [
      {
        q: "What are the best Cluely alternatives?",
        a: `The main ones are Meeting Flow, Final Round AI, Interview Coder, Interview Copilot and Parakeet AI. Meeting Flow works the same way as Cluely, with no bot in the call, and includes the hidden overlay on every plan. Paid plans start at ${price}/mo, and there is a free plan.`,
      },
      {
        q: "How much is Cluely's hidden overlay?",
        a: `Cluely lists it only on Pro + Undetectability at $149.99/mo, against $19.99/mo for Pro without it (checked ${COMPARE_REVIEWED_LABEL}). Meeting Flow hides the overlay from screen sharing and recordings on every plan, including Free.`,
      },
      {
        q: "Is Meeting Flow unlimited like Cluely Pro?",
        a: "No. Meeting Flow is metered in credits that reset each month, which is how the lower prices work. Cluely Pro lists unlimited AI responses and notes.",
      },
    ],
  };
}
