import { FREE_PLAN } from "@/lib/plans";

/**
 * Copy and facts for the search-landing and comparison pages.
 *
 * Keep it short: these pages are skimmed, so every card, step and answer is a
 * line or two. Product claims are limited to what the site already states
 * elsewhere (pricing FAQ, plan table, homepage schema). Competitor facts come
 * from their own public pages, checked on COMPARE_REVIEWED, each with its
 * source linked. Where something could not be confirmed it says "Not stated"
 * rather than guessing, and no page claims a number (latency, accuracy, user
 * counts) we have not measured. Re-check the competitor rows when
 * COMPARE_REVIEWED gets old.
 */

export type Faq = { q: string; a: string };

/** Values that change with releases and pricing, resolved when the page renders. */
export type PageContext = {
  /** e.g. "$9.99" — lowest paid monthly price in the live catalogue. */
  startingPrice: string;
  /** e.g. "macOS 14+ (Apple silicon); Windows is in development". */
  platforms: string;
  /** Table-sized version of `platforms`, e.g. "macOS" or "macOS and Windows". */
  platformsShort: string;
};

export type IconKey =
  | "mic"
  | "user"
  | "briefcase"
  | "monitor"
  | "eye-off"
  | "file"
  | "checks"
  | "shield"
  | "trend";

export const COMPARE_REVIEWED = "2026-10-18";
export const COMPARE_REVIEWED_LABEL = "18 October 2026";

const CREDITS = FREE_PLAN.fallbackCredits;

/* ────────────────────────────────────────────────────────────────────────────
   Search-landing pages
   ──────────────────────────────────────────────────────────────────────────── */

type Heading = { badge: string; title: string; accent: string; description: string };

export type LandingPageContent = {
  path: string;
  metaTitle: string;
  metaDescription: string;
  primaryKeyword: string;
  secondaryKeywords: string[];
  breadcrumbName: string;
  eyebrow: string;
  headline: string;
  accent: string;
  intro: string;
  chips: string[];
  featuresHeading: Heading;
  features: { icon: IconKey; title: string; body: string }[];
  stepsHeading: Heading;
  steps: { title: string; body: string }[];
  uses: string[];
  usesLabel: string;
  responsibleUse: string;
  faqs: Faq[];
  related: { label: string; path: string }[];
  reviewed: string;
};

const CHIPS = ["No bot joins the call", "Hidden on screen share", "Free plan"];
const RESPONSIBLE =
  "It suggests, you decide. Follow the rules on AI help for your interview, and read every suggestion first.";

export function interviewAssistantPage(ctx: PageContext): LandingPageContent {
  return {
    path: "/ai-interview-assistant",
    metaTitle: "AI Interview Assistant for Live Interviews",
    metaDescription: `A live AI interview assistant that hears each question and streams an answer from your résumé. Free plan, paid from ${ctx.startingPrice}/mo.`,
    primaryKeyword: "ai interview assistant",
    secondaryKeywords: [
      "live ai interview assistant",
      "ai interview answers",
      "real time interview assistant",
      "ai interview helper",
      "interview assistant for mac",
    ],
    breadcrumbName: "AI interview assistant",
    eyebrow: "AI interview assistant",
    headline: "An interview assistant that",
    accent: "answers as they ask.",
    intro: "Hears each question, then streams an answer from your résumé into a private overlay.",
    chips: CHIPS,
    featuresHeading: {
      badge: "Features",
      title: "Built for the",
      accent: "live interview.",
      description: "Everything appears in a private overlay only you can see.",
    },
    features: [
      { icon: "mic", title: "Hears the question", body: "Starts answering when it ends." },
      { icon: "user", title: "Knows your background", body: "Answers from your résumé." },
      { icon: "briefcase", title: "Matches the role", body: "Uses the job description (paid plans)." },
      { icon: "monitor", title: "Reads your screen", body: "Coding tasks and shared docs." },
      { icon: "eye-off", title: "Private overlay", body: "Hidden from screen share on every plan." },
      { icon: "file", title: "Report afterwards", body: "Full transcript and summary." },
    ],
    stepsHeading: {
      badge: "How it works",
      title: "From install to",
      accent: "answer.",
      description: "Four steps, no plug-in and no bot.",
    },
    steps: [
      { title: "Add your résumé", body: "Upload it once." },
      { title: "Start your call", body: "Zoom, Meet, Teams or any app." },
      { title: "Read the answer", body: "Use it in your own words." },
      { title: "Review the session", body: "Transcript and report." },
    ],
    usesLabel: "Made for every round",
    uses: ["Behavioral", "Technical & coding", "Recruiter screens", "Case interviews"],
    responsibleUse: RESPONSIBLE,
    faqs: [
      {
        q: "What is an AI interview assistant?",
        a: "Software that hears your interview and suggests answers live. Meeting Flow draws on your résumé, the job description and your screen.",
      },
      {
        q: "Is there a free plan?",
        a: `Yes: ${CREDITS} credits a month, live answers and the overlay, with no card. Paid plans start at ${ctx.startingPrice}/mo.`,
      },
      {
        q: "Can the interviewer see it?",
        a: "No bot joins, and the overlay is excluded from screen sharing and recordings on every plan. Check their rules on AI help first.",
      },
      {
        q: "Which apps does it work with?",
        a: `Zoom, Meet, Teams, Webex, Slack huddles and Discord. Today: ${ctx.platforms}.`,
      },
      {
        q: "Does it help with coding interviews?",
        a: "Yes. Capture the problem for an approach and complexity. Free includes 5 captures a month, Starter and above have no cap beyond your credits, and code analysis is on Pro.",
      },
    ],
    related: [
      { label: "Interview copilot", path: "/interview-copilot" },
      { label: "Compare alternatives", path: "/compare" },
      { label: "Pricing", path: "/pricing" },
    ],
    reviewed: COMPARE_REVIEWED,
  };
}

export function interviewCopilotPage(ctx: PageContext): LandingPageContent {
  return {
    path: "/interview-copilot",
    metaTitle: "AI Interview Copilot for Live Interviews",
    metaDescription: `An AI interview copilot that prepares from your résumé, guides you live and reviews the session after. Start free; paid plans from ${ctx.startingPrice}/mo.`,
    primaryKeyword: "ai interview copilot",
    secondaryKeywords: [
      "interview copilot",
      "ai copilot for interviews",
      "live interview copilot",
      "interview copilot for mac",
    ],
    breadcrumbName: "Interview copilot",
    eyebrow: "AI interview copilot",
    headline: "An interview copilot that knows",
    accent: "your story.",
    intro: "Learns your background, guides you live and reviews the call after.",
    chips: CHIPS,
    featuresHeading: {
      badge: "Features",
      title: "One copilot,",
      accent: "start to finish.",
      description: "Before, during and after the interview.",
    },
    features: [
      { icon: "user", title: "Your profile", body: "Built from your résumé." },
      { icon: "briefcase", title: "Role matching", body: "Uses the job description (paid plans)." },
      { icon: "mic", title: "Live suggestions", body: "Streams as the question ends." },
      { icon: "monitor", title: "Screen context", body: "Code and shared documents." },
      { icon: "trend", title: "Feedback", body: "Analytics on Pro and Premium." },
      { icon: "eye-off", title: "No bot, no plug-in", body: "A desktop app with a private overlay." },
    ],
    stepsHeading: {
      badge: "How it works",
      title: "Prepare, run,",
      accent: "improve.",
      description: "A simple loop for every interview.",
    },
    steps: [
      { title: "Build your profile", body: "Upload your résumé." },
      { title: "Do a practice call", body: "Try it with a friend." },
      { title: "Use it live", body: "Glance, then answer." },
      { title: "Debrief", body: "Read the report." },
    ],
    usesLabel: "Great for",
    uses: ["Career changers", "Multi-round loops", "Technical roles"],
    responsibleUse: RESPONSIBLE,
    faqs: [
      {
        q: "What is an AI interview copilot?",
        a: "A tool that supports you before, during and after an interview: it learns your background, suggests answers live and reviews the session.",
      },
      {
        q: "How is it different from a chatbot?",
        a: "A chatbot waits for you to type. A copilot hears the call and prepares an answer as the question ends.",
      },
      {
        q: "Can I try it for free?",
        a: `Yes: ${CREDITS} credits a month with live answers and the overlay, no card. Paid plans start at ${ctx.startingPrice}/mo.`,
      },
      {
        q: "What does it run on?",
        a: `Today: ${ctx.platforms}. It works with Zoom, Meet, Teams, Webex, Slack and Discord.`,
      },
    ],
    related: [
      { label: "AI interview assistant", path: "/ai-interview-assistant" },
      { label: "Client calls", path: "/freelance-client-calls" },
      { label: "Compare alternatives", path: "/compare" },
    ],
    reviewed: COMPARE_REVIEWED,
  };
}

export function clientCallsPage(ctx: PageContext): LandingPageContent {
  return {
    path: "/freelance-client-calls",
    metaTitle: "AI Assistant for Freelancers and Client Calls",
    metaDescription: `A personal AI assistant for freelance client calls: live answers from your proposal, scope and pricing, plus a call report. Free plan, from ${ctx.startingPrice}/mo.`,
    primaryKeyword: "ai assistant for freelancers",
    secondaryKeywords: [
      "ai assistant for client calls",
      "freelance client call assistant",
      "ai for discovery calls",
      "client call notes ai",
    ],
    breadcrumbName: "Freelance client calls",
    eyebrow: "For freelancers",
    headline: "Live answers on client calls,",
    accent: "from your documents.",
    intro: "Suggests replies from your proposal and scope, then leaves a report of next steps.",
    chips: ["No bot in the call", "Hidden on screen share", "Free plan"],
    featuresHeading: {
      badge: "Features",
      title: "Ready for",
      accent: "the client call.",
      description: "Your scope, rates and notes, one glance away.",
    },
    features: [
      { icon: "file", title: "Your documents", body: "Proposals, scope and pricing." },
      { icon: "mic", title: "Live transcript", body: "You and the client, separated." },
      { icon: "monitor", title: "Shared screens", body: "Ask about a brief on screen." },
      { icon: "checks", title: "Next steps", body: "Commitments and action items." },
      { icon: "eye-off", title: "No bot", body: "Clients see only you." },
      { icon: "shield", title: "Private overlay", body: "Hidden when you share." },
    ],
    stepsHeading: {
      badge: "How it works",
      title: "Prepared in",
      accent: "four steps.",
      description: "From proposal to follow-up email.",
    },
    steps: [
      { title: "Load context", body: "Add the proposal and rates." },
      { title: "Take the call", body: "Zoom, Meet, Teams or any app." },
      { title: "Check the facts", body: "Glance at scope and pricing." },
      { title: "Send the recap", body: "Use the report's action items." },
    ],
    usesLabel: "Useful on",
    uses: ["Discovery calls", "Scope changes", "Rate talks", "Status updates"],
    responsibleUse:
      "Tell people you are transcribing where the law or good practice requires it. You stay responsible for what you promise.",
    faqs: [
      {
        q: "Can an AI assistant help on client calls?",
        a: "Yes. Meeting Flow suggests answers from the proposals and notes you add, then gives you a transcript and report of next steps.",
      },
      {
        q: "How is it different from a notetaker?",
        a: "A notetaker summarizes afterwards, usually with a bot. Meeting Flow helps you answer during the call and joins no bot.",
      },
      {
        q: "What can I add?",
        a: "Proposals, scopes, pricing sheets and notes. Saved profiles keep them per client: 1 on Free, 3 on Starter, 10 on Pro, unlimited on Premium.",
      },
      {
        q: "How much does it cost?",
        a: `Free: ${CREDITS} credits a month, no card. Paid plans start at ${ctx.startingPrice}/mo.`,
      },
    ],
    related: [
      { label: "AI interview assistant", path: "/ai-interview-assistant" },
      { label: "Pricing", path: "/pricing" },
      { label: "Security", path: "/security" },
    ],
    reviewed: COMPARE_REVIEWED,
  };
}

/* ────────────────────────────────────────────────────────────────────────────
   Comparison pages
   ──────────────────────────────────────────────────────────────────────────── */

export type CompareRow = { feature: string; us: string; them: string };

export type ComparePageContent = {
  slug: string;
  /** Competitor display name, e.g. "Final Round AI". */
  name: string;
  path: string;
  metaTitle: string;
  metaDescription: string;
  secondaryKeywords: string[];
  headline: string;
  accent: string;
  intro: string;
  /** One line for the /compare hub card. */
  blurb: string;
  sourceUrl: string;
  sourceLabel: string;
  chooseThem: string[];
  chooseUs: string[];
  rows: CompareRow[];
  faqs: Faq[];
  reviewed: string;
};

/** The Meeting Flow column, shared by every comparison. */
function us(ctx: PageContext) {
  return {
    builtFor: "Interviews and calls",
    stealth: "Every plan, Free too",
    screen: "Starter and up; code on Pro",
    onDevice: "Optional (Whisper)",
    free: `${CREDITS} credits a month`,
    price: `${ctx.startingPrice}/mo`,
    platforms: ctx.platformsShort,
  };
}

export function comparePages(ctx: PageContext): ComparePageContent[] {
  const mf = us(ctx);
  const price = ctx.startingPrice;

  return [
    {
      slug: "final-round-ai-alternative",
      name: "Final Round AI",
      path: "/compare/final-round-ai-alternative",
      metaTitle: "Final Round AI Alternative Compared",
      metaDescription: `Meeting Flow vs Final Round AI: price, screen-share stealth, screen and code support and free plan, compared side by side. Paid from ${price}/mo.`,
      secondaryKeywords: [
        "final round ai alternative",
        "final round ai vs meeting flow",
        "final round ai competitor",
        "cheaper than final round ai",
      ],
      headline: "A Final Round AI alternative with",
      accent: "stealth on Free.",
      intro: "Same live answers and screen support, with the overlay on every plan and a lower entry price.",
      blurb: "Stealth on every plan, from a lower price.",
      sourceUrl: "https://www.finalroundai.com/",
      sourceLabel: "finalroundai.com",
      chooseThem: ["You want an interview-only product.", "Its Pro-tier billing suits you."],
      chooseUs: [
        "You want stealth on the free plan.",
        "You also take client or sales calls.",
        "You want a lower entry price.",
      ],
      rows: [
        { feature: "Built for", us: mf.builtFor, them: "Interviews" },
        { feature: "Stealth overlay", us: mf.stealth, them: "Paid plans only" },
        { feature: "Screen and code", us: mf.screen, them: "Screen and code" },
        { feature: "On-device transcription", us: mf.onDevice, them: "Not stated" },
        { feature: "Free plan", us: mf.free, them: "See their site" },
        { feature: "Starting price", us: mf.price, them: "From $25/mo" },
        { feature: "Platforms", us: mf.platforms, them: "See their site" },
      ],
      faqs: [
        {
          q: "What is a good Final Round AI alternative?",
          a: `Meeting Flow, if you want stealth on the free plan, client-call support and an entry price of ${price}/mo.`,
        },
        {
          q: "Is Meeting Flow cheaper?",
          a: `Paid plans start at ${price}/mo, with a free plan. Final Round AI listed plans from $25/mo on ${COMPARE_REVIEWED_LABEL}; check both pricing pages.`,
        },
      ],
      reviewed: COMPARE_REVIEWED,
    },
    {
      slug: "cluely-alternative",
      name: "Cluely",
      path: "/compare/cluely-alternative",
      metaTitle: "Cluely Alternative Compared",
      metaDescription: `Meeting Flow vs Cluely compared: price, screen-share stealth tiers, screen context and free plan. A Cluely alternative from ${price}/mo, with a free plan.`,
      secondaryKeywords: [
        "cluely alternative",
        "cluely vs meeting flow",
        "cluely competitor",
        "cheaper cluely alternative",
      ],
      headline: "A Cluely alternative with",
      accent: "stealth on every plan.",
      intro: "The same bot-free approach, with the overlay included from the free plan up.",
      blurb: "Same bot-free approach, stealth included.",
      sourceUrl: "https://cluely.com/pricing",
      sourceLabel: "cluely.com/pricing",
      chooseThem: ["You want one assistant for every kind of meeting.", "You need its higher-tier features."],
      chooseUs: [
        "You want stealth without a premium tier.",
        "You want a free plan to test first.",
        "You want a post-call report.",
      ],
      rows: [
        { feature: "Built for", us: mf.builtFor, them: "All calls" },
        { feature: "Stealth overlay", us: mf.stealth, them: "Higher tier ($149.99/mo)" },
        { feature: "Screen context", us: mf.screen, them: "Screen" },
        { feature: "On-device transcription", us: mf.onDevice, them: "Not stated" },
        { feature: "Free plan", us: mf.free, them: "See their site" },
        { feature: "Starting price", us: mf.price, them: "$19.99/mo" },
        { feature: "Platforms", us: mf.platforms, them: "See their site" },
      ],
      faqs: [
        {
          q: "What is a good Cluely alternative?",
          a: `Meeting Flow works the same way, with no bot, and includes the overlay on every plan. Paid plans start at ${price}/mo.`,
        },
        {
          q: "Is stealth available on the free plan?",
          a: "Yes. The overlay is excluded from screen sharing and recordings on every plan, including Free.",
        },
      ],
      reviewed: COMPARE_REVIEWED,
    },
    {
      slug: "lockedin-ai-alternative",
      name: "LockedIn AI",
      path: "/compare/lockedin-ai-alternative",
      metaTitle: "LockedIn AI Alternative Compared",
      metaDescription: `Meeting Flow vs LockedIn AI: plans, stealth, coding support and free tier compared. A LockedIn AI alternative with a free plan and paid from ${price}/mo.`,
      secondaryKeywords: [
        "lockedin ai alternative",
        "lockedin ai vs meeting flow",
        "lockedin ai competitor",
      ],
      headline: "A LockedIn AI alternative for",
      accent: "interviews and client calls.",
      intro: "A bot-free assistant with a free plan, a published starting price and a report after every call.",
      blurb: "Interviews and client calls, from a free plan.",
      sourceUrl: "https://www.lockedinai.com/pricing",
      sourceLabel: "lockedinai.com/pricing",
      chooseThem: ["You want an interview-only product.", "You mainly want its coding support."],
      chooseUs: [
        "You want one tool for interviews and client calls.",
        "You want stealth on every plan.",
        "You want a published entry price.",
      ],
      rows: [
        { feature: "Built for", us: mf.builtFor, them: "Interviews" },
        { feature: "Stealth overlay", us: mf.stealth, them: "Desktop only" },
        { feature: "Coding support", us: mf.screen, them: "Coding support" },
        { feature: "On-device transcription", us: mf.onDevice, them: "Not stated" },
        { feature: "Free plan", us: mf.free, them: "See their site" },
        { feature: "Starting price", us: mf.price, them: "Depends on plan" },
        { feature: "Platforms", us: mf.platforms, them: "See their site" },
      ],
      faqs: [
        {
          q: "What is a good LockedIn AI alternative?",
          a: `Meeting Flow, if you want answers from your own résumé and documents, a free plan and client-call support. Paid plans start at ${price}/mo.`,
        },
        {
          q: "Does it handle coding interviews?",
          a: "Yes. Capture the task for an approach and complexity. Free includes 5 captures a month, Starter and above have no cap beyond your credits, and code analysis is on Pro.",
        },
      ],
      reviewed: COMPARE_REVIEWED,
    },
    {
      slug: "interview-copilot-alternative",
      name: "Interview Copilot",
      path: "/compare/interview-copilot-alternative",
      metaTitle: "Interview Copilot Alternative Compared",
      metaDescription: `Meeting Flow vs InterviewCopilot.ai: plans, pricing, platforms and free tier compared. Paid plans from ${price}/mo, a free plan, and the overlay on every plan.`,
      secondaryKeywords: [
        "interviewcopilot ai alternative",
        "interview copilot ai alternative",
        "interview copilot vs meeting flow",
        "interview copilot pricing",
      ],
      headline: "An Interview Copilot alternative with",
      accent: "a free plan.",
      intro: "Similar live help, starting free instead of at $49 a month, with plan sizes to choose from.",
      blurb: "Start free instead of at $49/mo.",
      sourceUrl: "https://interviewcopilot.ai/",
      sourceLabel: "interviewcopilot.ai",
      chooseThem: ["You need Windows today.", "You want one plan and its money-back guarantee."],
      chooseUs: [
        "You want to start on a free plan.",
        "You want a plan size, plus credit packs.",
        "You also take client calls.",
      ],
      rows: [
        { feature: "Built for", us: mf.builtFor, them: "Job interviews" },
        { feature: "Stealth overlay", us: mf.stealth, them: "Hidden on window or monitor share" },
        { feature: "Screen and code", us: mf.screen, them: "Coding mode" },
        { feature: "On-device transcription", us: mf.onDevice, them: "Not stated" },
        { feature: "Free plan", us: mf.free, them: "Free practice download" },
        { feature: "Starting price", us: mf.price, them: "$49/mo, one plan" },
        { feature: "Platforms", us: mf.platforms, them: "macOS and Windows" },
      ],
      faqs: [
        {
          q: "Is Meeting Flow an alternative to InterviewCopilot.ai?",
          a: `Yes. Both avoid meeting bots and stream answers into a private overlay. Meeting Flow adds a free plan and paid tiers from ${price}/mo.`,
        },
        {
          q: "How do the prices compare?",
          a: `InterviewCopilot.ai listed one $49/mo plan on ${COMPARE_REVIEWED_LABEL}. Meeting Flow has a free plan and paid plans from ${price}/mo.`,
        },
      ],
      reviewed: COMPARE_REVIEWED,
    },
    {
      slug: "natively-alternative",
      name: "Natively",
      path: "/compare/natively-alternative",
      metaTitle: "Natively Alternative Compared",
      metaDescription: `Meeting Flow vs Natively: a free open-source assistant against a hosted one with plans from ${price}/mo. Compare privacy, stealth, platforms and support.`,
      secondaryKeywords: [
        "natively alternative",
        "natively ai alternative",
        "natively vs meeting flow",
        "heynatively alternative",
      ],
      headline: "A Natively alternative if you want",
      accent: "a hosted, supported app.",
      intro: "Natively is free and source-available. Meeting Flow is a hosted service with plans, a report and support.",
      blurb: "A hosted, supported alternative.",
      sourceUrl: "https://heynatively.com/",
      sourceLabel: "heynatively.com",
      chooseThem: ["You want it free and source-available.", "You want it fully local, or need Windows today."],
      chooseUs: [
        "You want a hosted service with support.",
        "You want answers from your documents and screen.",
        "You want a structured post-call report.",
      ],
      rows: [
        { feature: "Built for", us: mf.builtFor, them: "Meetings and interviews" },
        { feature: "Cost", us: `Free plan; paid from ${mf.price}`, them: "Free for personal use" },
        { feature: "Licence", us: "Hosted service", them: "Source-available" },
        { feature: "Stealth overlay", us: mf.stealth, them: "Built in" },
        { feature: "Where it runs", us: "App plus relay; optional on-device", them: "Local (their claim)" },
        { feature: "Platforms", us: mf.platforms, them: "macOS and Windows" },
      ],
      faqs: [
        {
          q: "What is the difference from Natively?",
          a: "Natively is a free, source-available app that runs locally. Meeting Flow is a hosted service with a free plan, paid tiers and support.",
        },
        {
          q: "Can I keep audio on my Mac?",
          a: "Yes. Switch to on-device Whisper in Settings and no audio leaves your Mac.",
        },
      ],
      reviewed: COMPARE_REVIEWED,
    },
  ];
}

export const COMPARE_SLUGS = [
  "final-round-ai-alternative",
  "cluely-alternative",
  "lockedin-ai-alternative",
  "interview-copilot-alternative",
  "natively-alternative",
] as const;
