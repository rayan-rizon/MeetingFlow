/**
 * Marketing copy for the paid tiers.
 *
 * Numbers (price, credits, runtime) are NOT stored here — they come from the
 * `subscription_plans` table at request time and are merged over these entries.
 * Anything numeric written below is a fallback for when the table is
 * unreachable, and the ids must match the database exactly: the Premium tier's
 * row id is `unlimited`, not `premium`.
 */

export type Currency = "USD" | "BDT";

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
  /** Feature rows, in a fixed order so the comparison reads down cleanly. */
  features: { label: string; included: boolean }[];
  cta: string;
  featured: boolean;
  /** Fallbacks, overwritten by the DB row when present. */
  fallbackUsdCents: number;
  fallbackBdtCents: number;
  fallbackCredits: number;
  fallbackBdtCredits: number;
  fallbackMinutes: number;
};

export const FREE_PLAN: PlanCopy = {
  id: "free",
  name: "Free",
  badge: null,
  tagline: "Enough for a short real meeting so you can judge the live experience.",
  features: [
    { label: "Fast streaming AI model", included: true },
    { label: "Secure live cloud transcription", included: true },
    { label: "Stealth overlay", included: true },
    { label: "Context profiles", included: false },
    { label: "Job description matching", included: false },
    { label: "AI feedback & analytics", included: false },
    { label: "Priority support", included: false },
  ],
  cta: "Start free",
  featured: false,
  fallbackUsdCents: 0,
  fallbackBdtCents: 0,
  fallbackCredits: 200,
  fallbackBdtCredits: 200,
  fallbackMinutes: 11,
};

export const PAID_PLANS: PlanCopy[] = [
  {
    id: "starter",
    name: "Starter",
    badge: null,
    tagline: "For the occasional interview or client call.",
    features: [
      { label: "Fast streaming AI model", included: true },
      { label: "10 languages", included: true },
      { label: "Resume parsing & context profiles", included: true },
      { label: "Job description matching", included: true },
      { label: "Stealth overlay", included: true },
      { label: "Email support", included: true },
      { label: "AI feedback & analytics", included: false },
      { label: "Priority support", included: false },
    ],
    cta: "Choose Starter",
    featured: false,
    fallbackUsdCents: 999,
    fallbackBdtCents: 49900,
    fallbackBdtCredits: 650,
    fallbackCredits: 1600,
    fallbackMinutes: 70,
  },
  {
    id: "pro",
    name: "Pro",
    badge: "Most popular",
    tagline: "The daily driver — enough headroom for a full interview loop.",
    features: [
      { label: "Fast + advanced AI models", included: true },
      { label: "15+ languages", included: true },
      { label: "Resume parsing & context profiles", included: true },
      { label: "Job description matching", included: true },
      { label: "Stealth overlay", included: true },
      { label: "AI feedback & analytics", included: true },
      { label: "Screen capture support", included: true },
      { label: "Priority support", included: false },
    ],
    cta: "Choose Pro",
    featured: true,
    fallbackUsdCents: 1499,
    fallbackBdtCents: 79900,
    fallbackCredits: 3800,
    fallbackBdtCredits: 1400,
    fallbackMinutes: 188,
  },
  {
    id: "unlimited",
    name: "Premium",
    badge: "Highest limits",
    tagline: "For back-to-back weeks of high-stakes conversations.",
    features: [
      { label: "Fast + advanced AI models", included: true },
      { label: "15+ languages", included: true },
      { label: "Resume parsing & context profiles", included: true },
      { label: "Job description matching", included: true },
      { label: "Stealth overlay", included: true },
      { label: "AI feedback & analytics", included: true },
      { label: "Screen capture support", included: true },
      { label: "Priority support", included: true },
    ],
    cta: "Choose Premium",
    featured: false,
    fallbackUsdCents: 1999,
    fallbackBdtCents: 149900,
    fallbackCredits: 5500,
    fallbackBdtCredits: 3000,
    fallbackMinutes: 323,
  },
];

export const ALL_PLAN_COPY = [FREE_PLAN, ...PAID_PLANS];

export function planCopy(id: string): PlanCopy | undefined {
  return ALL_PLAN_COPY.find((plan) => plan.id === id);
}

/** Annual billing is a 20% discount, applied to the monthly list price. */
export const ANNUAL_DISCOUNT = 0.2;

export function annualMonthlyCents(monthlyCents: number): number {
  return Math.round(monthlyCents * (1 - ANNUAL_DISCOUNT));
}

export const PRICING_FAQ = [
  {
    q: "Can I switch plans later?",
    a: "Yes. Upgrade or downgrade at any time from the billing portal; the change takes effect on your next billing cycle.",
  },
  {
    q: "What happens to unused credits?",
    a: "Credits reset at the start of each billing cycle and do not roll over.",
  },
  {
    q: "What actually costs a credit?",
    a: "Credits follow buffered provider cost: live STT is charged per active audio lane, while answers, vision, and reports use measured model tokens.",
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
