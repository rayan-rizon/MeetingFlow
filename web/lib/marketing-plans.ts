import { createClient } from "@/lib/supabase/server";

export type MarketingPlan = {
  id: string;
  name: string;
  description: string;
  priceLabel: string;
  billingLabel: string;
  highlights: string[];
  featured: boolean;
};

type SubscriptionPlanRow = {
  id: string;
  name: string | null;
  description: string | null;
  sort_order: number | null;
  price_monthly: number | string | null;
  price_usd: number | string | null;
  price: number | string | null;
};

const fallbackDescriptions: Record<string, string> = {
  starter: "Entry plan for lighter weekly meeting prep.",
  pro: "Balanced plan for frequent interview and call workflows.",
  unlimited: "Highest allowance plan for intensive professional usage."
};

const fallbackPlans: MarketingPlan[] = [
  {
    id: "starter",
    name: "Starter",
    description: fallbackDescriptions.starter,
    priceLabel: "$9.99",
    billingLabel: "per month",
    highlights: [
      "Credits refresh each billing cycle",
      "Monthly and annual checkout options",
      "Manage plan in Stripe customer portal"
    ],
    featured: false
  },
  {
    id: "pro",
    name: "Pro",
    description: fallbackDescriptions.pro,
    priceLabel: "$14.99",
    billingLabel: "per month",
    highlights: [
      "Higher usage envelope than Starter",
      "Monthly and annual checkout options",
      "Manage plan in Stripe customer portal"
    ],
    featured: true
  },
  {
    id: "unlimited",
    name: "Unlimited",
    description: fallbackDescriptions.unlimited,
    priceLabel: "$19.99",
    billingLabel: "per month",
    highlights: [
      "Largest configured allowance",
      "Monthly and annual checkout options",
      "Manage plan in Stripe customer portal"
    ],
    featured: false
  }
];

const tierHighlight: Record<string, string> = {
  starter: "Entry tier for lighter weekly usage",
  pro: "Recommended balance for daily professionals",
  unlimited: "Largest monthly allowance for intensive schedules"
};

function toNumber(value: unknown): number | null {
  if (typeof value === "number" && Number.isFinite(value)) {
    return value;
  }

  if (typeof value === "string") {
    const parsed = Number.parseFloat(value);
    return Number.isFinite(parsed) ? parsed : null;
  }

  return null;
}

function normalizeUsd(value: number): number {
  // Some environments may persist cents in generic price fields.
  if (value >= 100 && Number.isInteger(value)) {
    return value / 100;
  }
  return value;
}

function formatUsd(value: number): string {
  return new Intl.NumberFormat("en-US", {
    style: "currency",
    currency: "USD",
    minimumFractionDigits: value % 1 === 0 ? 0 : 2,
    maximumFractionDigits: 2
  }).format(value);
}

function pickMonthlyPrice(row: SubscriptionPlanRow): number | null {
  const candidates = [row.price_monthly, row.price_usd, row.price];
  for (const candidate of candidates) {
    const numericValue = toNumber(candidate);
    if (numericValue === null) {
      continue;
    }
    return normalizeUsd(numericValue);
  }
  return null;
}

function normalizePlan(row: SubscriptionPlanRow): MarketingPlan {
  const priceValue = pickMonthlyPrice(row);
  const description =
    row.description?.trim() || fallbackDescriptions[row.id] || "Plan details are available in your billing dashboard.";

  return {
    id: row.id,
    name: row.name?.trim() || row.id,
    description,
    priceLabel: priceValue !== null ? formatUsd(priceValue) : "See dashboard",
    billingLabel: priceValue !== null ? "per month" : "configured in billing",
    highlights: [
      tierHighlight[row.id] || "Plan allowances and limits are enforced in billing",
      "Monthly and annual checkout options",
      "Manage plan in Stripe customer portal"
    ],
    featured: row.id === "pro"
  };
}

export async function getMarketingPlans(): Promise<MarketingPlan[]> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase
      .from("subscription_plans")
      .select("id,name,description,sort_order,price_monthly,price_usd,price")
      .eq("is_active", true)
      .order("sort_order", { ascending: true });

    if (error || !data || data.length === 0) {
      return fallbackPlans;
    }

    return (data as SubscriptionPlanRow[]).map(normalizePlan);
  } catch {
    return fallbackPlans;
  }
}