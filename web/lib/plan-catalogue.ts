import { cache } from "react";
import { createClient } from "@/lib/supabase/server";
import type { DbPlan } from "@/app/(site)/pricing/pricing-table";

export const getPlanCatalogue = cache(async (): Promise<DbPlan[]> => {
  const supabase = await createClient();
  const { data, error } = await supabase.from("subscription_plans")
    .select("id,name,price_usd_cents,price_usd_annual_cents,credit_limit,usage_limit_minutes,vision_tier,max_profiles,sort_order")
    .eq("is_active", true).order("sort_order");
  if (error) throw new Error("pricing_catalogue_unavailable");
  return data ?? [];
});
