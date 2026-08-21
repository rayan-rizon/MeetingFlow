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
import { cn } from "@/lib/utils";
import { PlanEditor, type EditablePlan } from "./plan-editor";
import { PackEditor } from "./pack-editor";

export const metadata: Metadata = { title: "Plans" };
export const dynamic = "force-dynamic";

export default async function AdminPlansPage() {
  const session = await requireAdmin();

  const supabase = await createClient();
  const [{ data }, { data: packData }, breakdown, overview] = await Promise.all([
    supabase
      .from("subscription_plans")
      .select(
        "id,name,price_usd_cents,price_bdt_cents,credit_limit,credit_limit_bdt,usage_limit_minutes,max_rpm,burst_capacity,burst_refill_per_min,hourly_capacity,vision_tier,sort_order,is_active",
      )
      .order("sort_order"),
    supabase
      .from("credit_packs")
      .select("id,name,credits,credits_bdt,price_usd_cents,price_bdt_cents,is_active,sort_order")
      .order("sort_order"),
    getPlanBreakdown(),
    getOverviewV2(30),
  ]);

  const plans = (data ?? []) as EditablePlan[];
  const packs = (packData ?? []) as EditableCreditPack[];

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
    <div className="space-y-4">
      <PageHead
        eyebrow="Configuration"
        title="Plans"
        description="Limits and prices for every tier. Changes take effect immediately on the pricing page and in the dashboard."
      />

      <Rail className="lg:grid-cols-4">
        <RailCell
          label="MRR"
          value={money(mrr)}
          sub={`${money(overview.revenue.arr_cents)} ARR · ${overview.totals.paying_subscribers} paying`}
          tip="List-price value of every active and trialing subscription."
        />
        <RailCell
          label="Tiers"
          value={num(plans.length)}
          sub={`${paidPlans.length} paid · ${inactive} hidden`}
          tip="Inactive tiers stay enforceable for existing subscribers but are not offered to new ones."
        />
        <RailCell
          label="Gross margin"
          value={pct(overview.economics.gross_margin_pct, 1)}
          tone={
            overview.economics.gross_margin_pct === null
              ? undefined
              : overview.economics.gross_margin_pct < 50
                ? "warn"
                : "ok"
          }
          sub={`${cost(overview.economics.cogs_monthly_usd)} AI cost per month`}
          tip="MRR against projected monthly provider cost. Hosting, Stripe fees and salaries are outside this."
        />
        <RailCell
          label="Thinnest tier"
          value={
            worstCoverage ? `${worstCoverage.ratio.toFixed(1)}×` : "—"
          }
          tone={
            worstCoverage && worstCoverage.ratio < 1.2 ? "danger" : undefined
          }
          sub={
            worstCoverage
              ? `${worstCoverage.plan.name} — price over credit ceiling`
              : "no paid tier has a credit limit"
          }
          tip="Plan price divided by the maximum provider cost its credit allowance permits. Under 1.0× means a user who spends every credit costs more than they pay."
        />
      </Rail>

      {/*
        The price fields here are display and enforcement values only. Stripe
        charges from its own Price objects, so changing a number here without
        updating Stripe produces a site that quotes one figure and bills another.
      */}
      <Deck className="flex items-start gap-3 border-warn/25 bg-warn-dim px-4 py-3">
        <TriangleAlert
          aria-hidden="true"
          className="mt-0.5 size-3.5 shrink-0 text-warn"
        />
        <div className="text-[12px] leading-relaxed text-warn">
          <p className="font-semibold">
            Prices here do not change what Stripe charges.
          </p>
          <p className="mt-1 text-warn/85">
            These values drive what the site displays and what the API enforces.
            The amount collected comes from the Stripe Price attached to each
            plan — update both, or the quoted price and the invoice will differ.
          </p>
        </div>
      </Deck>

      <Deck className="overflow-hidden">
        <DeckHeader
          label="Revenue"
          tone="brand"
          title="Plan mix"
          note="Active and trialing subscriptions, at list price."
        />
        <Grid
          minWidth={760}
          columns={[
            { key: "plan", label: "Plan" },
            { key: "usd", label: "USD", align: "right" },
            { key: "bdt", label: "BDT", align: "right" },
            { key: "credits", label: "Credits", align: "right" },
            { key: "ceiling", label: "Cost ceiling", align: "right" },
            { key: "subs", label: "Subs", align: "right" },
            { key: "mrr", label: "MRR", align: "right" },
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
                    <span className={cn(NUM, "text-[10px] text-ink-faint")}>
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
                <Cell align="right" className={cn(NUM, "text-ink-faint")}>
                  {plan.price_bdt_cents
                    ? `৳${(plan.price_bdt_cents / 100).toLocaleString()}`
                    : "—"}
                </Cell>
                <Cell align="right" className={NUM}>
                  {plan.credit_limit ? num(plan.credit_limit) : "—"}
                </Cell>
                <Cell align="right">
                  {ratio === null ? (
                    <span className={cn(NUM, "text-ink-faint")}>—</span>
                  ) : (
                    <Tip
                      content={`A user spending every credit costs at most ${cost(ceiling)} in provider fees against a ${money(plan.price_usd_cents)} price.`}
                    >
                      <span
                        className={cn(
                          NUM,
                          "font-semibold",
                          ratio < 1
                            ? "text-danger"
                            : ratio < 1.2
                              ? "text-warn"
                              : "text-ok",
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
                <Cell align="right" className={cn(NUM, "text-ink")}>
                  {money(planMrr)}
                </Cell>
                <Cell align="right">
                  <span className="flex items-center justify-end gap-2">
                    <span className="hidden h-1 w-12 overflow-hidden rounded-full bg-white/[0.07] sm:block">
                      <span
                        className="block h-full rounded-full bg-brand-400"
                        style={{ width: `${share}%` }}
                      />
                    </span>
                    <span className={cn(NUM, "w-9 text-right")}>
                      {share.toFixed(0)}%
                    </span>
                  </span>
                </Cell>
              </Row>
            );
          })}
        </Grid>
      </Deck>

      <div className="space-y-4">
        <div className="flex items-baseline justify-between gap-3">
          <h2 className={cn(MICRO, MUTED)}>Edit tiers</h2>
          <span className={cn(MICRO, MUTED, "normal-case tracking-[0.04em]")}>
            {session.role === "admin"
              ? "Changes are live immediately"
              : "Read only — support role"}
          </span>
        </div>
        {plans.map((plan) => (
          <PlanEditor
            key={plan.id}
            plan={plan}
            readOnly={session.role !== "admin"}
          />
        ))}
      </div>

      <div className="space-y-4">
        <div className="flex items-baseline justify-between gap-3">
          <h2 className={cn(MICRO, MUTED)}>Top-up packs</h2>
          <span className={cn(MICRO, MUTED, "normal-case tracking-[0.04em]")}>
            Non-expiring credits, spent after the monthly allowance
          </span>
        </div>
        {packs.length === 0 ? (
          <Deck>
            <p className="px-4 py-6 text-[13px] text-ink-tertiary">
              No credit packs are configured.
            </p>
          </Deck>
        ) : (
          packs.map((pack) => (
            <PackEditor
              key={pack.id}
              pack={pack}
              readOnly={session.role !== "admin"}
              planCreditsPerUsd={bestPlanCreditsPerUsd}
            />
          ))
        )}
      </div>
    </div>
  );
}
