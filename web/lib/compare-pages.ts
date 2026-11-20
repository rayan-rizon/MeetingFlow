import { finalRoundAiComparison } from "./compare-content/final-round-ai";
import { cluelyComparison } from "./compare-content/cluely";
import { interviewCoderComparison } from "./compare-content/interview-coder";
import { interviewCopilotComparison } from "./compare-content/interview-copilot";
import { parakeetAiComparison } from "./compare-content/parakeet-ai";
import { formatMeetingTime } from "@/lib/credit-runway";
import { FREE_PLAN } from "@/lib/plans";
import { type Faq, type PageContext } from "@/lib/seo-pages";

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

export type ComparisonContext = {
  ctx: PageContext;
  mf: CompareFacts;
  price: string;
  usage: CompareCell;
  windowsLive: boolean;
  ours: PlanLine[];
  freeCredits: number;
  freeUs: CompareCell;
};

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

  const context: ComparisonContext = { ctx, mf, price, usage, windowsLive, ours, freeCredits, freeUs };
  return [
    finalRoundAiComparison(context),
    cluelyComparison(context),
    interviewCoderComparison(context),
    interviewCopilotComparison(context),
    parakeetAiComparison(context)
  ];
}

export const COMPARE_SLUGS = [
  "final-round-ai-alternative",
  "cluely-alternative",
  "interview-coder-alternative",
  "interview-copilot-alternative",
  "parakeet-ai-alternative",
] as const;

/** Rows each side leads on, for the tally above the table. */
export function tally(groups: CompareGroup[]): { us: number; them: number; level: number; total: number } {
  const rows = groups.flatMap((group) => group.rows);
  const count = (edge: Edge) => rows.filter((row) => row.edge === edge).length;
  return { us: count("us"), them: count("them"), level: count("level"), total: rows.length };
}

/**
 * The cheapest plan that hides the overlay from screen share, per month, or
 * null when the vendor does not say which plans do (or only offers yearly or
 * one-time prices for them). Drives the hub hero, so it only counts plans
 * the vendor states are hidden: "partial" never qualifies.
 */
export function cheapestHidden(plans: PlanLine[]): { plan: PlanLine; monthly: number } | null {
  let best: { plan: PlanLine; monthly: number } | null = null;
  for (const plan of plans) {
    if (plan.stealth !== "yes" || plan.monthly == null) continue;
    if (!best || plan.monthly < best.monthly) best = { plan, monthly: plan.monthly };
  }
  return best;
}
