import { CHANNEL_LABELS, normalizeChannel, countryIdentity } from "@/lib/signup-acquisition";
import Link from "next/link";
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
  Spark,
  StackStrip,
} from "@/components/console/charts";
import {
  AttentionRow,
  Blank,
  Cell,
  Chip,
  Deck,
  DeckHeader,
  Delta,
  FunnelRung,
  Grid,
  LiveDot,
  MICRO,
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
  getSystemHealth,
  getTopAccounts,
  getUsageSeriesV2,
  parseWindow,
  requireAdmin,
} from "@/lib/admin";
import { formatMoney } from "@/lib/plans";
import { cn } from "@/lib/utils";

export const dynamic = "force-dynamic";

const SEVERITY_TONE: Record<string, SignalTone> = {
  high: "danger",
  medium: "warn",
  low: "idle",
};

const LANE_TONE: Record<string, SignalTone> = {
  transcription: "info",
  streaming: "brand",
  generation: "ok",
};

const COMPONENT_LABEL: Record<string, string> = {
  database: "Database",
  "ai-proxy": "AI answers",
  "nova-stt": "Batch STT",
  "flux-relay": "Flux STT",
  vision: "Vision",
  "stripe-webhook": "Billing",
};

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
  await requireAdmin();

  const days = parseWindow((await searchParams).days);

  const [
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
    recent,
    plans,
    health,
    revenueByCurrency,
    nearCreditLimit,
  ] = await Promise.all([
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
    getRecentSignups(6),
    getPlanBreakdown(),
    getSystemHealth(),
    getRevenueByCurrency(days),
    getNearCreditLimitCount(),
  ]);

  const { totals, revenue, economics, activity } = overview;
  const recurringRevenue = revenueByCurrency.filter(
    (row) => Number(row.recurring_mrr_cents) > 0,
  );
  const recurringMrr = recurringRevenue
    .map((row) =>
      formatMoney(Number(row.recurring_mrr_cents)),
    )
    .join(" + ");
  const recurringArr = recurringRevenue
    .map((row) =>
      formatMoney(
        Number(row.recurring_mrr_cents) * 12,
      ),
    )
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
  const laneSegments = (["transcription", "streaming", "generation"] as const)
    .filter((lane) => (laneTotals[lane] ?? 0) > 0)
    .map((lane) => ({
      key: lane,
      label: lane,
      value: laneTotals[lane],
      tone: LANE_TONE[lane],
    }));

  const mixMaxCost = Math.max(...mix.map((row) => Number(row.cost_usd)), 0);
  const meetingMax = Math.max(...meetings.map((row) => Number(row.sessions)), 0);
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
  const contextCoverage =
    context && context.users > 0
      ? Math.round((context.profiles / context.users) * 100)
      : 0;

  return (
    <div className="space-y-4">
      <PageHead
        eyebrow={`Mission control · last ${days} days`}
        title="Overview"
        description="Revenue, unit economics and consumption across every account, against the preceding period of the same length."
      >
        <WindowPicker days={days} basePath="/admin" />
        <Link
          href="/admin/users"
          className="inline-flex h-9 items-center gap-2 rounded-lg border border-hairline bg-white/[0.04] px-3 text-[12px] font-semibold text-ink transition-colors hover:bg-white/[0.08]"
        >
          <Users className="size-3.5" />
          Directory
        </Link>
      </PageHead>

      {/* ── Service strip. Every component+provider, one line, always visible.
           A component can report more than one provider — `ai-proxy` did for
           Google and OpenRouter until 2026-09-24 — and those must stay separable here, or
           one provider's outage hides behind the other's healthy dot. ────── */}
      <Deck className="flex flex-wrap items-center gap-x-5 gap-y-2 px-4 py-2.5">
        <span className="flex items-center gap-1.5">
          <LiveDot tone={degraded.length ? "warn" : "ok"} />
          <span className={cn(MICRO, MUTED)}>
            {degraded.length
              ? `${degraded.length} degraded`
              : idle.length
                ? `${idle.length} idle — no traffic`
                : "All systems ok"}
          </span>
        </span>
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
                    {COMPONENT_LABEL[row.component] ?? row.component} · {row.provider}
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
                <span className={cn(MICRO, MUTED, "normal-case tracking-[0.04em]")}>
                  {name}
                </span>
              </span>
            </Tip>
          );
        })}
        <Link
          href="/admin/health"
          className={cn(MICRO, "ml-auto text-brand-300 hover:text-brand-200")}
        >
          Telemetry →
        </Link>
      </Deck>

      {/* ── Instrument rail. Eight headline figures on one face. ─────────── */}
      <Rail>
        <RailCell
          label="MRR"
          value={recurringMrr || "$0"}
          sub={`${recurringArr || "$0"} ARR · ${totals.paying_subscribers} paying`}
          tip="Monthly recurring list revenue, kept separate by billing currency. Discounts, proration and tax are not reflected — use Stripe for accounting figures."
        />
        <RailCell
          label="Gross margin"
          value={hasNonUsdRevenue ? "—" : pct(margin, 1)}
          tone={hasNonUsdRevenue ? "idle" : marginTone(margin)}
          sub={
            hasNonUsdRevenue
              ? `${recurringMrr} revenue · ${cost(economics.cogs_monthly_usd)}/mo AI cost`
              : `${recurringMrr || "$0"} in · ${cost(economics.cogs_monthly_usd)}/mo AI out`
          }
          tip={
            hasNonUsdRevenue
              ? "Margin is not combined across currencies without a stored accounting exchange rate. Revenue and USD provider cost are shown separately."
              : "MRR minus the window's provider cost normalised to 30 days, as a share of MRR. Infrastructure, Stripe fees and salaries are not included."
          }
        />
        <RailCell
          label={`AI cost · ${days}d`}
          value={cost(economics.cogs_usd)}
          delta={
            <Delta
              value={economics.cogs_usd}
              previous={economics.cogs_prev_usd}
              invert
            />
          }
          spark={<Spark data={sparkCost} tone="danger" />}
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
          live
          delta={
            <Delta
              value={activity.active_users}
              previous={activity.active_users_prev}
            />
          }
          spark={<Spark data={sparkActive} tone="ok" />}
          sub={`${activity.dau} today · ${activity.wau} week · ${activity.mau} month`}
          tip="Distinct accounts that made at least one AI request in the window."
        />
        <RailCell
          label={`Requests · ${days}d`}
          value={compact(activity.requests)}
          delta={
            <Delta value={activity.requests} previous={activity.requests_prev} />
          }
          spark={<Spark data={sparkRequests} />}
          sub={
            activity.p95_latency_ms
              ? `p95 ${(activity.p95_latency_ms / 1000).toFixed(1)}s per answer call`
              : "no latency samples yet"
          }
          tip="Every billable call across the answer, streaming and transcription lanes."
        />
        <RailCell
          label={`Meetings · ${days}d`}
          value={compact(activity.sessions)}
          delta={
            <Delta value={activity.sessions} previous={activity.sessions_prev} />
          }
          spark={<Spark data={sparkSessions} tone="info" />}
          sub={`${activity.avg_session_minutes} min avg · ${activity.avg_questions} questions each`}
          tip="Completed meetings. Transcript content is never stored — only these counters."
        />
        <RailCell
          label={`Signups · ${days}d`}
          value={compact(activity.signups)}
          delta={
            <Delta value={activity.signups} previous={activity.signups_prev} />
          }
          sub={`${compact(totals.users)} total · ${totals.countries} ${
            totals.countries === 1 ? "country" : "countries"
          }`}
          tip="New accounts created in the window, against the same length of time before it."
        />
      </Rail>

      {/* ── Row A · what needs a human, and the shape of the window ──────── */}
      <div className="grid grid-cols-12 gap-4">
        <Deck className="col-span-12 flex flex-col lg:col-span-4">
          <DeckHeader
            label="Needs you"
            tone={actions.length ? "warn" : "ok"}
            title="Action queue"
          >
            <span className={cn(NUM, "text-[12px] font-semibold", MUTED)}>
              {actions.length}
            </span>
          </DeckHeader>
          {actions.length === 0 ? (
            <Blank icon={ShieldCheck} title="Nothing waiting on you">
              Failed payments, degraded providers, stranded leases and churn
              risks surface here the moment they appear.
            </Blank>
          ) : (
            <div className="flex-1 space-y-0.5 p-2">
              {actions.map((action) => (
                <AttentionRow
                  key={action.key}
                  tone={SEVERITY_TONE[action.severity]}
                  count={action.count}
                  label={action.label}
                  detail={action.detail}
                  href={action.href}
                />
              ))}
            </div>
          )}
        </Deck>

        <Deck className="col-span-12 lg:col-span-8">
          <DeckHeader
            label={`Volume against spend · ${days}d`}
            tone="brand"
            title="Do requests and cost move together?"
            note="Where the cost line pulls above the request area, each call got more expensive."
            tip="Compares total AI request volume (amber area) against provider cost (blue dashed line). Hover over any day on the timeline to inspect exact figures and per-call unit cost."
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

        {/* ── Row B · activation, retention, grounding ──────────────────── */}
        <Deck className="col-span-12 lg:col-span-5">
          <DeckHeader
            label="Activation · all time"
            tone="ok"
            title="Where signups stop"
            note="Each rung adds one condition to the one above it."
            tip="Measures conversion across onboarding milestones. Dropoff indicates where users churn before completing setup or running their first meeting."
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
                      {rung.users.toLocaleString()} accounts ({rung.share.toFixed(1)}% of signups)
                    </span>
                    {rung.drop !== null && rung.drop > 0 ? (
                      <span className={cn("block", rung.worst ? "text-danger" : "text-ink-tertiary")}>
                        −{rung.drop}% drop from previous step{rung.worst ? " · biggest leak" : ""}
                      </span>
                    ) : (
                      <span className="block text-ok">Initial signup milestone</span>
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
            label="Retention · 12 weeks"
            title="Who comes back"
            note="Share of each cohort that ran a request that week."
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
          <DeckHeader
            label="Grounding"
            tone="info"
            title="Context profiles"
          />
          <div className="space-y-4 p-4">
            <div>
              <p className="flex items-baseline gap-2">
                <span className={cn(NUM, "text-[22px] font-semibold text-ink")}>
                  {pct(contextCoverage)}
                </span>
                <span className={cn(MICRO, MUTED)}>of accounts</span>
              </p>
              <p className={cn(MICRO, MUTED, "mt-1.5 normal-case tracking-[0.04em]")}>
                {context?.profiles ?? 0} of {context?.users ?? 0} have built one
              </p>
            </div>
            <dl className="space-y-2 border-t border-hairline-subtle pt-3">
              {[
                ["Resume attached", context?.with_resume ?? 0],
                ["Job description", context?.with_job_post ?? 0],
              ].map(([label, value]) => (
                <div key={String(label)} className="flex items-baseline justify-between gap-2">
                  <dt className={cn(MICRO, MUTED, "normal-case tracking-[0.04em]")}>
                    {label}
                  </dt>
                  <dd className={cn(NUM, "text-[13px] font-semibold text-ink")}>
                    {String(value)}
                  </dd>
                </div>
              ))}
              <div className="flex items-baseline justify-between gap-2">
                <dt className={cn(MICRO, MUTED, "normal-case tracking-[0.04em]")}>
                  Most common role
                </dt>
                <dd className="truncate text-[12px] font-semibold text-ink">
                  {context?.top_role ?? "—"}
                </dd>
              </div>
            </dl>
          </div>
        </Deck>

        {/* ── Row C · when the load lands, and which lane pays for it ───── */}
        <Deck className="col-span-12 lg:col-span-5">
          <DeckHeader
            label={`Load by hour · ${days}d`}
            title="When the product is used"
            note="Request volume by hour, UTC. The amber column is the peak."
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

        <Deck className="col-span-12 lg:col-span-7">
          <DeckHeader
            label={`Cost by lane · ${days}d`}
            tone="danger"
            title="Where the AI bill goes"
            tip="Breakdown of AI infrastructure costs across transcription (STT), real-time streaming, and generation (LLM/answers)."
          >
            <Link
              href="/admin/health"
              className={cn(MICRO, "text-brand-300 hover:text-brand-200")}
            >
              By model →
            </Link>
          </DeckHeader>
          {mix.length === 0 ? (
            <Blank icon={Sparkles} title="No requests in this window">
              Once traffic arrives, every lane is broken out here with its share
              of provider cost.
            </Blank>
          ) : (
            <div className="space-y-3 p-4">
              {laneSegments.length > 1 ? (
                <StackStrip segments={laneSegments} className="pb-1" />
              ) : null}
              <div className="space-y-1.5">
                {mix.map((row) => (
                  <Tip
                    key={row.request_type}
                    className="block w-full"
                    content={
                      <>
                        <span className="block font-semibold text-ink">
                          {row.request_type} · {row.lane} lane
                        </span>
                        <span className="block text-ink-secondary">
                          Total spend: {cost(Number(row.cost_usd))} ({compact(row.requests)} calls)
                        </span>
                        {row.avg_latency_ms ? (
                          <span className="block text-ink-tertiary">
                            Average latency: {row.avg_latency_ms}ms
                          </span>
                        ) : null}
                        {row.audio_minutes ? (
                          <span className="block text-ink-tertiary">
                            Audio processed: {row.audio_minutes} minutes
                          </span>
                        ) : null}
                      </>
                    }
                  >
                    <Meter
                      label={
                        <span className="flex items-center gap-1.5">
                          <span className="font-mono">{row.request_type}</span>
                          <Chip tone={LANE_TONE[row.lane]}>{row.lane}</Chip>
                        </span>
                      }
                      pct={
                        mixMaxCost > 0
                          ? (Number(row.cost_usd) / mixMaxCost) * 100
                          : 0
                      }
                      tone={LANE_TONE[row.lane]}
                      value={cost(Number(row.cost_usd))}
                      trailing={
                        <span className={cn(NUM, "shrink-0 text-[10px]", MUTED)}>
                          {compact(row.requests)} calls
                          {row.avg_latency_ms
                            ? ` · ${row.avg_latency_ms}ms avg`
                            : row.audio_minutes
                              ? ` · ${row.audio_minutes} min audio`
                              : ""}
                        </span>
                      }
                    />
                  </Tip>
                ))}
              </div>
            </div>
          )}
        </Deck>

        {/* ── Row D · plan mix and what people meet about ───────────────── */}
        <Deck className="col-span-12 overflow-hidden lg:col-span-7">
          <DeckHeader
            label="USD list equivalent"
            tone="brand"
            title="Plan mix"
            note="Plan comparison at each tier's USD list price; local-currency revenue is shown separately above."
          >
            <Link
              href="/admin/plans"
              className={cn(MICRO, "text-brand-300 hover:text-brand-200")}
            >
              Edit →
            </Link>
          </DeckHeader>
          <Grid
            minWidth={520}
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
                    <span className={cn(NUM, "ml-2 text-[10px] text-ink-faint")}>
                      {plan.plan_id}
                    </span>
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
                      <span className="h-1 w-12 overflow-hidden rounded-full bg-white/[0.07]">
                        <span
                          className="block h-full rounded-full bg-brand-400"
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
            label={`Meeting types · ${days}d`}
            tone="info"
            title="What people prepare for"
          >
            <Link
              href="/admin/sessions"
              className={cn(MICRO, "text-brand-300 hover:text-brand-200")}
            >
              All →
            </Link>
          </DeckHeader>
          {meetings.length === 0 ? (
            <Blank icon={Layers} title="No meetings in this window">
              Every meeting is tagged with its type — interview, sales call,
              standup — and the mix appears here.
            </Blank>
          ) : (
            <div className="space-y-1.5 p-4">
              {meetings.slice(0, 7).map((row) => (
                <Meter
                  key={row.meeting_type}
                  label={row.meeting_type}
                  pct={
                    meetingMax > 0 ? (Number(row.sessions) / meetingMax) * 100 : 0
                  }
                  tone="info"
                  value={num(Number(row.sessions))}
                  trailing={
                    <span className={cn(NUM, "shrink-0 text-[10px]", MUTED)}>
                      {row.users} {row.users === 1 ? "user" : "users"} ·{" "}
                      {row.avg_minutes}m avg
                    </span>
                  }
                />
              ))}
            </div>
          )}
        </Deck>

        {/* ── Row E · the accounts behind the numbers ───────────────────── */}
        <Deck className="col-span-12 overflow-hidden lg:col-span-8">
          <DeckHeader
            label={`Heaviest accounts · ${days}d`}
            tone="warn"
            title="Who is consuming the bill"
            note="Margin uses the tier's USD list-price equivalent, not local-currency accounting revenue."
          />
          {topAccounts.length === 0 ? (
            <Blank icon={Users} title="No consumption in this window">
              Accounts rank here by provider spend, so one burning more than its
              plan is visible before the invoice is.
            </Blank>
          ) : (
            <Grid
              minWidth={620}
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
                  <Cell className="max-w-[220px]">
                    <Link
                      href={`/admin/users/${account.user_id}`}
                      className="block truncate font-semibold text-ink hover:text-brand-300"
                    >
                      {account.full_name || account.email}
                    </Link>
                    <span className="block truncate text-[11px] text-ink-faint">
                      {account.email}
                    </span>
                  </Cell>
                  <Cell>
                    <Chip tone={account.plan_cents > 0 ? "brand" : "idle"}>
                      {account.plan_name}
                    </Chip>
                  </Cell>
                  <Cell align="right" className={NUM}>
                    {compact(Number(account.requests))}
                  </Cell>
                  <Cell align="right">
                    <span className="flex items-center justify-end gap-2">
                      <span className="hidden h-1 w-10 overflow-hidden rounded-full bg-white/[0.07] sm:block">
                        <span
                          className="block h-full rounded-full bg-danger"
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
                      "font-semibold",
                      Number(account.margin_usd) < 0 ? "text-danger" : "text-ok",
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

        <Deck className="col-span-12 lg:col-span-4">
          <DeckHeader label="Latest signups" title="Newest accounts" />
          {recent.length === 0 ? (
            <Blank icon={Users} title="No accounts yet">
              New signups land here with whether they verified, built a context
              profile, and got as far as a first request.
            </Blank>
          ) : (
            <ul className="divide-y divide-hairline-subtle">
              {recent.map((user) => (
                <li key={user.user_id}>
                  <Link
                    href={`/admin/users/${user.user_id}`}
                    className="flex items-center gap-2.5 px-4 py-2.5 transition-colors hover:bg-white/[0.02]"
                  >
                    <span
                      aria-hidden="true"
                      className={cn(
                        NUM,
                        "grid size-6 shrink-0 place-items-center rounded-md bg-white/[0.06] text-[10px] font-semibold text-ink-secondary",
                      )}
                    >
                      {(user.full_name || user.email || "?")
                        .charAt(0)
                        .toUpperCase()}
                    </span>
                    <span className="min-w-0 flex-1">
                      <span className="flex items-center gap-1.5">
                        <span className="truncate text-[12px] font-semibold text-ink">
                          {user.full_name || user.email.split("@")[0]}
                        </span>
                        {countryIdentity(user.country_code) ? (
                          <span className="shrink-0 text-[13px]" role="img" aria-label={countryIdentity(user.country_code)!.name} title={countryIdentity(user.country_code)!.name}>
                            {countryIdentity(user.country_code)!.flag}
                          </span>
                        ) : <span className="shrink-0 text-[10px] text-ink-faint" title="Country not captured" aria-label="Country not captured">—</span>}
                        {user.paid ? <Chip tone="brand">{user.plan_name}</Chip> : null}
                      </span>
                      <span className="mt-1 flex flex-wrap items-center gap-1.5">
                        <Chip className="px-2 text-[9px] normal-case tracking-normal" tone={normalizeChannel(user.signup_channel) === "unknown" ? "idle" : "brand"}>
                          {CHANNEL_LABELS[normalizeChannel(user.signup_channel)]}
                        </Chip>
                      </span>
                      <span className={cn(MICRO, MUTED, "mt-1 block normal-case tracking-[0.04em]")}>
                        {user.requests > 0
                          ? `${compact(user.requests)} requests · ${user.sessions} meetings`
                          : user.verified
                            ? "Verified, never activated"
                            : "Not verified"}
                      </span>
                    </span>
                    <span className={cn(NUM, "shrink-0 text-[10px] text-ink-faint")}>
                      {shortDate(user.created_at)}
                    </span>
                  </Link>
                </li>
              ))}
            </ul>
          )}
        </Deck>

        {/* ── Row F · geography and the one-off revenue MRR misses ──────── */}
        <Deck className="col-span-12 md:col-span-6">
          <DeckHeader
            label="Geography"
            title="Where accounts are"
          />
          {geo.length === 0 ? (
            <Blank icon={Globe2} title="No country data yet">
              Country is captured on the profile at signup and drives which
              currency an account is billed in.
            </Blank>
          ) : (
            <div className="space-y-1.5 p-4">
              {geo.slice(0, 6).map((row) => (
                <Meter
                  key={`${row.country_code}-${row.currency}`}
                  label={
                    <span className="flex items-center gap-1.5">
                      {countryIdentity(row.country_code) ? `${countryIdentity(row.country_code)!.flag} ${countryIdentity(row.country_code)!.name}` : "Not captured"}
                      <span className={cn(MICRO, MUTED)}>
                        {row.currency.toUpperCase()}
                      </span>
                    </span>
                  }
                  pct={geoMax > 0 ? (Number(row.users) / geoMax) * 100 : 0}
                  value={num(Number(row.users))}
                  trailing={
                    Number(row.paying) > 0 ? (
                      <span className={cn(NUM, "shrink-0 text-[10px] text-ok")}>
                        {row.paying} paying ·{" "}
                        {formatMoney(
                          Number(row.mrr_cents),
                        )}
                      </span>
                    ) : null
                  }
                />
              ))}
            </div>
          )}
        </Deck>

        <Deck className="col-span-12 md:col-span-6">
          <DeckHeader
            label={`Credit packs · ${days}d`}
            tone="ok"
            title="One-off revenue"
            note="Non-expiring credit purchases — real cash, deliberately outside MRR."
          />
          <div className="space-y-4 p-4">
            <div className="space-y-1">
              {revenueByCurrency.filter((row) => Number(row.pack_cents) > 0).length > 0 ? (
                revenueByCurrency
                  .filter((row) => Number(row.pack_cents) > 0)
                  .map((row) => (
                    <p key={row.currency} className="flex items-baseline gap-2">
                      <span className={cn(NUM, "text-[22px] font-semibold text-ink")}>
                        {formatMoney(Number(row.pack_cents))}
                      </span>
                      <Delta
                        value={Number(row.pack_cents)}
                        previous={Number(row.pack_prev_cents)}
                      />
                    </p>
                  ))
              ) : (
                <p className={cn(NUM, "text-[22px] font-semibold text-ink")}>$0</p>
              )}
            </div>
            <dl className="space-y-2 border-t border-hairline-subtle pt-3">
              <div className="flex items-baseline justify-between gap-2">
                <dt className={cn(MICRO, MUTED, "normal-case tracking-[0.04em]")}>
                  Orders in window
                </dt>
                <dd className={cn(NUM, "text-[13px] font-semibold text-ink")}>
                  {revenueByCurrency.reduce(
                    (sum, row) => sum + Number(row.pack_orders),
                    0,
                  )}
                </dd>
              </div>
              <div className="flex items-baseline justify-between gap-2">
                <dt className={cn(MICRO, MUTED, "normal-case tracking-[0.04em]")}>
                  Revenue per paying user
                </dt>
                <dd className={cn(NUM, "text-[13px] font-semibold text-ink")}>
                  {recurringRevenue.length === 1
                    ? formatMoney(
                        Math.round(
                          Number(recurringRevenue[0].recurring_mrr_cents) /
                            Math.max(Number(recurringRevenue[0].subscribers), 1),
                        ),
                      )
                    : "By currency above"}
                </dd>
              </div>
              <div className="flex items-baseline justify-between gap-2">
                <dt className={cn(MICRO, MUTED, "normal-case tracking-[0.04em]")}>
                  Revenue per account
                </dt>
                <dd className={cn(NUM, "text-[13px] font-semibold text-ink")}>
                  {recurringRevenue.length === 1
                    ? formatMoney(
                        Math.round(
                          Number(recurringRevenue[0].recurring_mrr_cents) /
                            Math.max(totals.users, 1),
                        ),
                      )
                    : "By currency above"}
                </dd>
              </div>
            </dl>
          </div>
        </Deck>

      </div>
    </div>
  );
}
