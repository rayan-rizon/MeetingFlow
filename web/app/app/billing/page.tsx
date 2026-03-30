import { BillingActions } from "@/components/app/billing-actions";
import { createClient } from "@/lib/supabase/server";

export default async function BillingPage() {
  const supabase = await createClient();
  const [{ data: plans }, { data: subscription }, { data: usage }] =
    await Promise.all([
      supabase
        .from("subscription_plans")
        .select("id,name,description,sort_order,price_monthly,price_bdt,price_monthly_bdt,price_usd,price")
        .eq("is_active", true)
        .order("sort_order"),
      supabase
        .from("user_subscriptions")
        .select("plan_id,status,current_period_end,current_period_start,cancel_at_period_end")
        .limit(1)
        .maybeSingle(),
      supabase
        .from("usage_summaries")
        .select("total_minutes,total_requests,total_credits,period_start")
        .order("period_start", { ascending: false })
        .limit(1)
        .maybeSingle()
    ]);

  return (
    <div className="space-y-8">
      <div className="grid gap-6 lg:grid-cols-[0.95fr_1.05fr]">
        <div className="rounded-[1.75rem] border border-white/10 bg-white/[0.04] p-6 shadow-panel">
          <p className="text-xs uppercase tracking-[0.22em] text-slate-400">
            Current subscription
          </p>
          <h2 className="mt-4 font-display text-3xl text-white">
            {subscription?.plan_id ?? "free"}
          </h2>
          <p className="mt-2 text-sm text-slate-300">
            Status: {subscription?.status ?? "No active subscription"}
          </p>
          <div className="mt-6 grid gap-4 md:grid-cols-3">
            <div className="rounded-2xl border border-white/10 bg-slate-950/35 p-4">
              <p className="text-xs uppercase tracking-[0.18em] text-slate-500">
                Minutes
              </p>
              <p className="mt-2 text-xl font-semibold text-white">
                {usage?.total_minutes ?? 0}
              </p>
            </div>
            <div className="rounded-2xl border border-white/10 bg-slate-950/35 p-4">
              <p className="text-xs uppercase tracking-[0.18em] text-slate-500">
                Requests
              </p>
              <p className="mt-2 text-xl font-semibold text-white">
                {usage?.total_requests ?? 0}
              </p>
            </div>
            <div className="rounded-2xl border border-white/10 bg-slate-950/35 p-4">
              <p className="text-xs uppercase tracking-[0.18em] text-slate-500">
                Credits
              </p>
              <p className="mt-2 text-xl font-semibold text-white">
                {usage?.total_credits ?? 0}
              </p>
            </div>
          </div>
        </div>

        <div className="rounded-[1.75rem] border border-cyan-300/15 bg-cyan-300/10 p-6 shadow-panel">
          <p className="text-xs uppercase tracking-[0.22em] text-cyan-100/70">
            Available plans
          </p>
          <div className="mt-5 space-y-4">
            {(plans ?? []).map((plan) => (
              <div
                key={plan.id}
                className="rounded-2xl border border-white/10 bg-slate-950/30 p-4"
              >
                <div className="flex items-center justify-between gap-4">
                  <div>
                    <h3 className="text-lg font-semibold text-white">
                      {plan.name ?? plan.id}
                    </h3>
                    <p className="mt-1 text-sm text-slate-300">
                      {plan.description ?? "Plan details are managed in Supabase."}
                    </p>
                  </div>
                  <div className="text-right">
                    <p className="text-sm font-semibold text-amber-300">{plan.id}</p>
                  </div>
                </div>
              </div>
            ))}
          </div>
        </div>
      </div>

      <BillingActions />
    </div>
  );
}
