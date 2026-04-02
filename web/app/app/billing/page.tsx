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
      <div className="grid gap-6 lg:grid-cols-[0.95fr_1.05fr]">
        {/* Current subscription card */}
        <div className="rounded-[1.75rem] border border-white/10 bg-white/[0.04] p-6 shadow-panel">
          <p className="text-xs uppercase tracking-[0.22em] text-slate-400">
            Current subscription
          </p>
          <h2 className="mt-4 font-display text-3xl capitalize text-white">
            {subscription?.plan_id ?? "free"}
          </h2>
          <p className="mt-1 text-sm capitalize text-slate-300">
            Status: {subscription?.status ?? "active"}
          </p>
          {currentPlan && (
            <p className="mt-1 text-sm text-slate-400">
              {formatPrice(currentPlan.price_usd_cents)} &middot;{" "}
              {currentPlan.credit_limit === -1
                ? "Unlimited"
                : currentPlan.credit_limit.toLocaleString()}{" "}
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
                    {currentPlan.credit_limit === -1
                      ? "∞"
                      : currentPlan.credit_limit.toLocaleString()}
                  </span>
                )}
              </p>
            </div>
          </div>
        </div>

        {/* Available plans card */}
        <div className="rounded-[1.75rem] border border-cyan-300/15 bg-cyan-300/10 p-6 shadow-panel">
          <p className="text-xs uppercase tracking-[0.22em] text-cyan-100/70">
            Available plans
          </p>
          <div className="mt-5 space-y-3">
            {(typedPlans ?? []).map((plan) => {
              const isCurrent =
                plan.id === (subscription?.plan_id ?? "free");
              return (
                <div
                  key={plan.id}
                  className={`rounded-2xl border p-4 transition-colors ${
                    isCurrent
                      ? "border-[#f6a50d]/40 bg-[#f6a50d]/[0.06]"
                      : "border-white/10 bg-slate-950/30"
                  }`}
                >
                  <div className="flex items-start justify-between gap-3">
                    <div className="flex-1 min-w-0">
                      <div className="flex flex-wrap items-center gap-2">
                        <h3 className="text-base font-semibold capitalize text-white">
                          {plan.name}
                        </h3>
                        {isCurrent && (
                          <span className="rounded-full bg-[#f6a50d]/15 px-2 py-0.5 text-[10px] font-bold uppercase tracking-[0.18em] text-[#f6a50d]">
                            Current
                          </span>
                        )}
                      </div>
                      <p className="mt-0.5 text-xs text-slate-400">
                        {plan.credit_limit === -1
                          ? "Unlimited"
                          : plan.credit_limit.toLocaleString()}{" "}
                        credits &middot; {plan.usage_limit_minutes} min/mo
                      </p>
                    </div>
                    <div className="shrink-0 text-right">
                      <p className="text-sm font-bold text-white">
                        {formatPrice(plan.price_usd_cents)}
                      </p>
                    </div>
                  </div>
                </div>
              );
            })}
          </div>
        </div>
      </div>

      <BillingActions />
    </div>
  );
}
