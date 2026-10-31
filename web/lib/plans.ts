/**
 * Marketing copy for the paid tiers.
 *
 * Numbers (price and credits) are NOT stored here — they come from the
 * `subscription_plans` table at request time and are merged over these entries.
 * Anything numeric written below is a fallback for when the table is
 * unreachable, and the ids must match the database exactly: the Premium tier's
 * row id is `unlimited`, not `premium`. The fallbacks mirror
 * shared/crates/core/src/billing_catalogue.json; BillingConstantsParityTests
 * fails if they drift.
 */

/**
 * Every price is global USD. Bangladesh (BDT) pricing and local payment were
 * retired on 2026-09-27.
 */
export type Currency = "USD";

/** One formatter for every price on the site — landing teaser, /pricing, billing. */
export function formatMoney(cents: number): string {
  if (cents === 0) return "$0";
  const dollars = cents / 100;
  return `$${dollars % 1 === 0 ? dollars.toFixed(0) : dollars.toFixed(2)}`;
}

export type PlanCopy = {
  id: string;
  name: string;
  badge: string | null;
  tagline: string;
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
  fallbackCredits: number;
  /** Screen captures a month on top of the vision tier; -1 means no cap. Mirrors `subscription_plans.monthly_capture_limit`. */
  monthlyCaptureLimit: number;
};

/** The one feature row whose wording and state follow the stored plan row. */
export const SCREEN_CAPTURE_LABEL = "Screen capture & multimodal";

/** "5 screen captures a month" on a capped plan, the plain label otherwise. */
export function captureLabel(monthlyCaptureLimit: number): string {
  return monthlyCaptureLimit >= 0
    ? `${monthlyCaptureLimit} screen capture${monthlyCaptureLimit === 1 ? "" : "s"} a month`
    : SCREEN_CAPTURE_LABEL;
}

export const FREE_PLAN: PlanCopy = {
  id: "free",
  name: "Free",
  badge: null,
  tagline: "Try live AI assistance for free.",
  features: [
    { label: "1 AI model (GPT-6 Luna)", included: true },
    { label: "Smart Saver transcription", included: true },
    { label: "Stealth overlay", included: true },
    { label: "1 saved profile", included: true },
    { label: "Resume upload & job description matching", included: true },
    { label: SCREEN_CAPTURE_LABEL, included: true },
    { label: "Profile, context & settings sync", included: false },
    { label: "AI feedback & analytics", included: false },
    { label: "Priority support", included: false },
  ],
  cta: "Start free",
  featured: false,
  visionTier: "basic",
  maxProfiles: 1,
  fallbackUsdCents: 0,
  fallbackCredits: 120,
  monthlyCaptureLimit: 5,
};

export const PAID_PLANS: PlanCopy[] = [
  {
    id: "starter",
    name: "Starter",
    badge: null,
    tagline: "For occasional interviews and client calls.",
    features: [
      { label: "All fast AI models", included: true },
      { label: "3 saved profiles", included: true },
      { label: "Profile, context & settings sync", included: true },
      { label: "Smart Saver transcription", included: true },
      { label: "Resume upload & job description matching", included: true },
      { label: "Stealth overlay", included: true },
      { label: SCREEN_CAPTURE_LABEL, included: true },
      { label: "AI feedback & analytics", included: false },
      { label: "Priority support", included: false },
    ],
    cta: "Choose Starter",
    featured: false,
    visionTier: "basic",
    maxProfiles: 3,
    fallbackUsdCents: 999,
    fallbackCredits: 1000,
    monthlyCaptureLimit: -1,
  },
  {
    id: "pro",
    name: "Pro",
    badge: "Recommended",
    tagline: "For regular interviews and weekly calls.",
    features: [
      { label: "All fast AI models", included: true },
      { label: "10 saved profiles", included: true },
      { label: "Profile, context & settings sync", included: true },
      { label: "Smart Saver transcription", included: true },
      { label: "Resume upload & job description matching", included: true },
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
    fallbackCredits: 2500,
    monthlyCaptureLimit: -1,
  },
  {
    id: "unlimited",
    name: "Premium",
    badge: "Highest limits",
    tagline: "For frequent calls and busy interview weeks.",
    features: [
      { label: "All AI models, incl. Claude Sonnet", included: true },
      { label: "Unlimited saved profiles", included: true },
      { label: "Profile, context & settings sync", included: true },
      { label: "Smart Saver transcription", included: true },
      { label: "Resume upload & job description matching", included: true },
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
    fallbackCredits: 5000,
    monthlyCaptureLimit: -1,
  },
];

export const ALL_PLAN_COPY = [FREE_PLAN, ...PAID_PLANS];

export function planCopy(id: string): PlanCopy | undefined {
  return ALL_PLAN_COPY.find((plan) => plan.id === id);
}

/** Exact annual totals already configured in Stripe for the current prices. */
export function annualTotalCents(monthlyCents: number, configuredAnnualCents?: number | null): number {
  if (configuredAnnualCents != null) return configuredAnnualCents;
  const configuredTotals: Record<number, number> = {
    999: 9999,
    1499: 14999,
    1999: 19999,
  };

  return configuredTotals[monthlyCents] ?? Math.floor(monthlyCents * 12 * 0.84);
}

export function annualMonthlyCents(monthlyCents: number, configuredAnnualCents?: number | null): number {
  return Math.floor(annualTotalCents(monthlyCents, configuredAnnualCents) / 12);
}

export const PRICING_FAQ = [
  {
    q: "Is there a free plan?",
    a: "Yes. Free includes 120 credits a month (about 26 minutes of meetings), live AI answers with GPT-6 Luna, 5 screen captures and the stealth overlay, and needs no card. Upgrade only when a week gets busy.",
  },
  {
    q: "Can I change or cancel my plan at any time?",
    a: "Yes. Upgrades take effect immediately and are prorated. Downgrades, and switches from annual to monthly billing, start when your current paid period ends. Cancel in two clicks from the billing portal and keep access until the end of the period you paid for.",
  },
  {
    q: "What happens to unused credits?",
    a: "Plan credits reset at the start of each billing cycle and do not roll over. Paid plans can add a Credit Boost pack: its credits last 30 days and are only used once the monthly allowance runs out.",
  },
  {
    q: "What uses credits, and how do I make them last?",
    a: "Live transcription is the biggest cost, charged per minute of each active audio lane. Answers, screen analysis and reports cost a fraction as much. Smart Saver transcribes your own microphone on your Mac, and silent cloud lanes pause automatically, so silence is never billed. The minutes shown on plans assume Smart Saver; Cloud Quality transcription uses roughly 4 times as many credits per minute.",
  },
  {
    q: "Can I get a refund?",
    a: "A new subscription can be refunded within 48 hours if you have used no more than 5% of its credits, and an entirely unused credit pack within 14 days. Any charge you did not authorise is refunded too. Partial months are not refunded automatically. The refund policy has the details.",
  },
  {
    q: "Will other people in the meeting know I'm using it?",
    a: "No bot joins your call, and the overlay is excluded from screen sharing, recordings and screenshots on every plan.",
  },
  {
    q: "Which apps and computers does it work with?",
    a: "Any call your Mac can hear: Zoom, Google Meet, Microsoft Teams, Webex, Slack huddles, Discord and browser calls. It runs on macOS 14 Sonoma or later with Apple silicon. Windows is coming soon.",
  },
  {
    q: "Do you store my audio or transcripts?",
    a: "No. Audio is streamed over an encrypted relay for transcription and is not stored, and transcripts are not kept on our servers.",
  },
];
