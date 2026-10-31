import { cache } from "react";
import { createClient } from "@/lib/supabase/server";
import { ALL_PLAN_COPY } from "@/lib/plans";
import type { DbPlan } from "@/app/(site)/pricing/pricing-table";

/**
 * The catalogue as written in `lib/plans.ts`, shaped like the table rows.
 *
 * Served when `subscription_plans` cannot be read. These pages are the public
 * front door (landing, pricing, every SEO page quotes the starting price), so
 * a database blip must not turn them into a 500 for the visitor; the copy file
 * already carries fallback numbers for exactly this case. Billing and checkout
 * read the table themselves and never see this.
 */
function offlineCatalogue(): DbPlan[] {
  return ALL_PLAN_COPY.map((copy, index) => ({
    id: copy.id,
    name: copy.name,
    price_usd_cents: copy.fallbackUsdCents,
    price_usd_annual_cents: null,
    credit_limit: copy.fallbackCredits,
    usage_limit_minutes: 0,
    vision_tier: copy.visionTier,
    max_profiles: copy.maxProfiles,
    monthly_capture_limit: copy.monthlyCaptureLimit,
    sort_order: index,
  }));
}

export const getPlanCatalogue = cache(async (): Promise<DbPlan[]> => {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase.from("subscription_plans")
      .select("id,name,price_usd_cents,price_usd_annual_cents,credit_limit,usage_limit_minutes,vision_tier,max_profiles,monthly_capture_limit,sort_order")
      .eq("is_active", true).order("sort_order");
    if (error) throw error;
    // An empty table is as unusable as an unreachable one: the pricing page
    // would render no plans at all.
    if (data && data.length > 0) return data;
    console.error("[plan-catalogue] subscription_plans returned no active plans; serving the offline catalogue");
  } catch (error) {
    // The old `throw new Error("pricing_catalogue_unavailable")` threw this
    // detail away, which left the Sentry issue with nothing to diagnose.
    const detail = error as { code?: string; message?: string };
    console.error("[plan-catalogue] subscription_plans unavailable; serving the offline catalogue", {
      code: detail?.code,
      message: detail?.message,
    });
  }
  return offlineCatalogue();
});
