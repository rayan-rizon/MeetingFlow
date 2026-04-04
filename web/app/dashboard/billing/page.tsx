import { BillingActions } from "@/components/app/billing-actions";
import { createClient } from "@/lib/supabase/server";

type Plan = {
  id: string;
  name: string;
  sort_order: number;
  price_usd_cents: number;
  price_bdt_cents: number;
  credit_limit: number;
  usage_limit_minutes: number;
  features: Record<string, boolean> | null;
};

function formatPrice(cents: number): string {
  if (cents === 0) return "Free";
  return `$${(cents / 100).toFixed(2)}/mo`;
}

export default async function BillingPage() {
  const supabase = await createClient();
  const [{ data: plans }, { data: subscription }, { data: usage }] =
    await Promise.all([
      supabase
        .from("subscription_plans")
        .select("id,name,sort_order,price_usd_cents,price_bdt_cents,credit_limit,usage_limit_minutes,features")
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

  const typedPlans = plans as Plan[] | null;
  const currentPlan = typedPlans?.find((p) => p.id === (subscription?.plan_id ?? "free"));

  return (
    <div className="space-y-8">
      <div className="grid gap-6 lg:grid-cols-2">
        {/* Current subscription card */}
        <div className="rounded-[1.75rem] border border-white/5 bg-white/[0.02] p-8 hover:bg-white/[0.03] transition-colors group shadow-panel">
          <p className="text-[10px] uppercase font-black tracking-[0.2em] text-slate-500 mb-2">
            Current subscription
          </p>
          <h2 className="mt-2 font-display font-medium text-4xl capitalize text-white">
            {currentPlan?.name ?? "Free"}
          </h2>
          <p className="mt-1 text-sm font-semibold capitalize text-emerald-400">
            Status: {subscription?.status ?? "active"}
          </p>
          {currentPlan && (
            <p className="mt-1 text-sm text-slate-400">
              {formatPrice(currentPlan.price_usd_cents)} &middot;{" "}
              {currentPlan.credit_limit.toLocaleString()}{" "}
              credits &middot; {currentPlan.usage_limit_minutes} min/mo
            </p>
          )}

          <div className="mt-6 grid gap-4 md:grid-cols-3">
            <div className="rounded-2xl border border-white/10 bg-slate-950/35 p-4">
              <p className="text-xs uppercase tracking-[0.18em] text-slate-500">
                Minutes used
              </p>
              <p className="mt-2 text-xl font-semibold text-white">
                {(usage?.total_minutes ?? 0).toFixed(1)}
              </p>
              {currentPlan && (
                <p className="mt-0.5 text-xs text-slate-500">
                  of {currentPlan.usage_limit_minutes} min
                </p>
              )}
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
                Credits used
              </p>
              <p className="mt-2 text-xl font-semibold text-white">
                {Math.round(usage?.total_credits ?? 0)}
                {currentPlan && (
                  <span className="text-sm font-normal text-slate-400">
                    {" "}
                    /{" "}
                    {currentPlan.credit_limit.toLocaleString()}
                  </span>
                )}
              </p>
            </div>
          </div>
        </div>

        {/* Quick Actions / Plan Summary */}
        <div className="rounded-[1.75rem] border border-white/5 bg-white/[0.01] p-8 shadow-panel hover:bg-white/[0.02] transition-colors flex flex-col justify-between">
          <div>
            <p className="text-[10px] uppercase font-black tracking-[0.2em] text-slate-500 mb-4">
              Plan Management
            </p>
            <h3 className="font-display font-medium text-2xl text-white">
              {currentPlan && currentPlan.price_usd_cents > 0 ? "Manage your subscription" : "Upgrade your plan"}
            </h3>
            <p className="mt-2 text-sm text-slate-400">
              {currentPlan && currentPlan.price_usd_cents > 0 
                ? "View available plans below or manage your billing settings through the Stripe portal."
                : "You're currently on the Free plan. Upgrade to unlock more credits and features."}
            </p>
          </div>
          <div className="mt-6 flex flex-wrap gap-3">
            <a 
              href="#upgrade-plans"
              className="inline-flex items-center rounded-xl bg-ember-500 hover:bg-ember-400 px-5 py-2.5 text-xs font-bold text-slate-950 transition-colors"
            >
              {currentPlan && currentPlan.price_usd_cents > 0 ? "Change Plan" : "View Plans"}
            </a>
            <a 
              href="#billing-portal"
              className="inline-flex items-center rounded-xl border border-white/10 bg-transparent hover:bg-white/5 px-5 py-2.5 text-xs font-bold text-slate-200 transition-colors"
            >
              Billing Portal
            </a>
          </div>
        </div>
      </div>

      <BillingActions plans={typedPlans ?? []} currentPlanId={subscription?.plan_id ?? "free"} />
    </div>
  );
}
