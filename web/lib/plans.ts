/**
 * Marketing copy for the paid tiers.
 *
 * Numbers (price and credits) are NOT stored here — they come from the
 * `subscription_plans` table at request time and are merged over these entries.
 * Anything numeric written below is a fallback for when the table is
 * unreachable, and the ids must match the database exactly: the Premium tier's
 * row id is `unlimited`, not `premium`.
 */

export type Currency = "USD" | "BDT";

/**
 * Credits consumed by one minute of a fully assisted meeting.
 *
 * A credit is a buffered $0.001 of provider cost, and an assisted minute here
 * means the pessimistic case: two live audio lanes plus answer generation,
 * screen analysis and report passes on top. Idle lanes now disconnect
 * automatically, so a real meeting usually costs less than this — which is the
 * direction an estimate shown next to a price should err in.
 *
 * This lives here, in the one module both the marketing site and the dashboard
 * import, because the figure was previously duplicated as a bare `17` in three
 * files and as a stale `fallbackMinutes` field in a fourth.
 */
/** One formatter for every price on the site — landing teaser, /pricing, billing. */
export function formatMoney(cents: number, currency: Currency): string {
  if (cents === 0) return currency === "BDT" ? "৳0" : "$0";
  if (currency === "BDT") {
    return `৳${Math.round(cents / 100).toLocaleString()}`;
  }
  const dollars = cents / 100;
  return `$${dollars % 1 === 0 ? dollars.toFixed(0) : dollars.toFixed(2)}`;
}

export type PlanCopy = {
  id: string;
  name: string;
  badge: string | null;
  tagline: string;
  bestFor: string;
  /** Feature rows, in a fixed order so the comparison reads down cleanly. */
  features: { label: string; included: boolean }[];
  cta: string;
  featured: boolean;
  /**
   * Which multimodal path the plan reaches. Mirrors `subscription_plans.
   * vision_tier`, which is what the server actually enforces.
   */
  visionTier: "none" | "basic" | "advanced";
  /** Saved profile slots. -1 means unlimited. */
  maxProfiles: number;
  /** Fallbacks, overwritten by the DB row when present. */
  fallbackUsdCents: number;
  fallbackBdtCents: number;
  fallbackCredits: number;
  fallbackBdtCredits: number;
};

export const FREE_PLAN: PlanCopy = {
  id: "free",
  name: "Free",
  badge: null,
  tagline: "Enough for a short real meeting so you can judge the live experience.",
  bestFor: "Trying Meeting Flow for the first time",
  features: [
    { label: "Fast streaming AI model", included: true },
    { label: "Secure live cloud transcription", included: true },
    { label: "Stealth overlay", included: true },
    { label: "1 saved profile", included: true },
    { label: "Job description matching", included: false },
    { label: "Screen capture & multimodal", included: false },
    { label: "AI feedback & analytics", included: false },
    { label: "Priority support", included: false },
  ],
  cta: "Start free",
  featured: false,
  visionTier: "none",
  maxProfiles: 1,
  fallbackUsdCents: 0,
  fallbackBdtCents: 0,
  fallbackCredits: 200,
  fallbackBdtCredits: 200,
};

export const PAID_PLANS: PlanCopy[] = [
  {
    id: "starter",
    name: "Starter",
    badge: null,
    tagline: "For the occasional interview or client call.",
    bestFor: "Occasional interviews and client calls",
    features: [
      { label: "Fast live AI model", included: true },
      { label: "3 saved profiles", included: true },
      { label: "Smart Saver transcription", included: true },
      { label: "Resume parsing & profile context", included: true },
      { label: "Job description matching", included: true },
      { label: "Stealth overlay", included: true },
      { label: "Screen capture & multimodal", included: true },
      { label: "Email support", included: true },
      { label: "AI feedback & analytics", included: false },
      { label: "Priority support", included: false },
    ],
    cta: "Choose Starter",
    featured: false,
    visionTier: "basic",
    maxProfiles: 3,
    fallbackUsdCents: 999,
    fallbackBdtCents: 49900,
    fallbackBdtCredits: 650,
    fallbackCredits: 1600,
  },
  {
    id: "pro",
    name: "Pro",
    badge: "Most popular",
    tagline: "The daily driver — enough headroom for a full interview loop.",
    bestFor: "Frequent interviews and weekly calls",
    features: [
      { label: "Fast + advanced AI models", included: true },
      { label: "10 saved profiles", included: true },
      { label: "Smart Saver transcription", included: true },
      { label: "Resume parsing & profile context", included: true },
      { label: "Job description matching", included: true },
      { label: "Stealth overlay", included: true },
      { label: "AI feedback & analytics", included: true },
      { label: "Advanced screen & code analysis", included: true },
      { label: "Priority support", included: false },
    ],
    cta: "Choose Pro",
    featured: true,
    visionTier: "advanced",
    maxProfiles: 10,
    fallbackUsdCents: 1499,
    fallbackBdtCents: 79900,
    fallbackCredits: 4200,
    fallbackBdtCredits: 1600,
  },
  {
    id: "unlimited",
    name: "Premium",
    badge: "Highest limits",
    tagline: "For an interview loop that runs for weeks, not an afternoon.",
    bestFor: "Heavy use across a busy interview loop",
    features: [
      { label: "Full advanced AI model access", included: true },
      { label: "Unlimited saved profiles", included: true },
      { label: "Smart Saver transcription", included: true },
      { label: "Resume parsing & profile context", included: true },
      { label: "Job description matching", included: true },
      { label: "Stealth overlay", included: true },
      { label: "AI feedback & analytics", included: true },
      { label: "Advanced screen & code analysis", included: true },
      { label: "Priority support", included: true },
    ],
    cta: "Choose Premium",
    featured: false,
    visionTier: "advanced",
    maxProfiles: -1,
    fallbackUsdCents: 1999,
    fallbackBdtCents: 149900,
    fallbackCredits: 9000,
    fallbackBdtCredits: 4200,
  },
];

export const ALL_PLAN_COPY = [FREE_PLAN, ...PAID_PLANS];

export function planCopy(id: string): PlanCopy | undefined {
  return ALL_PLAN_COPY.find((plan) => plan.id === id);
}

/** Exact annual totals already configured in Stripe for the current prices. */
export function annualTotalCents(monthlyCents: number): number {
  const configuredTotals: Record<number, number> = {
    999: 9999,
    1499: 14999,
    1999: 19999,
    49900: 499900,
    79900: 799900,
    149900: 1499900,
  };

  return configuredTotals[monthlyCents] ?? Math.floor(monthlyCents * 12 * 0.84);
}

export function annualMonthlyCents(monthlyCents: number): number {
  return Math.floor(annualTotalCents(monthlyCents) / 12);
}

export const PRICING_FAQ = [
  {
    q: "Can I switch plans later?",
    a: "Yes. Upgrade or downgrade at any time from the billing portal; the change takes effect on your next billing cycle.",
  },
  {
    q: "What happens to unused credits?",
    a: "Plan credits reset at the start of each billing cycle and do not roll over. Credits you buy as a top-up pack never expire, and are only used once the monthly allowance runs out.",
  },
  {
    q: "What actually costs a credit?",
    a: "Credits follow buffered provider cost. Live transcription is by far the biggest line — it is charged per minute of each active audio lane — while answers, screen analysis and reports are charged on measured model tokens and cost a fraction as much.",
  },
  {
    q: "How do I make my credits last longer?",
    a: "Use Smart Saver: your microphone is transcribed locally while the interviewer's audio uses the higher-accuracy cloud engine. You can also choose fully local transcription, and inactive cloud lanes suspend automatically so silence is not billed.",
  },
  {
    q: "Do I need to verify my email?",
    a: "Yes. Confirming your address unlocks AI features. It is how we keep automated signups from draining the free allowance, which is what lets us keep a free tier at all.",
  },
  {
    q: "Is the Bangladesh (BDT) price real?",
    a: "Bangladesh prices and lower regional credit allowances are shown now. Checkout opens after the local payment provider is connected.",
  },
  {
    q: "Does it work on both macOS and Windows?",
    a: "The desktop runtime targets both. Check the download page for which builds are shipping right now.",
  },
  {
    q: "Does my audio leave my machine?",
    a: "During a meeting, selected microphone and system-audio lanes are sent over an authenticated encrypted relay for transcription. Provider credentials never reach the app, and screenshots are captured only from the window you explicitly select.",
  },
];
