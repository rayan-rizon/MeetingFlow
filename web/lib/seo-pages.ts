import { FREE_PLAN } from "@/lib/plans";

/**
 * Copy and facts for the search-landing and comparison pages.
 *
 * Keep it short: these pages are skimmed, so every card, step and answer is a
 * line or two. Product claims are limited to what the site already states
 * elsewhere (pricing FAQ, plan table, homepage schema). Competitor facts come
 * from their own public pages, checked on COMPARE_REVIEWED, each with its
 * source linked. The comparison pages themselves live in `compare-pages.ts`.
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
  /** Live plan catalogue, cheapest first, for the comparison pages. */
  plans: { id: string; name: string; cents: number; dollars: string; credits: number }[];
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

export const COMPARE_REVIEWED = "2026-11-03";
export const COMPARE_REVIEWED_LABEL = "3 November 2026";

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
    metaDescription: "Get live interview answer suggestions based on the question and your résumé. Paid plans can use the job description. Try Meeting Flow free.",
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
      { icon: "user", title: "Knows your background", body: "For a question about leading a project, see talking points based on a project you actually listed in your résumé." },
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
    metaTitle: "AI Interview Copilot: Setup & Session Review",
    metaDescription: "Set up Meeting Flow’s interview copilot with your résumé, try it on a practice call, and review the transcript and report afterward.",
    primaryKeyword: "ai interview copilot",
    secondaryKeywords: [
      "interview copilot",
      "ai copilot for interviews",
      "live interview copilot",
      "interview copilot for mac",
    ],
    breadcrumbName: "Interview copilot",
    eyebrow: "AI interview copilot",
    headline: "Set up your interview copilot.",
    accent: "Review each round.",
    intro: "Add your résumé, try the live overlay on a practice call, then revisit the transcript and report to see what you could improve.",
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
    metaTitle: "AI Assistant for Freelance Client Calls",
    metaDescription: "Get live suggestions from your proposal, scope, and rates as clients ask questions. Review the transcript and call report afterward. Try it free.",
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
      { icon: "file", title: "Your documents", body: "If a client asks whether revisions are included, check a suggestion based on the scope and rates in your proposal." },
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
        a: "Meeting Flow suggests replies during the call using your project context. It runs on your desktop, so no bot joins the call.",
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
