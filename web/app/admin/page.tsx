import Link from "next/link";
import {
  Activity,
  ArrowUpRight,
  CircleDollarSign,
  Clock,
  TriangleAlert,
  UserPlus,
  Users,
  Zap,
} from "lucide-react";
import { BarChart, type BarPoint } from "@/components/ui/bar-chart";
import {
  Card,
  DataTable,
  Panel,
  SectionHeader,
  StatTile,
  StatusPill,
  Td,
} from "@/components/ui/primitives";
import {
  compact,
  getOverview,
  getPlanBreakdown,
  getUsageSeries,
  requireAdmin,
  usd,
} from "@/lib/admin";

export const dynamic = "force-dynamic";

function shortLabel(iso: string): string {
  return new Date(`${iso.slice(0, 10)}T00:00:00`).toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
  });
}

export default async function AdminOverviewPage() {
  await requireAdmin();

  const [overview, plans, series] = await Promise.all([
    getOverview(),
    getPlanBreakdown(),
    getUsageSeries(30),
  ]);

  const signups: BarPoint[] = series.map((point) => ({
    label: shortLabel(point.day),
    value: Number(point.signups),
  }));
  const credits: BarPoint[] = series.map((point) => ({
    label: shortLabel(point.day),
    value: Math.round(Number(point.credits) * 10) / 10,
  }));
  const sessions: BarPoint[] = series.map((point) => ({
    label: shortLabel(point.day),
    value: Number(point.sessions),
  }));

  const needsAttention = overview.past_due > 0 || overview.canceling > 0;
  const conversion =
    overview.total_users > 0
      ? (overview.paying_subscribers / overview.total_users) * 100
      : 0;

  return (
    <div className="space-y-6">
      <SectionHeader
        eyebrow="Last 30 days"
        title="Overview"
        description="Revenue, growth and consumption across every account."
        action={
          <Link
            href="/admin/users"
            className="inline-flex h-10 items-center gap-2 rounded-xl border border-hairline bg-white/[0.04] px-4 text-[13px] font-semibold text-ink transition-colors hover:bg-white/[0.08]"
          >
            <Users className="size-4" />
            User directory
          </Link>
        }
      />

      {needsAttention ? (
        <div className="flex flex-wrap items-center gap-4 rounded-xl border border-warn/25 bg-warn-dim p-4">
          <TriangleAlert className="size-4 shrink-0 text-warn" />
          <p className="flex-1 text-[13px] text-warn">
            {overview.past_due > 0
              ? `${overview.past_due} subscription${overview.past_due === 1 ? "" : "s"} past due`
              : null}
            {overview.past_due > 0 && overview.canceling > 0 ? " · " : null}
            {overview.canceling > 0
              ? `${overview.canceling} set to cancel at period end`
              : null}
          </p>
          <Link
            href="/admin/users"
            className="text-[13px] font-semibold text-warn underline-offset-4 hover:underline"
          >
            Review
          </Link>
        </div>
      ) : null}

      {/* ── Headline KPIs ───────────────────────────────────────────────── */}
      <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">
        <StatTile
          label="MRR"
          value={usd(overview.mrr_cents)}
          icon={CircleDollarSign}
          hint={`${overview.paying_subscribers} paying`}
        />
        <StatTile
          label="Total users"
          value={compact(overview.total_users)}
          icon={Users}
          hint={`${conversion.toFixed(1)}% on a paid plan`}
        />
        <StatTile
          label="New this week"
          value={compact(overview.new_users_7d)}
          icon={UserPlus}
          hint={`${compact(overview.new_users_30d)} in 30 days`}
        />
        <StatTile
          label="Active users"
          value={compact(overview.active_users_30d)}
          icon={Activity}
          hint="made at least one request"
        />
      </div>

      <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">
        <StatTile
          label="Credits consumed"
          value={compact(Math.round(overview.credits_30d))}
          icon={Zap}
        />
        <StatTile
          label="AI requests"
          value={compact(overview.requests_30d)}
          icon={Activity}
        />
        <StatTile
          label="Minutes transcribed"
          value={compact(Math.round(overview.minutes_30d))}
          unit="min"
          icon={Clock}
        />
        <StatTile
          label="Sessions"
          value={compact(overview.sessions_30d)}
          icon={Activity}
        />
      </div>

      {/* ── Trends. One measure per chart — no second y-axis anywhere. ──── */}
      <div className="grid gap-5 lg:grid-cols-3">
        <Panel className="p-5">
          <BarChart title="Signups per day" data={signups} unit="users" tone="ok" />
        </Panel>
        <Panel className="p-5">
          <BarChart
            title="Credits per day"
            data={credits}
            unit="credits"
            decimals={1}
          />
        </Panel>
        <Panel className="p-5">
          <BarChart
            title="Sessions per day"
            data={sessions}
            unit="sessions"
            tone="info"
          />
        </Panel>
      </div>

      {/* ── Plan mix ────────────────────────────────────────────────────── */}
      <Panel className="overflow-hidden p-0">
        <div className="flex items-center justify-between gap-4 border-b border-hairline-subtle px-6 py-5">
          <SectionHeader
            eyebrow="Revenue"
            title="Plan mix"
            description="Active and trialing subscriptions, valued at list price."
          />
          <Link
            href="/admin/plans"
            className="inline-flex shrink-0 items-center gap-1.5 text-[13px] font-semibold text-brand-300 transition-colors hover:text-brand-200"
          >
            Edit plans
            <ArrowUpRight className="size-3.5" />
          </Link>
        </div>

        <DataTable
          columns={[
            { key: "plan", label: "Plan" },
            { key: "price", label: "List price", align: "right" },
            { key: "subs", label: "Subscribers", align: "right" },
            { key: "mrr", label: "MRR", align: "right" },
            { key: "share", label: "Share of MRR", align: "right" },
          ]}
        >
          {plans.map((plan) => {
            const share =
              overview.mrr_cents > 0
                ? (Number(plan.mrr_cents) / overview.mrr_cents) * 100
                : 0;

            return (
              <tr
                key={plan.plan_id}
                className="transition-colors hover:bg-white/[0.02]"
              >
                <Td className="font-semibold text-ink">
                  {plan.plan_name}
                  <span className="ml-2 font-mono text-[11px] text-ink-faint">
                    {plan.plan_id}
                  </span>
                </Td>
                <Td align="right" className="tabular">
                  {plan.price_usd_cents === 0 ? "Free" : usd(plan.price_usd_cents)}
                </Td>
                <Td align="right" className="tabular">
                  {Number(plan.subscribers).toLocaleString()}
                </Td>
                <Td align="right" className="tabular text-ink">
                  {usd(Number(plan.mrr_cents))}
                </Td>
                <Td align="right">
                  <span className="flex items-center justify-end gap-2">
                    <span className="h-1 w-16 overflow-hidden rounded-full bg-white/[0.07]">
                      <span
                        className="block h-full rounded-full bg-brand-400"
                        style={{ width: `${share}%` }}
                      />
                    </span>
                    <span className="tabular w-9 text-right">
                      {share.toFixed(0)}%
                    </span>
                  </span>
                </Td>
              </tr>
            );
          })}
        </DataTable>
      </Panel>

      <Card className="flex flex-wrap items-center gap-4 p-5">
        <StatusPill tone="neutral">Note</StatusPill>
        <p className="flex-1 text-[13px] leading-relaxed text-ink-tertiary">
          MRR is computed from the list price of each active plan, not from
          Stripe invoices — discounts, proration and taxes are not reflected
          here. Use the Stripe dashboard for accounting figures.
        </p>
      </Card>
    </div>
  );
}
