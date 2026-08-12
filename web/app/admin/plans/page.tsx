import type { Metadata } from "next";
import { TriangleAlert } from "lucide-react";
import { SectionHeader } from "@/components/ui/primitives";
import { requireAdmin } from "@/lib/admin";
import { createClient } from "@/lib/supabase/server";
import { PlanEditor, type EditablePlan } from "./plan-editor";

export const metadata: Metadata = { title: "Plans" };
export const dynamic = "force-dynamic";

export default async function AdminPlansPage() {
  const session = await requireAdmin();

  const supabase = await createClient();
  const { data } = await supabase
    .from("subscription_plans")
    .select(
      "id,name,price_usd_cents,price_bdt_cents,credit_limit,credit_limit_bdt,usage_limit_minutes,max_rpm,sort_order,is_active",
    )
    .order("sort_order");

  const plans = (data ?? []) as EditablePlan[];

  return (
    <div className="space-y-5">
      <SectionHeader
        eyebrow="Configuration"
        title="Plans"
        description="Limits and prices for every tier. Changes take effect immediately on the pricing page and in the dashboard."
      />

      {/*
        The price fields here are display and enforcement values only. Stripe
        charges from its own Price objects, so changing a number here without
        updating Stripe produces a site that quotes one figure and bills another.
      */}
      <div className="flex items-start gap-3 rounded-xl border border-warn/25 bg-warn-dim p-4">
        <TriangleAlert className="mt-0.5 size-4 shrink-0 text-warn" />
        <div className="text-[13px] leading-relaxed text-warn">
          <p className="font-semibold">Prices here do not change what Stripe charges.</p>
          <p className="mt-1 text-warn/85">
            These values drive what the site displays and what the API enforces.
            The amount collected comes from the Stripe Price attached to each
            plan — update both, or the quoted price and the invoice will differ.
          </p>
        </div>
      </div>

      <div className="space-y-5">
        {plans.map((plan) => (
          <PlanEditor
            key={plan.id}
            plan={plan}
            readOnly={session.role !== "admin"}
          />
        ))}
      </div>
    </div>
  );
}
