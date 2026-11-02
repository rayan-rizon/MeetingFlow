import { formatMeetingTime } from "@/lib/credit-runway";
import { FREE_PLAN } from "@/lib/plans";
import { COMPARE_REVIEWED, COMPARE_REVIEWED_LABEL, type Faq, type PageContext } from "@/lib/seo-pages";

/**
 * Comparison pages: Meeting Flow against each alternative.
 *
 * Every competitor fact comes from that product's own public pages, read on
 * COMPARE_REVIEWED, with the page linked in `sources`. Two rules keep the
 * tables honest:
 *   - a cell says what the vendor publishes, and a figure a vendor does not
 *     publish is attributed ("reported by reviews") or left out, never guessed;
 *   - `edge` is only set where both sides are known, and it goes to the
 *     competitor wherever they are genuinely ahead (unlimited usage, more
 *     platforms, a refund window), because a table that always flatters us
 *     is not believed.
 * Meeting Flow's own numbers come from the live plan catalogue through
 * `PageContext`, so a price change updates every page without a copy edit.
 * Re-check the competitor rows when COMPARE_REVIEWED gets old.
 */

/** Which side a row favours: "level" when neither is clearly ahead. */
export type Edge = "us" | "them" | "level";
export type CellState = "yes" | "partial" | "no";

export type CompareCell = {
  value: string;
  /** Renders a tick, a half mark or a cross beside the value. */
  state?: CellState;
  /** Small print under the value: where a number came from, or a caveat. */
  note?: string;
};

export type CompareRow = { feature: string; us: CompareCell; them: CompareCell; edge: Edge };
export type CompareGroup = { title: string; rows: CompareRow[] };

/** One plan on a price ladder. `monthly` is null for yearly, one-time or unpublished prices. */
export type PlanLine = {
  name: string;
  price: string;
  monthly: number | null;
  detail: string;
  stealth: CellState;
  /** The price is a third-party report, not on the vendor's own page. */
  reported?: boolean;
};

/** The five facts the hub matrix and the at-a-glance strip both show. */
export type CompareFacts = {
  builtFor: string;
  from: string;
  /** Cheapest paid price per month in dollars, for the hub chart; null when not published. */
  fromMonthly: number | null;
  free: string;
  stealth: string;
  stealthState: CellState;
  platforms: string;
};

export type CompareSource = { label: string; url: string; note?: string };

export type ComparePageContent = {
  slug: string;
  /** Competitor display name, e.g. "Final Round AI". */
  name: string;
  path: string;
  metaTitle: string;
  metaDescription: string;
  secondaryKeywords: string[];
  /** The promise under the Meeting Flow vs X lockup: one short line. */
  headline: string;
  /** Answer-first summary, about 50 words: who should pick which. Shown before any table. */
  verdict: string;
  /** One line for the /compare hub card. */
  blurb: string;
  facts: CompareFacts;
  groups: CompareGroup[];
  plans: PlanLine[];
  sources: CompareSource[];
  chooseThem: string[];
  chooseUs: string[];
  faqs: Faq[];
  reviewed: string;
};

/** Meeting Flow's own side of the hub matrix and every at-a-glance strip. */
export function meetingFlowFacts(ctx: PageContext): CompareFacts {
  const paid = ctx.plans.filter((plan) => plan.cents > 0).map((plan) => plan.cents / 100);
  return {
    builtFor: "Interviews, sales and client calls",
    from: `${ctx.startingPrice}/mo`,
    fromMonthly: paid.length ? Math.min(...paid) : null,
    free: `${FREE_PLAN.fallbackCredits} credits a month, no card`,
    stealth: "Every plan, Free included",
    stealthState: "yes",
    platforms: ctx.platformsShort,
  };
}

const PLAN_DETAIL: Record<string, string> = {
  free: "Live answers, the overlay and 5 screen captures a month",
  starter: "All fast models, 3 saved profiles, unlimited screen captures",
  pro: "Advanced screen and code analysis, feedback and analytics, 10 profiles",
  unlimited: "Claude Sonnet, unlimited profiles, priority support",
};

/** Meeting Flow's plans for the ladder, straight from the live catalogue. */
export function meetingFlowPlans(ctx: PageContext): PlanLine[] {
  return ctx.plans.map((plan) => ({
    name: plan.name,
    price: plan.cents === 0 ? "$0" : `${plan.dollars}/mo`,
    monthly: plan.cents / 100,
    detail: PLAN_DETAIL[plan.id] ?? "",
    stealth: "yes" as const,
  }));
}

/** "About 25 min a month on Free, 220 on Starter..." from the live credit limits. */
function usageCell(ctx: PageContext): CompareCell {
  const sizes = ctx.plans.map((plan) => formatMeetingTime(plan.credits).replace(" min", ""));
  const note = ctx.plans.length
    ? `About ${sizes.join(", ")} minutes a month across ${ctx.plans.map((p) => p.name).join(", ")}; boost packs add more.`
    : undefined;
  return { value: "Metered in credits, reset monthly", state: "partial", note };
}

const REPORT_CELL: CompareCell = {
  value: "Post-call report with a follow-up email",
  state: "yes",
  note: "Send the notes to Slack or Notion. Reports are kept on your device.",
};

const NO_BOT: CompareCell = { value: "No bot joins the call", state: "yes" };

export function comparePages(ctx: PageContext): ComparePageContent[] {
  const mf = meetingFlowFacts(ctx);
  const price = ctx.startingPrice;
  const usage = usageCell(ctx);
  const windowsLive = ctx.platformsShort.includes("Windows");
  const ours = meetingFlowPlans(ctx);
  const freeCredits = FREE_PLAN.fallbackCredits;

  const freeUs: CompareCell = {
    value: `${freeCredits} credits a month with live answers`,
    state: "yes",
    note: "Includes the overlay and 5 screen captures. No card.",
  };

  return [
    /* ── Final Round AI ─────────────────────────────────────────────────── */
    {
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
      verdict: `Final Round AI keeps live sessions and the hidden overlay on its paid Pro plan, with unlimited sessions. Meeting Flow runs both on the free plan and from ${price}/mo, but is metered in credits. Choose Final Round AI for interview-only, unlimited use; choose Meeting Flow to try live help first.`,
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
      groups: [
        {
          title: "Price and plans",
          rows: [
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
          ],
        },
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
        {
          title: "Help during and after",
          rows: [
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
          ],
        },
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
      ],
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
      reviewed: COMPARE_REVIEWED,
    },

    /* ── Cluely ─────────────────────────────────────────────────────────── */
    {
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
      groups: [
        {
          title: "Price and plans",
          rows: [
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
          ],
        },
        {
          title: "Stealth",
          rows: [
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
          ],
        },
        {
          title: "Help during and after",
          rows: [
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
              them: {
                value: "Desktop app and an iOS app",
                state: "yes",
                note: "Their pages name Mac and iOS; reviews report Windows 11 only, not Windows 10.",
              },
              edge: "them",
            },
          ],
        },
      ],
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
      faqs: [
        {
          q: "What are the best Cluely alternatives?",
          a: `The main ones are Meeting Flow, Final Round AI, LockedIn AI, Interview Copilot and Parakeet AI. Meeting Flow works the same way as Cluely, with no bot in the call, and includes the hidden overlay on every plan. Paid plans start at ${price}/mo, and there is a free plan.`,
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
      reviewed: COMPARE_REVIEWED,
    },

    /* ── LockedIn AI ────────────────────────────────────────────────────── */
    {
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
      verdict: `LockedIn AI offers Unlimited, Credits and Lifetime plans on desktop and mobile, but its pricing page shows no prices. Meeting Flow publishes every plan, from free to ${ours[ours.length - 1].price}, with the overlay on all. Choose LockedIn for phone apps or never-expiring credits, Meeting Flow for clear pricing.`,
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
      groups: [
        {
          title: "Price and plans",
          rows: [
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
          ],
        },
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
        {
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
              them: { value: "Windows, macOS, iOS and Android", state: "yes" },
              edge: "them",
            },
          ],
        },
      ],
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
      reviewed: COMPARE_REVIEWED,
    },

    /* ── Interview Copilot ──────────────────────────────────────────────── */
    {
      slug: "interview-copilot-alternative",
      name: "Interview Copilot",
      path: "/compare/interview-copilot-alternative",
      metaTitle: "Interview Copilot Alternative: Free to Start",
      metaDescription: `An Interview Copilot alternative that starts free. Meeting Flow vs InterviewCopilot.ai: one $49/mo plan against a free plan and paid tiers from ${price}/mo.`,
      secondaryKeywords: [
        "interviewcopilot ai alternative",
        "interview copilot ai alternative",
        "interview copilot vs meeting flow",
        "interview copilot pricing",
      ],
      headline: "The Interview Copilot alternative that starts free.",
      verdict: `InterviewCopilot.ai is one $49/mo plan with unlimited use and a 7-day money-back guarantee. Meeting Flow starts free with the overlay included and paid plans from ${price}/mo, but is metered in credits. Choose InterviewCopilot.ai for flat-rate unlimited interviews, Meeting Flow to start free or pay less.`,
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
      groups: [
        {
          title: "Price and plans",
          rows: [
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
          ],
        },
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
        {
          title: "Help during and after",
          rows: [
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
          ],
        },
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
      ],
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
      reviewed: COMPARE_REVIEWED,
    },

    /* ── Parakeet AI ────────────────────────────────────────────────────── */
    {
      slug: "parakeet-ai-alternative",
      name: "Parakeet AI",
      path: "/compare/parakeet-ai-alternative",
      metaTitle: "Parakeet AI Alternative: Free to Start",
      metaDescription: `A Parakeet AI alternative with live answers on a free plan. Meeting Flow vs Parakeet AI on price, usage limits, stealth and platforms, from ${price}/mo.`,
      secondaryKeywords: [
        "parakeet ai alternative",
        "parakeet ai alternatives",
        "parakeet ai pricing",
        "is parakeet ai free",
        "parakeet ai vs meeting flow",
      ],
      headline: "The Parakeet AI alternative that starts free.",
      verdict: `Parakeet AI sells Unlimited at $99.90/mo ($33.33/mo billed yearly) or pay-per-credit at $25 a credit, with a free first mock interview. Meeting Flow has a free plan with live answers and paid plans from ${price}/mo, but is metered in credits. Choose Parakeet for unlimited use and web access, Meeting Flow for the lower price.`,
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
      groups: [
        {
          title: "Price and plans",
          rows: [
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
          ],
        },
        {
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
        },
        {
          title: "Help during and after",
          rows: [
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
          ],
        },
        {
          title: "Platforms",
          rows: [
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
          ],
        },
      ],
      plans: [
        { name: "Free", price: "$0", monthly: 0, detail: "First mock interview, no card", stealth: "partial" },
        { name: "Credits", price: "$39 for 3", monthly: null, detail: "$25 a credit; larger packs add bonus credits", stealth: "yes" },
        { name: "Unlimited, weekly", price: "$52/week", monthly: null, detail: "Unlimited calls and mock interviews", stealth: "yes" },
        { name: "Unlimited, yearly", price: "$33.33/mo", monthly: 33.33, detail: "Billed $399.90 a year", stealth: "yes" },
        { name: "Unlimited, monthly", price: "$99.90/mo", monthly: 99.9, detail: "Month to month", stealth: "yes" },
      ],
      sources: [
        { label: "parakeet-ai.com/pricing", url: "https://www.parakeet-ai.com/pricing", note: "Plans, prices, privacy mode, platforms" },
      ],
      chooseThem: [
        "You want unlimited calls and mock interviews on one plan.",
        "You want a web app, or to run it on Linux or a phone browser.",
        "You want mock interviews and full coding support in one app.",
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
      reviewed: COMPARE_REVIEWED,
    },
  ];
}

export const COMPARE_SLUGS = [
  "final-round-ai-alternative",
  "cluely-alternative",
  "lockedin-ai-alternative",
  "interview-copilot-alternative",
  "parakeet-ai-alternative",
] as const;

/** Rows each side leads on, for the tally above the table. */
export function tally(groups: CompareGroup[]): { us: number; them: number; level: number; total: number } {
  const rows = groups.flatMap((group) => group.rows);
  const count = (edge: Edge) => rows.filter((row) => row.edge === edge).length;
  return { us: count("us"), them: count("them"), level: count("level"), total: rows.length };
}
