import { Metadata } from "next";
import PricingPageClient from "./PricingClient";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = {
  title: "Pricing | Meeting Flow",
  description:
    "Simple, transparent pricing for Meeting Flow. Choose from Starter, Professional, or Unlimited plans. Localized BDT pricing for Bangladesh.",
};

export default async function PricingPage() {
  const supabase = await createClient();
  const { data: plans } = await supabase
    .from("subscription_plans")
    .select("id,name,sort_order,price_usd_cents,price_bdt_cents,credit_limit,usage_limit_minutes,features")
    .eq("is_active", true)
    .order("sort_order");

  return <PricingPageClient dbPlans={plans ?? []} />;
}
