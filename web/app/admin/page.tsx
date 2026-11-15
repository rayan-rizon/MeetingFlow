import { CountryFlag } from "@/components/admin/country-flag";
import {
  CHANNEL_LABELS,
  normalizeChannel,
  countryIdentity,
} from "@/lib/signup-acquisition";
import Link from "next/link";
import { Suspense, type ReactNode } from "react";
import {
  Activity,
  Clock,
  Globe2,
  Layers,
  ShieldCheck,
  Sparkles,
  Users,
} from "lucide-react";
import {
  CohortGrid,
  DualTrend,
  HourLoad,
  MONO_SHADES,
  Spark,
  StackStrip,
} from "@/components/console/charts";
import {
  AttentionRow,
  Blank,
  Cell,
  Deck,
  DeckHeader,
  Delta,
  FunnelRung,
  Grid,
  LiveDot,
  MUTED,
  Meter,
  NUM,
  PageHead,
  Rail,
  RailCell,
  Row,
  type SignalTone,
  Tip,
  WindowPicker,
  ago,
  compact,
  cost,
  money,
  num,
  pct,
  shortDate,
} from "@/components/console/kit";
import {
  getActionQueue,
  getActivationFunnel,
  getContextCoverage,
  getGeoBreakdown,
  getHourlyActivity,
  getMeetingBreakdown,
  getNearCreditLimitCount,
  getOverviewV2,
  getPlanBreakdown,
  getRecentSignups,
  getRevenueByCurrency,
  getRequestMix,
  getRetentionCohorts,
  getStaffUsage,
  getSystemHealth,
  getTopAccounts,
  getUsageSeriesV2,
  parseWindow,
  getProviderBalances,
  type ProviderAccount,
  withAdmin,
} from "@/lib/admin";
import { formatMoney } from "@/lib/plans";
import { cn } from "@/lib/utils";

export const dynamic = "force-dynamic";

const SEVERITY_TONE: Record<string, SignalTone> = {
  high: "danger",
  medium: "warn",
  low: "idle",
};

const LANES = ["transcription", "streaming", "generation"] as const;

const LANE_LABEL: Record<string, string> = {
  transcription: "Transcription",
  streaming: "Streaming",
  generation: "Answers",
};

const COMPONENT_LABEL: Record<string, string> = {
  database: "Database",
  "ai-proxy": "AI answers",
  "nova-stt": "Batch STT",
  "flux-relay": "Live STT",
  vision: "Vision",
  "stripe-webhook": "Billing",
  "lifecycle-email-worker": "Emails",
};

/** Quiet text link in a deck header — colour on this page is kept for state. */
const DECK_LINK =
  "text-[11.5px] font-medium text-ink-tertiary transition-colors hover:text-ink";

/**
 * Groups the decks below the headline figures into the questions an operator
 * asks in order: money, growth, usage, then the accounts behind them.
 */
function Section({ title, children }: { title: string; children: ReactNode }) {
  return (
    <section className="space-y-3 pt-4">
      <h2 className="text-[13px] font-semibold text-ink-secondary">{title}</h2>
      <div className="grid grid-cols-12 gap-4">{children}</div>
    </section>
  );
}

/** One label/value line in a small deck's definition list. */
function Fact({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className="flex items-baseline justify-between gap-2">
      <dt className="text-[12px] text-ink-secondary">{label}</dt>
      <dd className={cn(NUM, "text-[13px] font-semibold text-ink")}>
        {children}
      </dd>
    </div>
  );
}

type AttentionItem = {
  key: string;
  tone: SignalTone;
  count?: number;
  label: string;
  detail: string;
  href: string;
};

const TONE_RANK: Record<SignalTone, number> = {
  danger: 0,
  warn: 1,
  brand: 2,
  info: 2,
  ok: 3,
  idle: 3,
};

/**
 * A provider account that is about to run dry. The database queue only sees a
 * provider once it is already refusing requests; these come from the live
 * balance, so a top-up can happen before users notice anything.
 */
function balanceAlerts(accounts: ProviderAccount[]): AttentionItem[] {
  return accounts.flatMap((account): AttentionItem[] => {
    const base = { key: `balance-${account.provider}`, href: "/admin/health" };
    const left = account.remaining === null ? null : `${cost(account.remaining)} left`;
    switch (account.state) {
      case "empty":
        return [{ ...base, tone: "danger", label: `${account.provider} is out of credit`, detail: `${account.covers} stops until it is topped up.` }];
      case "low":
        return [{ ...base, tone: "warn", label: `${account.provider} balance is low`, detail: [left, account.detail].filter(Boolean).join(" · ") }];
      case "setup_required":
        return [{ ...base, tone: "warn", label: `${account.provider} balance can't be read`, detail: account.detail }];
      case "error":
        return [{ ...base, tone: "idle", label: `${account.provider} balance check failed`, detail: account.detail }];
      default:
        return [];
    }
  });
}

async function NeedsAttention({ items }: { items: AttentionItem[] }) {
  const balances = balanceAlerts(await getProviderBalances());
  return <AttentionDeck items={[...balances, ...items]} />;
}

function AttentionDeck({
  items,
  checking = false,
}: {
  items: AttentionItem[];
  checking?: boolean;
}) {
  const sorted = [...items].sort((a, b) => TONE_RANK[a.tone] - TONE_RANK[b.tone]);
  const urgent = sorted.filter((item) => item.tone === "danger" || item.tone === "warn").length;

  return (
    <Deck className="col-span-12 flex flex-col lg:col-span-4">
      <DeckHeader title="Needs attention">
        <span
          className={cn(
            NUM,
            "text-[12px] font-semibold",
            sorted.some((item) => item.tone === "danger")
              ? "text-danger"
              : urgent
                ? "text-warn"
                : MUTED,
          )}
        >
          {sorted.length}
        </span>
      </DeckHeader>
      {sorted.length === 0 && !checking ? (
        <Blank icon={ShieldCheck} title="Nothing waiting on you">
          Low provider balances, failed payments, degraded providers and churn
          risks show up here as soon as they happen.
        </Blank>
      ) : (
        <div className="flex-1 space-y-0.5 p-2">
          {sorted.map((item) => (
            <AttentionRow
              key={item.key}
              tone={item.tone}
              count={item.count}
              label={item.label}
              detail={item.detail}
              href={item.href}
            />
          ))}
          {checking ? (
            <p className="px-2.5 py-2 text-[12px] text-ink-tertiary" aria-live="polite">
              Checking provider balances…
            </p>
          ) : null}
        </div>
      )}
    </Deck>
  );
}

/** Margin is the one figure on this page that should shout when it is bad. */
function marginTone(margin: number | null): SignalTone | undefined {
  if (margin === null) return undefined;
  if (margin < 0) return "danger";
  if (margin < 50) return "warn";
  return "ok";
}

export default async function AdminOverviewPage({
  searchParams,
}: {
  searchParams: Promise<{ days?: string }>;
}) {
  const days = parseWindow((await searchParams).days);

  const [
    ,
    [
      overview,
      series,
      rawActions,
      funnel,
      context,
      cohorts,
      hourly,
      meetings,
      mix,
      geo,
      topAccounts,
      staffUsage,
      recent,
      plans,
      health,
      revenueByCurrency,
      nearCreditLimit,
    ],
  ] = await withAdmin(() =>
    Promise.all([
      getOverviewV2(days),
      getUsageSeriesV2(days),
      getActionQueue(),
      getActivationFunnel(),
      getContextCoverage(),
      getRetentionCohorts(12),
      getHourlyActivity(days),
      getMeetingBreakdown(days),
      getRequestMix(days),
      getGeoBreakdown(),
      getTopAccounts(days, 6),
      getStaffUsage(days),
      getRecentSignups(6),
      getPlanBreakdown(),
      getSystemHealth(),
      getRevenueByCurrency(days),
      getNearCreditLimitCount(),
    ]),
  );

  const { totals, revenue, economics, activity } = overview;
  const recurringRevenue = revenueByCurrency.filter(
    (row) => Number(row.recurring_mrr_cents) > 0,
  );
  const recurringMrr = recurringRevenue
    .map((row) => formatMoney(Number(row.recurring_mrr_cents)))
    .join(" + ");
  const hasNonUsdRevenue = recurringRevenue.some(
    (row) => row.currency !== "USD",
  );
  const actions = rawActions
    .filter((action) => action.key !== "near_limit")
    .concat(
      Number(nearCreditLimit) > 0
        ? [
            {
              key: "near_limit",
              label: "near their credit limit",
              detail: "Above 80% of this month's currency-specific allowance",
              count: Number(nearCreditLimit),
              severity: "medium" as const,
              href: "/admin/users",
            },
          ]
        : [],
    );

  const queueItems: AttentionItem[] = actions.map((action) => ({
    key: action.key,
    tone: SEVERITY_TONE[action.severity],
    count: action.count,
    label: action.label,
    detail: action.detail,
    href: action.href,
  }));

  /* ── Derived series ──────────────────────────────────────────────────── */

  const trend = series.map((point) => ({
    day: shortDate(point.day),
    primary: Number(point.requests),
    secondary: Number(point.cogs_usd),
  }));

  const sparkRequests = series.map((p) => Number(p.requests));
  const sparkCost = series.map((p) => Number(p.cogs_usd));
  const sparkSessions = series.map((p) => Number(p.sessions));
  const sparkActive = series.map((p) => Number(p.active_users));

  /* ── Funnel geometry ─────────────────────────────────────────────────── */

  const funnelTop = funnel[0]?.users || 1;
  const rungs = funnel.map((step, index) => {
    const previous = index === 0 ? null : funnel[index - 1].users;
    const drop =
      previous === null || previous === 0
        ? null
        : Math.round(((previous - step.users) / previous) * 100);
    return { ...step, drop, share: (step.users / funnelTop) * 100 };
  });
  const worstDrop = Math.max(
    ...rungs.slice(1, -1).map((rung) => rung.drop ?? 0),
    0,
  );
  const rungsWithWorst = rungs.map((rung) => ({
    ...rung,
    worst: rung.drop !== null && rung.drop === worstDrop && rung.drop > 0,
  }));

  /* ── Composition ─────────────────────────────────────────────────────── */

  const laneTotals = mix.reduce<Record<string, number>>((acc, row) => {
    acc[row.lane] = (acc[row.lane] ?? 0) + Number(row.cost_usd);
    return acc;
  }, {});
  // Lanes are categories, not states, so they are told apart by grey steps
  // rather than three signal colours. Ordered by spend so the darkest step is
  // always the biggest share.
  const laneSegments = LANES.filter((lane) => (laneTotals[lane] ?? 0) > 0)
    .sort((a, b) => laneTotals[b] - laneTotals[a])
    .map((lane) => ({
      key: lane,
      label: LANE_LABEL[lane],
      value: laneTotals[lane],
      tone: "idle" as SignalTone,
    }));
  const laneShade = (lane: string) => {
    const index = laneSegments.findIndex((segment) => segment.key === lane);
    return MONO_SHADES[Math.max(index, 0) % MONO_SHADES.length];
  };

  const mixMaxCost = Math.max(...mix.map((row) => Number(row.cost_usd)), 0);
  // The lane strip already shows the whole split; the list only needs the
  // biggest line items. The full per-model table lives on the health page.
  const MIX_ROWS = 6;
  const mixShown = mix.slice(0, MIX_ROWS);
  const mixRest = mix.slice(MIX_ROWS);
  const mixRestCost = mixRest.reduce(
    (sum, row) => sum + Number(row.cost_usd),
    0,
  );
  const meetingMax = Math.max(
    ...meetings.map((row) => Number(row.sessions)),
    0,
  );
  const geoMax = Math.max(...geo.map((row) => Number(row.users)), 0);
  const accountMax = Math.max(
    ...topAccounts.map((row) => Number(row.cost_usd)),
    0,
  );

  const degraded = health.filter((row) => row.status === "degraded");
  const idle = health.filter(
    (row) => row.status === "idle" || row.status === "stale",
  );
  // Health is reported per component AND provider, so a component id is no
  // longer unique. Where it repeats, the dot has to name its provider —
  // otherwise two chips read "AI answers" and the degraded one is unidentifiable.
  const providersPerComponent = health.reduce<Record<string, number>>(
    (acc, row) => {
      acc[row.component] = (acc[row.component] ?? 0) + 1;
      return acc;
    },
    {},
  );
  const margin = economics.gross_margin_pct;
  const packRevenue = revenueByCurrency.filter(
    (row) => Number(row.pack_cents) > 0,
  );
  const packOrders = revenueByCurrency.reduce(
    (sum, row) => sum + Number(row.pack_orders),
    0,
  );
  const contextCoverage =
    context && context.users > 0
      ? Math.round((context.profiles / context.users) * 100)
      : 0;

  return (
    <div className="space-y-4">
      <PageHead
        title="Overview"
        description={`Revenue, cost and usage across every account, compared with the ${days} days before.`}
      >
        <WindowPicker days={days} basePath="/admin" />
      </PageHead>

      {/* ── Service strip. Every component+provider, one line, always visible.
           A component can report more than one provider — `ai-proxy` did for
           Google and OpenRouter until 2026-09-24 — and those must stay separable here, or
           one provider's outage hides behind the other's healthy dot. ────── */}
      <Deck className="flex flex-wrap items-center gap-x-5 gap-y-2.5 px-4 py-3 sm:py-2.5">
        <span className="order-1 flex items-center gap-1.5 sm:order-none">
          <LiveDot tone={degraded.length ? "warn" : "ok"} />
          <span
            className={cn(
              "text-[12px] font-semibold",
              degraded.length ? "text-warn" : "text-ink",
            )}
          >
            {degraded.length
              ? `${degraded.length} degraded`
              : idle.length
                ? `${idle.length} idle, no traffic`
                : "All systems ok"}
          </span>
        </span>
        {/* Phone: a two-column list under the status line. Desktop: `contents`
            dissolves this wrapper so the dots keep flowing on one wrapping line. */}
        <div className="order-3 grid basis-full grid-cols-2 gap-x-4 gap-y-2 border-t border-hairline-subtle pt-2.5 sm:order-none sm:contents">
        {health.map((row) => {
          const label = COMPONENT_LABEL[row.component] ?? row.component;
          const name =
            providersPerComponent[row.component] > 1
              ? `${label} · ${row.provider}`
              : label;
          const tone: SignalTone =
            row.status === "ok"
              ? "ok"
              : row.status === "idle" || row.status === "stale"
                ? "idle"
                : "warn";
          return (
            <Tip
              key={`${row.component}-${row.provider}`}
              content={
                <>
                  <span className="block font-semibold text-ink">
                    {COMPONENT_LABEL[row.component] ?? row.component} ·{" "}
                    {row.provider}
                  </span>
                  <span className="block">
                    {row.status === "idle" || row.status === "stale"
                      ? "No activity in the last 24 hours"
                      : `${Number(row.success_rate).toFixed(1)}% success over 24h`}
                    {row.p95_latency_ms ? ` · p95 ${row.p95_latency_ms}ms` : ""}
                  </span>
                  {row.last_error_code ? (
                    <span className="block text-danger">
                      Last error: {row.last_error_code}
                    </span>
                  ) : null}
                </>
              }
            >
              <span className="flex items-center gap-1.5">
                <span
                  aria-hidden="true"
                  className={cn(
                    "size-1.5 rounded-full",
                    tone === "ok"
                      ? "bg-ok"
                      : tone === "warn"
                        ? "bg-warn"
                        : "bg-ink-faint",
                  )}
                />
                <span
                  className={cn(
                    "text-[12px]",
                    tone === "warn" ? "text-warn" : "text-ink-tertiary",
                  )}
                >
                  {name}
                </span>
              </span>
            </Tip>
          );
        })}
        </div>
        <Link href="/admin/health" className={cn(DECK_LINK, "order-2 ml-auto sm:order-none")}>
          Provider health
        </Link>
      </Deck>

      {/* ── Headline figures. Money on the first line, usage on the second. ─ */}
      <Rail>
        <RailCell
          label="MRR"
          value={recurringMrr || "$0"}
          sub={`${totals.paying_subscribers} paying ${
            totals.paying_subscribers === 1 ? "subscriber" : "subscribers"
          }`}
          tip="Monthly recurring list revenue, kept separate by billing currency. Discounts, proration and tax are not reflected — use Stripe for accounting figures."
        />
        <RailCell
          label="Gross margin"
          value={hasNonUsdRevenue ? "—" : pct(margin, 1)}
          tone={hasNonUsdRevenue ? "idle" : marginTone(margin)}
          sub={`${cost(economics.cogs_monthly_usd)}/mo AI cost`}
          tip={
            hasNonUsdRevenue
              ? "Margin is not combined across currencies without a stored accounting exchange rate. Revenue and USD provider cost are shown separately."
              : "MRR minus the window's provider cost normalised to 30 days, as a share of MRR. Infrastructure, Stripe fees and salaries are not included."
          }
        />
        <RailCell
          label="AI cost"
          value={cost(economics.cogs_usd)}
          delta={
            <Delta
              value={economics.cogs_usd}
              previous={economics.cogs_prev_usd}
              invert
            />
          }
          spark={<Spark data={sparkCost} tone="idle" />}
          sub={`${cost(economics.cost_per_active_usd)} per active user`}
          tip="Estimated provider COGS from measured tokens and audio seconds, at list prices. Rising cost is shown in red even though the arrow points up."
        />
        <RailCell
          label="Credit cover"
          value={
            economics.credit_burn_ratio === null
              ? "—"
              : `${economics.credit_burn_ratio.toFixed(2)}×`
          }
          tone={
            economics.credit_burn_ratio === null
              ? undefined
              : economics.credit_burn_ratio < 1
                ? "danger"
                : economics.credit_burn_ratio < 1.5
                  ? "warn"
                  : "ok"
          }
          sub={`${num(activity.credits, 0)} credits billed`}
          tip="Credits billed to users, in dollar terms, over what the providers actually charged. Below 1.0× means credit pricing is not covering the bill."
        />

        <RailCell
          label="Active users"
          value={compact(activity.active_users)}
          delta={
            <Delta
              value={activity.active_users}
              previous={activity.active_users_prev}
            />
          }
          spark={<Spark data={sparkActive} tone="idle" />}
          sub={`${activity.dau} today · ${activity.wau} this week`}
          tip="Distinct accounts that made at least one AI request in the window."
        />
        <RailCell
          label="Requests"
          value={compact(activity.requests)}
          delta={
            <Delta
              value={activity.requests}
              previous={activity.requests_prev}
            />
          }
          spark={<Spark data={sparkRequests} tone="idle" />}
          sub={
            activity.p95_latency_ms
              ? `p95 ${(activity.p95_latency_ms / 1000).toFixed(1)}s per answer`
              : "No latency samples yet"
          }
          tip="Every billable call across the answer, streaming and transcription lanes."
        />
        <RailCell
          label="Meetings"
          value={compact(activity.sessions)}
          delta={
            <Delta
              value={activity.sessions}
              previous={activity.sessions_prev}
            />
          }
          spark={<Spark data={sparkSessions} tone="idle" />}
          sub={`${activity.avg_session_minutes} min · ${activity.avg_questions} questions each`}
          tip="Completed meetings. Transcript content is never stored — only these counters."
        />
        <RailCell
          label="Signups"
          value={compact(activity.signups)}
          delta={
            <Delta value={activity.signups} previous={activity.signups_prev} />
          }
          sub={`${compact(totals.users)} accounts in ${totals.countries} ${
            totals.countries === 1 ? "country" : "countries"
          }`}
          tip="New accounts created in the window, against the same length of time before it."
        />
      </Rail>

      {/* ── What needs a human, and the shape of the window ──────────────── */}
      <div className="grid grid-cols-12 gap-4">
        {/* Balances come from each provider's billing API, the slowest read
            here, so the queue renders at once and they stream into it. */}
        <Suspense fallback={<AttentionDeck items={queueItems} checking />}>
          <NeedsAttention items={queueItems} />
        </Suspense>

        <Deck className="col-span-12 lg:col-span-8">
          <DeckHeader
            title="Requests and cost"
            label={`${days} days`}
            note="Where the cost line pulls above the request area, each call got more expensive."
            tip="Each line is scaled to its own peak, so what matters is whether the two shapes move together. Hover a day for exact figures and cost per call."
          />
          <div className="p-4">
            <DualTrend
              data={trend}
              primaryLabel="AI requests"
              secondaryLabel="Provider cost"
              formatPrimary={(value) => `${num(value)} requests`}
              formatSecondary={(value) => cost(value)}
            />
          </div>
        </Deck>
      </div>

      <Section title="Revenue and cost">
        <Deck className="col-span-12 overflow-hidden lg:col-span-7">
          <DeckHeader
            title="Plan mix"
            label="USD list price"
            note="Each tier at its USD list price. Local-currency revenue is in MRR above."
          >
            <Link href="/admin/plans" className={DECK_LINK}>
              Edit plans
            </Link>
          </DeckHeader>
          <Grid
            minWidth={460}
            columns={[
              { key: "plan", label: "Plan" },
              { key: "price", label: "Price", align: "right" },
              { key: "subs", label: "Subs", align: "right" },
              { key: "mrr", label: "MRR", align: "right" },
              { key: "share", label: "Share", align: "right" },
            ]}
          >
            {plans.map((plan) => {
              const share =
                revenue.mrr_cents > 0
                  ? (Number(plan.mrr_cents) / revenue.mrr_cents) * 100
                  : 0;
              return (
                <Row key={plan.plan_id}>
                  <Cell className="font-semibold text-ink">
                    {plan.plan_name}
                  </Cell>
                  <Cell align="right" className={NUM}>
                    {plan.price_usd_cents === 0
                      ? "Free"
                      : money(plan.price_usd_cents)}
                  </Cell>
                  <Cell align="right" className={NUM}>
                    {num(Number(plan.subscribers))}
                  </Cell>
                  <Cell align="right" className={cn(NUM, "text-ink")}>
                    {money(Number(plan.mrr_cents))}
                  </Cell>
                  <Cell align="right">
                    <span className="flex items-center justify-end gap-2">
                      <span className="h-1 w-12 overflow-hidden rounded-full bg-white/[0.06]">
                        <span
                          className="block h-full rounded-full bg-white/40"
                          style={{ width: `${share}%` }}
                        />
                      </span>
                      <span className={cn(NUM, "w-8 text-right")}>
                        {share.toFixed(0)}%
                      </span>
                    </span>
                  </Cell>
                </Row>
              );
            })}
          </Grid>
        </Deck>

        <Deck className="col-span-12 lg:col-span-5">
          <DeckHeader
            title="Credit packs"
            label={`${days} days`}
            note="One-off purchases. Real cash, kept outside MRR."
          />
          <div className="space-y-4 p-4">
            <div className="space-y-1">
              {packRevenue.length > 0 ? (
                packRevenue.map((row) => (
                  <p key={row.currency} className="flex items-baseline gap-2">
                    <span
                      className={cn(NUM, "text-[22px] font-semibold text-ink")}
                    >
                      {formatMoney(Number(row.pack_cents))}
                    </span>
                    <Delta
                      value={Number(row.pack_cents)}
                      previous={Number(row.pack_prev_cents)}
                    />
                  </p>
                ))
              ) : (
                <p className={cn(NUM, "text-[22px] font-semibold text-ink")}>
                  $0
                </p>
              )}
            </div>
            <dl className="space-y-2 border-t border-hairline-subtle pt-3">
              <Fact label="Orders">{packOrders}</Fact>
              {recurringRevenue.length === 1 ? (
                <Fact label="Average revenue per subscriber">
                  {formatMoney(
                    Math.round(
                      Number(recurringRevenue[0].recurring_mrr_cents) /
                        Math.max(Number(recurringRevenue[0].subscribers), 1),
                    ),
                  )}
                </Fact>
              ) : null}
            </dl>
          </div>
        </Deck>

        <Deck className="col-span-12 lg:col-span-5">
          <DeckHeader
            title="AI cost by lane"
            label={`${days} days`}
            tip="Provider cost split across transcription (speech to text), real-time streaming, and answers (language models)."
          >
            <Link href="/admin/health" className={DECK_LINK}>
              By model
            </Link>
          </DeckHeader>
          {mix.length === 0 ? (
            <Blank icon={Sparkles} title="No requests in this window">
              Once traffic arrives, every lane is broken out here with its share
              of provider cost.
            </Blank>
          ) : (
            <div className="space-y-4 p-4">
              {laneSegments.length > 1 ? (
                <StackStrip segments={laneSegments} monochrome />
              ) : null}
              <div className="space-y-2.5">
                {mixShown.map((row) => (
                  <Tip
                    key={row.request_type}
                    className="block w-full"
                    content={
                      <>
                        <span className="block font-semibold text-ink">
                          {row.request_type} ·{" "}
                          {LANE_LABEL[row.lane] ?? row.lane}
                        </span>
                        <span className="block text-ink-secondary">
                          {cost(Number(row.cost_usd))} across{" "}
                          {compact(row.requests)} calls
                        </span>
                        {row.avg_latency_ms ? (
                          <span className="block text-ink-tertiary">
                            Average latency {row.avg_latency_ms}ms
                          </span>
                        ) : null}
                        {row.audio_minutes ? (
                          <span className="block text-ink-tertiary">
                            {row.audio_minutes} minutes of audio
                          </span>
                        ) : null}
                      </>
                    }
                  >
                    <Meter
                      label={
                        <span className="flex items-center gap-1.5 text-ink">
                          <span
                            aria-hidden="true"
                            className={cn(
                              "size-1.5 shrink-0 rounded-[2px]",
                              laneShade(row.lane),
                            )}
                          />
                          {row.request_type}
                        </span>
                      }
                      pct={
                        mixMaxCost > 0
                          ? (Number(row.cost_usd) / mixMaxCost) * 100
                          : 0
                      }
                      tone="idle"
                      value={cost(Number(row.cost_usd))}
                      trailing={
                        <span
                          className={cn(
                            NUM,
                            "shrink-0 text-[11px] text-ink-tertiary",
                          )}
                        >
                          {compact(row.requests)} calls
                        </span>
                      }
                    />
                  </Tip>
                ))}
              </div>
              {mixRest.length > 0 ? (
                <Link
                  href="/admin/health"
                  className="flex items-baseline justify-between gap-2 border-t border-hairline-subtle pt-3 text-[12px] text-ink-tertiary transition-colors hover:text-ink"
                >
                  <span>
                    {mixRest.length} more{" "}
                    {mixRest.length === 1 ? "type" : "types"}
                  </span>
                  <span className={cn(NUM, "font-semibold")}>
                    {cost(mixRestCost)}
                  </span>
                </Link>
              ) : null}
            </div>
          )}
        </Deck>

        <Deck className="col-span-12 overflow-hidden lg:col-span-7">
          <DeckHeader
            title="Heaviest accounts"
            label={`${days} days`}
            note="Ranked by provider cost. Margin uses the plan's USD list price."
          />
          {topAccounts.length === 0 ? (
            <Blank icon={Users} title="No consumption in this window">
              Accounts rank here by provider spend, so one burning more than its
              plan is visible before the invoice is.
            </Blank>
          ) : (
            <Grid
              minWidth={560}
              columns={[
                { key: "account", label: "Account" },
                { key: "plan", label: "Plan" },
                { key: "requests", label: "Requests", align: "right" },
                { key: "cost", label: "AI cost", align: "right" },
                { key: "margin", label: "Margin", align: "right" },
                { key: "seen", label: "Last seen", align: "right" },
              ]}
            >
              {topAccounts.map((account) => (
                <Row key={account.user_id}>
                  <Cell className="max-w-[200px]">
                    <Link
                      href={`/admin/users/${account.user_id}`}
                      className="block truncate font-semibold text-ink hover:underline"
                    >
                      {account.full_name || account.email}
                    </Link>
                    {account.full_name ? (
                      <span className="block truncate text-[11px] text-ink-faint">
                        {account.email}
                      </span>
                    ) : null}
                  </Cell>
                  <Cell
                    className={
                      account.plan_cents > 0 ? "text-ink" : "text-ink-tertiary"
                    }
                  >
                    {account.plan_name}
                  </Cell>
                  <Cell align="right" className={NUM}>
                    {compact(Number(account.requests))}
                  </Cell>
                  <Cell align="right">
                    <span className="flex items-center justify-end gap-2">
                      <span className="hidden h-1 w-10 overflow-hidden rounded-full bg-white/[0.06] sm:block">
                        <span
                          className="block h-full rounded-full bg-white/40"
                          style={{
                            width: `${
                              accountMax > 0
                                ? (Number(account.cost_usd) / accountMax) * 100
                                : 0
                            }%`,
                          }}
                        />
                      </span>
                      <span className={cn(NUM, "text-ink")}>
                        {cost(Number(account.cost_usd))}
                      </span>
                    </span>
                  </Cell>
                  <Cell
                    align="right"
                    className={cn(
                      NUM,
                      Number(account.margin_usd) < 0
                        ? "font-semibold text-danger"
                        : "text-ink-secondary",
                    )}
                  >
                    {Number(account.margin_usd) < 0 ? "−" : ""}
                    {cost(Math.abs(Number(account.margin_usd)))}
                  </Cell>
                  <Cell align="right" className={cn(NUM, "text-ink-faint")}>
                    {ago(account.last_seen)}
                  </Cell>
                </Row>
              ))}
            </Grid>
          )}
        </Deck>

        <Deck className="col-span-12 overflow-hidden">
          <DeckHeader
            title="Admin usage"
            label={`${days} days`}
            note="Staff accounts' own consumption. It is left out of every customer figure on this page."
          />
          {staffUsage.length === 0 ? (
            <Blank icon={Users} title="No staff accounts">
              Staff accounts appear here with their own usage.
            </Blank>
          ) : (
            <Grid
              minWidth={560}
              columns={[
                { key: "account", label: "Account" },
                { key: "role", label: "Role" },
                { key: "requests", label: "Requests", align: "right" },
                { key: "audio", label: "Audio min", align: "right" },
                { key: "cost", label: "AI cost", align: "right" },
                { key: "seen", label: "Last seen", align: "right" },
              ]}
            >
              {staffUsage.map((account) => (
                <Row key={account.user_id}>
                  <Cell className="max-w-[200px]">
                    <Link
                      href={`/admin/users/${account.user_id}`}
                      className="block truncate font-semibold text-ink hover:underline"
                    >
                      {account.full_name || account.email}
                    </Link>
                    {account.full_name ? (
                      <span className="block truncate text-[11px] text-ink-faint">
                        {account.email}
                      </span>
                    ) : null}
                  </Cell>
                  <Cell className="capitalize text-ink-secondary">
                    {account.role}
                  </Cell>
                  <Cell align="right" className={NUM}>
                    {compact(Number(account.requests))}
                  </Cell>
                  <Cell align="right" className={NUM}>
                    {compact(Number(account.audio_minutes))}
                  </Cell>
                  <Cell align="right" className={cn(NUM, "text-ink")}>
                    {cost(Number(account.cost_usd))}
                  </Cell>
                  <Cell align="right" className={cn(NUM, "text-ink-faint")}>
                    {account.last_seen ? ago(account.last_seen) : "—"}
                  </Cell>
                </Row>
              ))}
            </Grid>
          )}
        </Deck>
      </Section>

      <Section title="Growth">
        <Deck className="col-span-12 lg:col-span-5">
          <DeckHeader
            title="Activation"
            label="All time"
            note="Each step adds one condition to the one above it."
            tip="Conversion across onboarding milestones. The biggest drop is where accounts stall before their first meeting."
          />
          <div className="space-y-2.5 p-4">
            {rungsWithWorst.map((rung, index) => (
              <Tip
                key={rung.step_key}
                className="block w-full"
                content={
                  <>
                    <span className="block font-semibold text-ink">
                      {rung.label}
                    </span>
                    <span className="block text-ink-secondary">
                      {rung.users.toLocaleString()} accounts (
                      {rung.share.toFixed(1)}% of signups)
                    </span>
                    {rung.drop !== null && rung.drop > 0 ? (
                      <span
                        className={cn(
                          "block",
                          rung.worst ? "text-danger" : "text-ink-tertiary",
                        )}
                      >
                        −{rung.drop}% from the previous step
                        {rung.worst ? " · biggest leak" : ""}
                      </span>
                    ) : (
                      <span className="block text-ink-tertiary">
                        First step
                      </span>
                    )}
                  </>
                }
              >
                <FunnelRung
                  label={rung.label}
                  users={rung.users}
                  share={rung.share}
                  drop={rung.drop}
                  first={index === 0}
                  worst={
                    index > 0 &&
                    index < rungs.length - 1 &&
                    worstDrop > 0 &&
                    rung.drop === worstDrop
                  }
                />
              </Tip>
            ))}
          </div>
        </Deck>

        <Deck className="col-span-12 md:col-span-7 lg:col-span-4">
          <DeckHeader
            title="Retention"
            label="12 weeks"
            note="Share of each weekly cohort that made a request that week."
          />
          <div className="p-3.5">
            {cohorts.length === 0 ? (
              <Blank icon={Clock} title="No cohorts yet">
                Cohorts appear once accounts sign up inside the last twelve
                weeks. Unlived weeks show a dash, never a zero.
              </Blank>
            ) : (
              <CohortGrid rows={cohorts} />
            )}
          </div>
        </Deck>

        <Deck className="col-span-12 md:col-span-5 lg:col-span-3">
          <DeckHeader title="Context profiles" />
          <div className="space-y-4 p-4">
            <div>
              <p
                className={cn(
                  NUM,
                  "text-[22px] font-semibold leading-none text-ink",
                )}
              >
                {pct(contextCoverage)}
              </p>
              <p className="mt-1.5 text-[12px] text-ink-tertiary">
                {context?.profiles ?? 0} of {context?.users ?? 0} accounts have
                one
              </p>
            </div>
            <dl className="space-y-2 border-t border-hairline-subtle pt-3">
              <Fact label="With résumé">{context?.with_resume ?? 0}</Fact>
              <Fact label="With job description">
                {context?.with_job_post ?? 0}
              </Fact>
              <div className="flex items-baseline justify-between gap-2">
                <dt className="shrink-0 text-[12px] text-ink-secondary">
                  Top role
                </dt>
                <dd className="truncate text-[12px] font-semibold text-ink">
                  {context?.top_role ?? "—"}
                </dd>
              </div>
            </dl>
          </div>
        </Deck>
      </Section>

      <Section title="Usage">
        <Deck className="col-span-12 lg:col-span-7">
          <DeckHeader
            title="Load by hour"
            label={`${days} days · UTC`}
            note="Requests per hour of the day. The highlighted column is the peak."
          />
          <div className="p-4">
            {activity.requests === 0 ? (
              <Blank icon={Activity} title="No traffic in this window">
                Hourly load appears as soon as accounts start making requests.
              </Blank>
            ) : (
              <HourLoad data={hourly} />
            )}
          </div>
        </Deck>

        <Deck className="col-span-12 lg:col-span-5">
          <DeckHeader title="Meeting types" label={`${days} days`}>
            <Link href="/admin/sessions" className={DECK_LINK}>
              All meetings
            </Link>
          </DeckHeader>
          {meetings.length === 0 ? (
            <Blank icon={Layers} title="No meetings in this window">
              Every meeting is tagged with its type — interview, sales call,
              standup — and the mix appears here.
            </Blank>
          ) : (
            <div className="space-y-2.5 p-4">
              {meetings.slice(0, 7).map((row) => (
                <Meter
                  key={row.meeting_type}
                  label={<span className="text-ink">{row.meeting_type}</span>}
                  pct={
                    meetingMax > 0
                      ? (Number(row.sessions) / meetingMax) * 100
                      : 0
                  }
                  tone="idle"
                  value={num(Number(row.sessions))}
                  trailing={
                    <span
                      className={cn(
                        NUM,
                        "shrink-0 text-[11px] text-ink-tertiary",
                      )}
                    >
                      {row.users} {row.users === 1 ? "user" : "users"} ·{" "}
                      {row.avg_minutes}m avg
                    </span>
                  }
                />
              ))}
            </div>
          )}
        </Deck>
      </Section>

      <Section title="Accounts">
        <Deck className="col-span-12 lg:col-span-7">
          <DeckHeader title="Newest accounts">
            <Link href="/admin/users" className={DECK_LINK}>
              All users
            </Link>
          </DeckHeader>
          {recent.length === 0 ? (
            <Blank icon={Users} title="No accounts yet">
              New signups land here with whether they verified, built a context
              profile, and got as far as a first request.
            </Blank>
          ) : (
            <ul className="divide-y divide-hairline-subtle">
              {recent.map((user) => {
                const channel = normalizeChannel(user.signup_channel);
                return (
                  <li key={user.user_id}>
                    <Link
                      href={`/admin/users/${user.user_id}`}
                      className="flex items-center gap-3 px-4 py-2.5 transition-colors hover:bg-white/[0.02]"
                    >
                      <span
                        aria-hidden="true"
                        className="grid size-7 shrink-0 place-items-center rounded-md bg-white/[0.06] text-[11px] font-semibold text-ink-secondary"
                      >
                        {(user.full_name || user.email || "?")
                          .charAt(0)
                          .toUpperCase()}
                      </span>
                      <span className="min-w-0 flex-1">
                        <span className="flex items-center gap-1.5">
                          <span className="truncate text-[12.5px] font-semibold text-ink">
                            {user.full_name || user.email.split("@")[0]}
                          </span>
                          <CountryFlag code={user.country_code} />
                          {user.paid ? (
                            <span className="shrink-0 text-[11.5px] text-ink-secondary">
                              {user.plan_name}
                            </span>
                          ) : null}
                        </span>
                        <span className="mt-0.5 block truncate text-[11.5px] text-ink-tertiary">
                          {channel === "unknown"
                            ? "Source unknown"
                            : CHANNEL_LABELS[channel]}
                          {" · "}
                          {user.requests > 0
                            ? `${compact(user.requests)} requests, ${user.sessions} meetings`
                            : user.verified
                              ? "Verified, never activated"
                              : "Not verified"}
                        </span>
                      </span>
                      <span
                        className={cn(
                          NUM,
                          "shrink-0 text-[11px] text-ink-faint",
                        )}
                      >
                        {shortDate(user.created_at)}
                      </span>
                    </Link>
                  </li>
                );
              })}
            </ul>
          )}
        </Deck>

        <Deck className="col-span-12 lg:col-span-5">
          <DeckHeader title="Countries" />
          {geo.length === 0 ? (
            <Blank icon={Globe2} title="No country data yet">
              Country is captured on the profile at signup and drives which
              currency an account is billed in.
            </Blank>
          ) : (
            <div className="space-y-2.5 p-4">
              {geo.slice(0, 6).map((row) => {
                const country = countryIdentity(row.country_code);
                // USD is the default; only a grandfathered other currency is
                // worth naming, since it is what splits a country into two rows.
                const currency = row.currency.toUpperCase();
                return (
                  <Meter
                    key={`${row.country_code}-${row.currency}`}
                    label={
                      <span className="flex items-center gap-1.5 text-ink">
                        {country
                          ? `${country.flag} ${country.name}`
                          : "Not captured"}
                        {currency !== "USD" ? (
                          <span className="text-[11px] text-ink-tertiary">
                            {currency}
                          </span>
                        ) : null}
                      </span>
                    }
                    pct={geoMax > 0 ? (Number(row.users) / geoMax) * 100 : 0}
                    tone="idle"
                    value={num(Number(row.users))}
                    trailing={
                      Number(row.paying) > 0 ? (
                        <span
                          className={cn(
                            NUM,
                            "shrink-0 text-[11px] text-ink-tertiary",
                          )}
                        >
                          {row.paying} paying ·{" "}
                          {formatMoney(Number(row.mrr_cents))}
                        </span>
                      ) : null
                    }
                  />
                );
              })}
            </div>
          )}
        </Deck>
      </Section>
    </div>
  );
}
