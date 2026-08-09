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
  fallbackMinutes: number;
};

export const FREE_PLAN: PlanCopy = {
  id: "free",
  name: "Free",
  badge: null,
  tagline: "Enough to run a couple of real meetings and judge it for yourself.",
  features: [
    { label: "Fast streaming AI model", included: true },
    { label: "Local Whisper transcription", included: true },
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
  fallbackCredits: 100,
  fallbackMinutes: 20,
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
    fallbackCredits: 600,
    fallbackMinutes: 300,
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
    fallbackCredits: 3000,
    fallbackMinutes: 900,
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
    fallbackCredits: 7000,
    fallbackMinutes: 1200,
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
    a: "Each AI action draws from your balance: a fast streaming answer costs less than an advanced-model answer, and speech-to-text is charged per minute of audio.",
  },
  {
    q: "Is the Bangladesh (BDT) price real?",
    a: "Yes. If we detect you are in Bangladesh, prices are shown and billed in taka through Stripe at the rate displayed.",
  },
  {
    q: "Does it work on both macOS and Windows?",
    a: "The desktop runtime targets both. Check the download page for which builds are shipping right now.",
  },
  {
    q: "Does my audio leave my machine?",
    a: "Not by default — transcription runs locally with Whisper. Audio is only sent to a cloud model if you explicitly switch to one.",
  },
];
