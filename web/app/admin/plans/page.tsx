import type { Metadata } from "next";
import { TriangleAlert } from "lucide-react";
import {
  Cell,
  Chip,
  Deck,
  DeckHeader,
  Grid,
  MICRO,
  MUTED,
  NUM,
  PageHead,
  Rail,
  RailCell,
  Row,
  Tip,
  cost,
  money,
  num,
  pct,
} from "@/components/console/kit";
import {
  type EditableCreditPack,
  getOverviewV2,
  getPlanBreakdown,
  requireAdmin,
} from "@/lib/admin";
import { createClient } from "@/lib/supabase/server";
import { requireSupabaseData } from "@/lib/supabase/result";
import { cn } from "@/lib/utils";
import { PlansManager, type EditablePlan } from "./plan-editor";
import { PacksManager } from "./pack-editor";

export const metadata: Metadata = { title: "Plans" };
export const dynamic = "force-dynamic";

export default async function AdminPlansPage() {
  const session = await requireAdmin();

  const supabase = await createClient();
  const [plansResult, packsResult, breakdown, overview] = await Promise.all([
    supabase
      .from("subscription_plans")
      .select(
        "id,name,price_usd_cents,price_bdt_cents,credit_limit,credit_limit_bdt,usage_limit_minutes,max_rpm,burst_capacity,burst_refill_per_min,hourly_capacity,vision_tier,sort_order,is_active",
      )
      .order("sort_order"),
    supabase
      .from("credit_packs")
      .select(
        "id,name,credits,credits_bdt,price_usd_cents,price_bdt_cents,is_active,sort_order",
      )
      .order("sort_order"),
    getPlanBreakdown(),
    getOverviewV2(30),
  ]);

  const plans = (requireSupabaseData(plansResult, "load admin plans") ??
    []) as EditablePlan[];
  const packs = (requireSupabaseData(packsResult, "load admin credit packs") ??
    []) as EditableCreditPack[];

  // A top-up should never be better value than the subscription it tops up, and
  // should not be so much worse that running out mid-meeting feels punished.
  // The best paid rate is the yardstick both comparisons need.
  const bestPlanCreditsPerUsd = plans.reduce<number | null>((best, plan) => {
    if (plan.price_usd_cents <= 0 || plan.credit_limit <= 0) return best;
    const rate = plan.credit_limit / (plan.price_usd_cents / 100);
    return best === null || rate > best ? rate : best;
  }, null);
  const subs = new Map(breakdown.map((row) => [row.plan_id, row]));

  const mrr = overview.revenue.mrr_cents;
  const paidPlans = plans.filter((plan) => plan.price_usd_cents > 0);
  const inactive = plans.filter((plan) => !plan.is_active).length;

  // Credits are a buffered $0.001 of provider cost each, so a plan's credit
  // allowance has a dollar ceiling. Comparing it against the price is the
  // fastest way to spot a tier that can be consumed into a loss.
  const worstCoverage = paidPlans.reduce<{
    plan: EditablePlan;
    ratio: number;
  } | null>((worst, plan) => {
    const ceiling = (plan.credit_limit ?? 0) * 0.001;
    if (ceiling <= 0) return worst;
    const ratio = plan.price_usd_cents / 100 / ceiling;
    if (!worst || ratio < worst.ratio) return { plan, ratio };
    return worst;
  }, null);

  return (
    <div className="space-y-3.5">
      <PageHead
        eyebrow="Configuration"
        title="Plans & Pricing"
        description="Configure tier limits, allowances, and displayed prices. Stripe Price objects remain the authority for actual charges."
      />

      <Rail className="lg:grid-cols-4">
        <RailCell
          label="USD list MRR"
          value={money(mrr)}
          sub={`${money(overview.revenue.arr_cents)} ARR · ${overview.totals.paying_subscribers} paying`}
          tip="USD list-price equivalent of every active and trialing subscription. This is a tier comparison, not local-currency accounting revenue."
        />
        <RailCell
          label="Tiers"
          value={num(plans.length)}
          sub={`${paidPlans.length} paid · ${inactive} hidden`}
          tip="Inactive tiers stay enforceable for existing subscribers but are not offered to new ones."
        />
        <RailCell
          label="USD list margin"
          value={pct(overview.economics.gross_margin_pct, 1)}
          tone={
            overview.economics.gross_margin_pct === null
              ? undefined
              : overview.economics.gross_margin_pct < 50
                ? "warn"
                : "ok"
          }
          sub={`${cost(overview.economics.cogs_monthly_usd)} AI cost / mo`}
          tip="USD list-price equivalent against projected monthly provider cost. This is not an accounting margin for subscriptions billed in another currency."
        />
        <RailCell
          label="Thinnest tier"
          value={worstCoverage ? `${worstCoverage.ratio.toFixed(1)}×` : "—"}
          tone={
            worstCoverage && worstCoverage.ratio < 1.2 ? "danger" : undefined
          }
          sub={
            worstCoverage
              ? `${worstCoverage.plan.name} — price / credit ceiling`
              : "No paid tier has a credit limit"
          }
          tip="Plan price divided by the maximum provider cost its credit allowance permits. Under 1.0× means a user who spends every credit costs more than they pay."
        />
      </Rail>

      {/* Sleek Minimal Notice */}
      <div className="flex items-center gap-2.5 rounded-xl border border-amber-500/25 bg-amber-500/[0.06] px-3.5 py-2.5 text-[12px] text-amber-200/90">
        <TriangleAlert
          aria-hidden="true"
          className="size-4 shrink-0 text-amber-400"
        />
        <p className="flex-1 leading-snug">
          <span className="font-semibold text-amber-300">
            Stripe sync reminder:
          </span>{" "}
          Prices here drive site display and API allowances. Actual charges come
          from Stripe Price objects.
        </p>
      </div>

      <Deck className="overflow-hidden">
        <DeckHeader
          label="USD list equivalent"
          tone="brand"
          title="Plan mix"
          note="Active and trialing subscriptions valued at each tier's USD list price."
        />
        <Grid
          minWidth={840}
          columns={[
            { key: "plan", label: "Plan" },
            { key: "usd", label: "USD", align: "right" },
            { key: "bdt", label: "BDT", align: "right" },
            { key: "credits_usd", label: "USD credits", align: "right" },
            { key: "credits_bdt", label: "BDT credits", align: "right" },
            { key: "ceiling", label: "Cost ceiling", align: "right" },
            { key: "subs", label: "Subs", align: "right" },
            { key: "mrr", label: "USD list MRR", align: "right" },
            { key: "share", label: "Share", align: "right" },
          ]}
        >
          {plans.map((plan) => {
            const row = subs.get(plan.id);
            const planMrr = Number(row?.mrr_cents ?? 0);
            const share = mrr > 0 ? (planMrr / mrr) * 100 : 0;
            const ceiling = (plan.credit_limit ?? 0) * 0.001;
            const ratio =
              ceiling > 0 && plan.price_usd_cents > 0
                ? plan.price_usd_cents / 100 / ceiling
                : null;

            return (
              <Row key={plan.id}>
                <Cell>
                  <span className="flex items-center gap-2">
                    <span className="font-semibold text-ink">{plan.name}</span>
                    <span className="rounded bg-white/[0.05] px-1.5 py-0.5 font-mono text-[10px] text-ink-tertiary">
                      {plan.id}
                    </span>
                    {!plan.is_active ? <Chip tone="idle">hidden</Chip> : null}
                  </span>
                </Cell>
                <Cell align="right" className={NUM}>
                  {plan.price_usd_cents === 0
                    ? "Free"
                    : money(plan.price_usd_cents)}
                </Cell>
                <Cell align="right" className={cn(NUM, "text-ink-secondary")}>
                  {plan.price_bdt_cents
                    ? `৳${(plan.price_bdt_cents / 100).toLocaleString()}`
                    : "—"}
                </Cell>
                <Cell align="right" className={NUM}>
                  {plan.credit_limit ? num(plan.credit_limit) : "—"}
                </Cell>
                <Cell align="right" className={NUM}>
                  {plan.credit_limit_bdt
                    ? num(plan.credit_limit_bdt)
                    : "—"}
                </Cell>
                <Cell align="right">
                  {ratio === null ? (
                    <span className={cn(NUM, "text-ink-tertiary")}>—</span>
                  ) : (
                    <Tip
                      content={`A user spending every credit costs at most ${cost(ceiling)} in provider fees against a ${money(plan.price_usd_cents)} price.`}
                    >
                      <span
                        className={cn(
                          "inline-flex items-center rounded px-1.5 py-0.5 text-[11px] font-semibold",
                          ratio < 1
                            ? "border border-danger/30 bg-danger-dim text-danger"
                            : ratio < 1.2
                              ? "border border-warn/30 bg-warn-dim text-warn"
                              : "border border-ok/30 bg-ok-dim text-ok",
                        )}
                      >
                        {ratio.toFixed(1)}×
                      </span>
                    </Tip>
                  )}
                </Cell>
                <Cell align="right" className={NUM}>
                  {num(Number(row?.subscribers ?? 0))}
                </Cell>
                <Cell
                  align="right"
                  className={cn(NUM, "font-semibold text-ink")}
                >
                  {money(planMrr)}
                </Cell>
                <Cell align="right">
                  <span className="flex items-center justify-end gap-2">
                    <span className="hidden h-1.5 w-14 overflow-hidden rounded-full bg-white/[0.08] sm:block">
                      <span
                        className="block h-full rounded-full bg-brand-400"
                        style={{ width: `${share}%` }}
                      />
                    </span>
                    <span
                      className={cn(
                        NUM,
                        "w-9 text-right text-[11.5px] font-medium",
                      )}
                    >
                      {share.toFixed(0)}%
                    </span>
                  </span>
                </Cell>
              </Row>
            );
          })}
        </Grid>
      </Deck>

      <div className="space-y-2.5">
        <div className="flex items-baseline justify-between gap-3">
          <h2 className={cn(MICRO, MUTED)}>Edit tiers</h2>
          <span className="text-[11px] text-ink-tertiary">
            {session.role === "admin"
              ? "Select a tab to configure tier pricing and limits"
              : "Read only — support role"}
          </span>
        </div>
        <PlansManager plans={plans} readOnly={session.role !== "admin"} />
      </div>

      <div className="space-y-2.5">
        <div className="flex items-baseline justify-between gap-3">
          <h2 className={cn(MICRO, MUTED)}>Top-up packs</h2>
          <span className="text-[11px] text-ink-tertiary">
            Non-expiring top-up credits
          </span>
        </div>
        <PacksManager
          packs={packs}
          readOnly={session.role !== "admin"}
          planCreditsPerUsd={bestPlanCreditsPerUsd}
        />
      </div>
    </div>
  );
}
