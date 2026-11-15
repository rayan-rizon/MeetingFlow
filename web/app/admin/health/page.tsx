import type { Metadata } from "next";
import { Suspense } from "react";
import {
  Activity,
  AudioWaveform,
  Cpu,
  HeartPulse,
  Wallet,
  Radio,
} from "lucide-react";
import { MONO_SHADES, StackStrip } from "@/components/console/charts";
import {
  AttentionRow,
  Blank,
  Cell,
  Chip,
  Deck,
  DeckHeader,
  Grid,
  MUTED,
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
  num,
  pct,
} from "@/components/console/kit";
import {
  getAIUsageBreakdown,
  getFluxLaneHealth,
  getOverviewV2,
  getProviderBalances,
  getProviderIncidents,
  getRateLimitPressure,
  getRequestMix,
  getSttLeaseSummary,
  getSystemHealth,
  parseWindow,
  withAdmin,
} from "@/lib/admin";
import { cn } from "@/lib/utils";

export const metadata: Metadata = { title: "Telemetry" };
export const dynamic = "force-dynamic";

const COMPONENT: Record<string, { label: string; blurb: string }> = {
  database: {
    label: "Database & auth",
    blurb: "Supabase Postgres, RLS and session issuance",
  },
  "ai-proxy": {
    label: "AI answers",
    blurb: "The suggestion lane users actually wait on",
  },
  // The `nova-stt` id is pinned by a CHECK constraint and every historical
  // health row; only the label follows the model (now MAI-Transcribe 2).
  "nova-stt": {
    label: "Batch fallback STT",
    blurb: "Batch transcription when a live lane is unavailable",
  },
  // One component, one row per provider behind it (Deepgram, Soniox, AssemblyAI).
  "flux-relay": {
    label: "Live STT relay",
    blurb: "Metered streaming transcription — Deepgram Flux/Nova-3, Soniox and AssemblyAI",
  },
  vision: { label: "Screenshot vision", blurb: "Screen understanding calls" },
  "stripe-webhook": {
    label: "Billing webhook",
    blurb: "Subscription and credit-pack fulfilment",
  },
  "lifecycle-email-worker": {
    label: "Lifecycle emails",
    blurb: "Onboarding, billing and win-back emails",
  },
};

/** Lanes are categories, not states: told apart by grey steps, not signal colours. */
const LANE_LABEL: Record<string, string> = {
  transcription: "Batch transcription",
  streaming: "Live transcription",
  generation: "Answers",
};

const VENDOR: Record<string, string> = {
  soniox: "Soniox",
  deepgram: "Deepgram",
  assemblyai: "AssemblyAI",
  openrouter: "OpenRouter",
  openai: "OpenAI",
};

function statusTone(status: string): SignalTone {
  if (status === "ok") return "ok";
  if (status === "idle" || status === "stale") return "idle";
  // Out of credit or a rejected key: stays down until a request succeeds.
  if (status === "down") return "danger";
  return "warn";
}

async function ProviderAccounts() {
  const accounts = await getProviderBalances();
  const fundingAlerts = accounts.filter(
    (row) =>
      row.state === "empty" ||
      row.state === "low" ||
      row.state === "setup_required",
  );

  return (
    <Deck
      className={
        fundingAlerts.some((row) => row.state === "empty")
          ? "border-danger/40"
          : fundingAlerts.length > 0
            ? "border-warn/25"
            : undefined
      }
    >
      <DeckHeader
        label="Provider accounts"
        tone={
          fundingAlerts.some((row) => row.state === "empty")
            ? "danger"
            : fundingAlerts.length > 0
              ? "warn"
              : "ok"
        }
        title="What is left to spend"
        note="Read live from each provider, not from our own usage figures."
        tip="Every other number on this page is derived from traffic that already happened, so it can only say what has been spent. This is the remaining balance at the provider — the one figure that lets a top-up happen before an outage instead of after one."
      />
      {accounts.length === 0 ? (
        <Blank icon={Wallet} title="Balances unavailable">
          The provider-balances function did not answer. Deploy it, or check
          that the provider keys are set in the function secrets.
        </Blank>
      ) : (
        <ul className="space-y-1 p-1.5">
          {accounts.map((row) => {
            const tone: SignalTone =
              row.state === "empty"
                ? "danger"
                : row.state === "low" || row.state === "setup_required"
                  ? "warn"
                  : row.state === "ok"
                    ? "ok"
                    : "idle";
            // One line only: the action when something needs doing, otherwise
            // the first fact. The full text stays in the tooltip.
            const facts = row.detail
              .split(/(?<=\.)\s+/)
              .map((fact) => fact.trim())
              .filter(Boolean);
            const headline =
              tone === "warn" || tone === "danger"
                ? (facts.find((f) => /top up|out of|add |rejected|failed|replace/i.test(f)) ?? facts[0])
                : facts[0];
            return (
              <li
                key={row.provider}
                title={row.detail}
                className={cn(
                  "flex items-center gap-3 rounded-xl px-3 py-2.5",
                  tone === "danger"
                    ? "bg-danger/[0.08]"
                    : tone === "warn"
                      ? "bg-warn/[0.08]"
                      : "bg-white/[0.025]",
                )}
              >
                <span
                  aria-hidden="true"
                  className={cn(
                    "size-2 shrink-0 rounded-full",
                    tone === "danger"
                      ? "bg-danger"
                      : tone === "warn"
                        ? "bg-warn"
                        : tone === "ok"
                          ? "bg-ok"
                          : "bg-ink-faint",
                  )}
                />
                <div className="min-w-0 flex-1">
                  <p className="truncate text-[13px] font-semibold leading-tight text-ink">
                    {row.provider}
                  </p>
                  {headline ? (
                    <p className="mt-0.5 truncate text-[11.5px] leading-tight text-ink-tertiary">
                      {headline}
                    </p>
                  ) : null}
                </div>
                <span
                  className={cn(
                    NUM,
                    "shrink-0 text-[15px] font-bold",
                    tone === "danger"
                      ? "text-danger"
                      : tone === "warn"
                        ? "text-warn"
                        : "text-ink",
                  )}
                >
                  {row.remaining === null ? "—" : cost(row.remaining)}
                </span>
                <span className="hidden w-24 shrink-0 justify-end sm:flex">
                  <Chip tone={tone}>
                    {row.state === "unavailable"
                      ? "no balance"
                      : row.state === "setup_required"
                        ? "setup"
                        : row.state}
                  </Chip>
                </span>
              </li>
            );
          })}
        </ul>
      )}
    </Deck>
  );
}

function ProviderAccountsPending() {
  return (
    <Deck aria-busy="true">
      <DeckHeader
        label="Provider accounts"
        title="What is left to spend"
        note="Reading balances from each provider…"
      />
      <div className="space-y-2.5 p-4">
        {[0, 1, 2].map((i) => (
          <div
            key={i}
            className="h-4 animate-pulse rounded bg-white/[0.04] motion-reduce:animate-none"
          />
        ))}
      </div>
    </Deck>
  );
}

export default async function AdminHealthPage({
  searchParams,
}: {
  searchParams: Promise<{ days?: string }>;
}) {
  const days = parseWindow((await searchParams).days);

  const [, [health, models, mix, flux, overview, incidents, pressure, leaseSummary]] =
    await withAdmin(() =>
      Promise.all([
        getSystemHealth(),
        getAIUsageBreakdown(days),
        getRequestMix(days),
        getFluxLaneHealth(days),
        getOverviewV2(days),
        getProviderIncidents(24),
        getRateLimitPressure(10),
        getSttLeaseSummary(days),
      ]),
    );

  // A provider account with no money left is the one failure that stops the
  // whole product and never clears itself. It gets its own banner above
  // everything else rather than being averaged into a success rate.
  const blocking = incidents.filter((row) => row.severity === "critical");
  const elevated = incidents.filter((row) => row.severity === "high");

  const totalCost = models.reduce(
    (sum, row) => sum + Number(row.estimated_cost_usd),
    0,
  );
  const credits = models.reduce((sum, row) => sum + Number(row.credits), 0);
  const requests = models.reduce((sum, row) => sum + Number(row.requests), 0);
  const audio = models.reduce((sum, row) => sum + Number(row.audio_minutes), 0);
  const tokens = models.reduce(
    (sum, row) => sum + Number(row.tokens_in) + Number(row.tokens_out),
    0,
  );

  // Provider health is event-driven, not polled. No calls/webhooks in the
  // window are useful activity context, but never an outage on their own.
  const degraded = health.filter(
    (row) => row.status === "degraded" || row.status === "down",
  );
  const down = health.filter((row) => row.status === "down");
  const idle = health.filter(
    (row) => row.status === "idle" || row.status === "stale",
  );
  const active = health.length - idle.length;
  const isMinor = (row: (typeof models)[number]) =>
    totalCost > 0 && (Number(row.estimated_cost_usd) / totalCost) * 100 < 1;
  const modelsShown = models.filter((row) => !isMinor(row));
  const modelsFolded = models.filter(isMinor);
  const modelMax = Math.max(
    ...models.map((row) => Number(row.estimated_cost_usd)),
    0,
  );

  const laneTotals = mix.reduce<Record<string, number>>((acc, row) => {
    acc[row.lane] = (acc[row.lane] ?? 0) + Number(row.cost_usd);
    return acc;
  }, {});
  const laneSegments = (["transcription", "streaming", "generation"] as const)
    .filter((lane) => (laneTotals[lane] ?? 0) > 0)
    .sort((a, b) => laneTotals[b] - laneTotals[a])
    .map((lane) => ({
      key: lane,
      label: LANE_LABEL[lane],
      value: laneTotals[lane],
      tone: "idle" as SignalTone,
    }));
  const laneShade = (lane: string) =>
    MONO_SHADES[Math.max(laneSegments.findIndex((segment) => segment.key === lane), 0)];

  const stranded = flux.reduce((sum, row) => sum + Number(row.stranded), 0);

  // Live transcription is the `streaming` lane. Both minutes and cost come from
  // the same usage log, so this reconciles with the cost table below.
  const liveRows = mix.filter((row) => row.lane === "streaming");
  const liveCost = liveRows.reduce((sum, row) => sum + Number(row.cost_usd), 0);
  const liveMinutes = liveRows.reduce(
    (sum, row) => sum + Number(row.audio_minutes ?? 0),
    0,
  );
  const liveReporting = health.filter(
    (row) =>
      row.component === "flux-relay" &&
      row.status !== "idle" &&
      row.status !== "stale",
  );
  const worstLive = liveReporting.reduce<(typeof health)[number] | null>(
    (worst, row) =>
      !worst || Number(row.success_rate) < Number(worst.success_rate)
        ? row
        : worst,
    null,
  );
  const reserved = flux.reduce(
    (sum, row) => sum + Number(row.reserved_credits),
    0,
  );
  const billed = flux.reduce((sum, row) => sum + Number(row.billed_credits), 0);
  const overallDrift =
    reserved > 0 ? ((reserved - billed) / reserved) * 100 : null;

  return (
    <div className="space-y-4">
      <PageHead
        title="Telemetry"
        description="Availability, latency, model consumption and estimated provider COGS. Nothing is polled — every figure comes from traffic that already happened."
      >
        <WindowPicker days={days} basePath="/admin/health" />
      </PageHead>

      <Rail>
        <RailCell
          label={`Provider COGS · ${days}d`}
          value={cost(totalCost)}
          sub={`${cost(overview.economics.cogs_monthly_usd)} projected per month`}
          tip="Estimated from measured tokens and audio seconds at provider list prices. Excludes tax, exchange movement and fixed infrastructure."
        />
        <RailCell
          label="Credits billed"
          value={compact(Math.round(credits))}
          tone={
            overview.economics.credit_burn_ratio !== null &&
            overview.economics.credit_burn_ratio < 1
              ? "danger"
              : undefined
          }
          sub={
            overview.economics.credit_burn_ratio === null
              ? "no cost recorded yet"
              : `${overview.economics.credit_burn_ratio.toFixed(2)}× cover over provider cost`
          }
          tip="Credits charged to users across the window. One credit is a buffered $0.001 of cost; the cover ratio is what those credits are worth against the actual bill."
        />
        <RailCell
          label="AI requests"
          value={compact(requests)}
          sub={`${compact(tokens)} tokens moved`}
          tip="Every billable call in the window, across all lanes."
        />
        <RailCell
          label="Audio processed"
          value={num(audio, 1)}
          unit="min"
          sub="Live + batch transcription lanes"
          tip="Audio seconds actually transcribed. Model latency is excluded — only real audio duration counts here."
        />
        <RailCell
          label="Answer p95"
          value={
            overview.activity.p95_latency_ms
              ? (overview.activity.p95_latency_ms / 1000).toFixed(2)
              : "—"
          }
          unit={overview.activity.p95_latency_ms ? "s" : undefined}
          tone={
            overview.activity.p95_latency_ms &&
            overview.activity.p95_latency_ms > 4000
              ? "warn"
              : undefined
          }
          sub="95th percentile, generate + stream lanes"
          tip="Whole-call duration for the slowest one in twenty answer calls — not time to first token. Transcription lanes are excluded because their duration is audio length."
        />
        <RailCell
          label="Lanes reporting"
          value={`${active}/${health.length}`}
          tone={down.length ? "danger" : degraded.length ? "warn" : "ok"}
          sub={
            down.length
              ? `${down.length} down — provider account failing`
              : degraded.length
                ? `${degraded.length} degraded`
                : idle.length
                  ? `${idle.length} idle — no traffic`
                  : "all reporting healthy"
          }
          tip="One lane per component and provider — `ai-proxy` answers now run on OpenRouter only; history from the retired Google lane stays listed separately, because averaging lanes hides an outage behind the healthy one. A lane is degraded below 95% success over 24 hours. Idle means no event-driven traffic arrived in that window; it is not a failed health check."
        />
        <RailCell
          label="Live STT leases"
          value={num(flux.reduce((sum, row) => sum + Number(row.leases), 0))}
          tone={stranded > 0 ? "danger" : undefined}
          sub={
            stranded > 0
              ? `${stranded} timed out or stuck`
              : "all settled"
          }
          tip="Streaming transcription reserves credits up front and settles on close. A lease the app never closed times out and is charged its full reservation."
        />
        <RailCell
          label="Reservation drift"
          value={pct(overallDrift, 1)}
          tone={
            overallDrift !== null && overallDrift > 40
              ? "warn"
              : overallDrift !== null && overallDrift < 0
                ? "danger"
                : undefined
          }
          sub={`${num(reserved, 1)} reserved · ${num(billed, 1)} billed`}
          tip="How much of the credit reserved up front was never used. High drift means we over-reserve and lock up balance users could be spending; negative means we under-reserve and risk overruns."
        />
      </Rail>

      {blocking.length > 0 ? (
        <Deck className="border-danger/40">
          <DeckHeader
            label="Act now"
            tone="danger"
            title={
              blocking.some(
                (row) => row.error_code === "PROVIDER_OUT_OF_CREDIT",
              )
                ? "A provider account is out of credit"
                : blocking.some(
                      (row) => row.error_code === "PROVIDER_AUTH_FAILED",
                    )
                  ? "A provider is rejecting our credentials"
                  : "A provider is refusing our traffic"
            }
            className="border-danger/20"
          />
          <div className="space-y-0.5 p-2">
            {blocking.map((row) => (
              <AttentionRow
                key={`${row.component}-${row.error_code}-${row.model}`}
                tone="danger"
                label={`${row.provider} · ${row.model}`}
                detail={`${row.headline} — ${num(Number(row.events))} of ${num(
                  Number(row.total_calls),
                )} calls failed (${Number(row.failure_share).toFixed(0)}%) in 24h, most recent ${ago(
                  row.last_seen,
                )}`}
                href="/admin/health"
              />
            ))}
          </div>
          <p className="border-t border-danger/15 px-4 py-2.5 text-[12.5px] leading-relaxed text-ink-secondary">
            Users are seeing failed answers right now. Every affected request is
            refunded automatically, so nobody is being charged for it — but the
            feature stays broken until the provider account is fixed: topped up,
            re-keyed, or moved off a quota it has outgrown. A provider rejecting
            everything we send reaches this banner however it phrases the
            refusal, because what makes it an outage is the share of our traffic
            it is eating, not the code it returns.
          </p>
        </Deck>
      ) : null}

      {elevated.length > 0 ? (
        <Deck className="border-warn/25">
          <DeckHeader
            label="Investigate"
            tone="warn"
            title={`${elevated.length} provider issue${elevated.length === 1 ? "" : "s"} in the last 24 hours`}
            className="border-warn/15"
          />
          <div className="space-y-0.5 p-2">
            {elevated.map((row) => (
              <AttentionRow
                key={`${row.component}-${row.error_code}-${row.model}`}
                tone="warn"
                label={`${row.provider} · ${row.model}`}
                detail={`${row.headline} — ${num(Number(row.events))} of ${num(
                  Number(row.total_calls),
                )} calls (${Number(row.failure_share).toFixed(0)}%) in 24h, last ${ago(row.last_seen)}`}
                href="/admin/health"
              />
            ))}
          </div>
        </Deck>
      ) : null}

      {/* Read live from each provider's billing API, which is the slowest
          thing on this page. Streamed in so the rest never waits on it. */}
      <Suspense fallback={<ProviderAccountsPending />}>
        <ProviderAccounts />
      </Suspense>

      {pressure.length > 0 ? (
        <Deck>
          <DeckHeader
            label="Rate limiting"
            title={`${pressure.length} account${pressure.length === 1 ? "" : "s"} hit the request budget in the last 24 hours`}
          />
          <Grid
            minWidth={560}
            columns={[
              { key: "account", label: "Account" },
              { key: "plan", label: "Plan" },
              { key: "burst", label: "Burst", align: "right" },
              { key: "hourly", label: "Hourly", align: "right" },
              { key: "last", label: "Last hit", align: "right" },
            ]}
          >
            {pressure.map((row) => (
              <Row key={row.user_id}>
                <Cell>
                  <a
                    href={`/admin/users/${row.user_id}`}
                    className="text-ink hover:text-brand-300"
                  >
                    {row.email}
                  </a>
                </Cell>
                <Cell className={MUTED}>{row.plan_id}</Cell>
                <Cell align="right" className={NUM}>
                  {num(Number(row.burst_rejections))}
                </Cell>
                <Cell
                  align="right"
                  className={cn(
                    NUM,
                    Number(row.hourly_rejections) > 0 && "text-warn",
                  )}
                >
                  {num(Number(row.hourly_rejections))}
                </Cell>
                <Cell align="right" className={cn(NUM, MUTED)}>
                  {row.last_rejected_at ? ago(row.last_rejected_at) : "—"}
                </Cell>
              </Row>
            ))}
          </Grid>
          <p className="border-t border-hairline-subtle px-4 py-2.5 text-[12.5px] leading-relaxed text-ink-tertiary">
            Hourly rejections mean an account was cut off for a sustained period
            — either the plan caps are too tight for real use, or something is
            looping. Burst rejections alone are usually normal traffic peaks.
            Background suggestions are shed before live answers, so these
            counters do not mean anyone lost an answer they were waiting on. The
            totals are lifetime; only accounts rejected within the last 24 hours
            are listed. This limiter is per account and cannot see the fleet — a
            provider throttling us across all users appears above as an
            incident, not here.
          </p>
        </Deck>
      ) : null}

      {degraded.length > 0 ? (
        <Deck className="border-warn/25">
          <DeckHeader
            label="Attention"
            tone="warn"
            title={`${degraded.length} component${degraded.length === 1 ? "" : "s"} not fully healthy`}
            className="border-warn/15"
          />
          <div className="space-y-0.5 p-2">
            {degraded.map((row) => (
              <AttentionRow
                key={`${row.component}-${row.provider}`}
                tone="warn"
                label={`${COMPONENT[row.component]?.label ?? row.component} · ${row.provider}`}
                detail={`${Number(row.success_rate).toFixed(1)}% success over 24h${
                  row.last_error_code
                    ? `, last error ${row.last_error_code}`
                    : ""
                }`}
                href={`#component-${row.component}-${row.provider}`}
              />
            ))}
          </div>
        </Deck>
      ) : null}

      <div className="grid grid-cols-12 gap-4">
        {/* ── Components ────────────────────────────────────────────────── */}
        <Deck className="col-span-12 overflow-hidden">
          <DeckHeader
            label="Last 24 hours"
            tone={degraded.length ? "warn" : "ok"}
            title="Component availability"
          />
          <Grid
            minWidth={720}
            columns={[
              { key: "component", label: "Component" },
              { key: "provider", label: "Provider" },
              { key: "success", label: "24h success", align: "right" },
              { key: "p95", label: "p95", align: "right" },
              { key: "signal", label: "Last signal", align: "right" },
              { key: "status", label: "Status", align: "right" },
            ]}
          >
            {health.map((row, index) => {
              const rate = Number(row.success_rate);
              const meta = COMPONENT[row.component];
              // Several providers can sit under one component; say what the
              // component is once, then let the provider be the difference.
              const repeated = health[index - 1]?.component === row.component;
              const quiet = row.status === "idle" || row.status === "stale";
              return (
                <Row
                  key={`${row.component}-${row.provider}`}
                  id={`component-${row.component}-${row.provider}`}
                  className={quiet ? "opacity-60 hover:opacity-100" : undefined}
                >
                  <Cell>
                    <span className="flex items-center gap-2.5">
                      <HeartPulse
                        aria-hidden="true"
                        className={cn(
                          "size-3.5 shrink-0",
                          row.status === "ok"
                            ? "text-ok"
                            : row.status === "down"
                              ? "text-danger"
                              : row.status === "degraded"
                                ? "text-warn"
                                : "text-ink-faint",
                        )}
                      />
                      <span className="min-w-0">
                        <span className="block font-semibold text-ink">
                          {meta?.label ?? row.component}
                        </span>
                        {repeated ? null : (
                          <span className="block truncate text-[11px] text-ink-faint">
                            {meta?.blurb ?? row.component}
                          </span>
                        )}
                      </span>
                    </span>
                  </Cell>
                  <Cell>
                    <Chip>{row.provider}</Chip>
                  </Cell>
                  <Cell align="right">
                    {row.status === "idle" || row.status === "stale" ? (
                      <span className={cn(NUM, "text-ink-faint")}>no data</span>
                    ) : (
                      <span className="flex items-center justify-end gap-2">
                        <span className="hidden h-1 w-14 overflow-hidden rounded-full bg-white/[0.07] sm:block">
                          <span
                            className={cn(
                              "block h-full rounded-full",
                              rate >= 95 ? "bg-ok" : "bg-warn",
                            )}
                            style={{ width: `${Math.max(rate, 1)}%` }}
                          />
                        </span>
                        <span className={cn(NUM, "w-12 text-right text-ink")}>
                          {rate.toFixed(1)}%
                        </span>
                      </span>
                    )}
                  </Cell>
                  <Cell align="right" className={NUM}>
                    {row.p95_latency_ms === null
                      ? "—"
                      : `${row.p95_latency_ms} ms`}
                  </Cell>
                  <Cell align="right" className={cn(NUM, "text-ink-faint")}>
                    {row.last_checked_at ? ago(row.last_checked_at) : "never"}
                  </Cell>
                  <Cell align="right">
                    <span className="flex justify-end">
                      {row.last_error_code ? (
                        <Tip
                          content={`Last error code: ${row.last_error_code}`}
                        >
                          <Chip tone={statusTone(row.status)}>
                            {row.status}
                          </Chip>
                        </Tip>
                      ) : (
                        <Chip tone={statusTone(row.status)}>{row.status}</Chip>
                      )}
                    </span>
                  </Cell>
                </Row>
              );
            })}
          </Grid>
        </Deck>

        {/* ── Lanes ─────────────────────────────────────────────────────── */}
        <Deck className="col-span-12 lg:col-span-5">
          <DeckHeader
            label={`Cost by lane · ${days}d`}
            tone="danger"
            title="Which lane spends the money"
            note="Transcription bills per audio minute, answers per token."
            tip="Breakdown of AI infrastructure costs across transcription (STT), real-time streaming, and generation (LLM/answers)."
          />
          {mix.length === 0 ? (
            <Blank icon={Activity} title="No traffic in this window">
              Each lane appears here with its share of provider cost.
            </Blank>
          ) : (
            <div>
              {laneSegments.length > 1 ? (
                <div className="px-4 pt-4">
                  <StackStrip segments={laneSegments} monochrome />
                </div>
              ) : null}
              <div className="divide-y divide-hairline-subtle">
                {laneSegments.map((segment) => {
                  const rows = mix.filter((row) => row.lane === segment.key);
                  const grand = laneSegments.reduce((n, seg) => n + seg.value, 0);
                  return (
                    <section key={segment.key} className="px-4 py-4">
                      <header className="flex items-baseline justify-between gap-3">
                        <h3 className="flex items-center gap-2 text-[13px] font-semibold text-ink">
                          <span
                            aria-hidden="true"
                            className={cn("size-2 rounded-[3px]", laneShade(segment.key))}
                          />
                          {segment.label}
                        </h3>
                        <span className={cn(NUM, "text-[14px] font-bold text-ink")}>
                          {cost(segment.value)}
                          <span className="ml-1.5 text-[11.5px] font-medium text-ink-tertiary">
                            {grand > 0 ? Math.round((segment.value / grand) * 100) : 0}%
                          </span>
                        </span>
                      </header>
                      <ul className="mt-3.5 space-y-3.5">
                        {rows.map((row) => {
                          const [vendor, ...kind] = row.request_type.split("_");
                          return (
                            <li key={row.request_type}>
                              <div className="flex items-baseline justify-between gap-3">
                                <span className="min-w-0 truncate text-[12.5px] text-ink">
                                  <span className="font-semibold">{VENDOR[vendor] ?? vendor}</span>
                                  {kind.length ? (
                                    <span className="ml-1.5 text-ink-tertiary">{kind.join(" ")}</span>
                                  ) : null}
                                </span>
                                <span className={cn(NUM, "shrink-0 text-[12.5px] font-semibold text-ink")}>
                                  {cost(Number(row.cost_usd))}
                                </span>
                              </div>
                              <div className="mt-1.5 h-1.5 overflow-hidden rounded-full bg-white/[0.06]">
                                <div
                                  className={cn("h-full rounded-full", laneShade(row.lane))}
                                  style={{
                                    width: `${Math.max(
                                      segment.value > 0
                                        ? (Number(row.cost_usd) / segment.value) * 100
                                        : 0,
                                      2,
                                    )}%`,
                                  }}
                                />
                              </div>
                              <p className={cn(NUM, "mt-1.5 text-[11px] text-ink-tertiary")}>
                                {compact(row.requests)} calls ·{" "}
                                {row.audio_minutes
                                  ? `${num(Number(row.audio_minutes), 0)} min audio`
                                  : row.avg_latency_ms
                                    ? `${row.avg_latency_ms} ms avg`
                                    : "—"}
                              </p>
                            </li>
                          );
                        })}
                      </ul>
                    </section>
                  );
                })}
              </div>
            </div>
          )}
        </Deck>

        {/* ── Live STT leases ───────────────────────────────────────────────── */}
        <Deck className="col-span-12 overflow-hidden lg:col-span-7">
          <DeckHeader
            label={`Streaming leases · ${days}d`}
            tone={stranded > 0 ? "danger" : "info"}
            title="Live transcription"
            note="Credit is reserved when a lane opens and settled when it closes."
          />
          {flux.length === 0 ? (
            <Blank icon={Radio} title="No streaming sessions in this window">
              Lanes, drift and any stranded reservations appear here once live
              transcription is used.
            </Blank>
          ) : (
            <>
            {leaseSummary ? (
              <Rail className="rounded-none border-0 lg:grid-cols-3">
                <RailCell
                  label="Timed out"
                  value={num(leaseSummary.timed_out)}
                  tone={leaseSummary.stuck_open > 0 ? "danger" : leaseSummary.timed_out > 0 ? "warn" : undefined}
                  sub={
                    leaseSummary.timed_out > 0
                      ? `${num(Number(leaseSummary.timed_out_credits), 1)} credits charged in full`
                      : `of ${num(leaseSummary.leases)} leases`
                  }
                  tip="Lanes the app never closed at the end of a meeting. They are billed the full 120-second reservation even if the lane ran for less. The charge can never exceed one reservation per lane."
                />
                <RailCell
                  label="Reservation drift"
                  value={pct(leaseSummary.drift_pct === null ? null : Number(leaseSummary.drift_pct), 1)}
                  sub={`${num(Number(leaseSummary.reserved_credits), 0)} reserved · ${num(Number(leaseSummary.billed_credits), 0)} billed`}
                  tip="Share of reserved credit that was released unspent. A high value is safe, but a user with a small balance can be refused a session they could afford."
                />
                <RailCell
                  label="Peak open lanes"
                  value={num(leaseSummary.peak_open)}
                  sub={leaseSummary.peak_at ? `on ${new Date(leaseSummary.peak_at).toLocaleDateString("en-US", { month: "short", day: "numeric", timeZone: "UTC" })}` : "no sessions"}
                  tip="The most live lanes open at the same moment in this window. Compare it with each provider's concurrent-stream limit; those limits are not tracked here."
                />
                <RailCell
                  label="Cost per live minute"
                  value={liveMinutes > 0 ? cost(liveCost / liveMinutes) : "—"}
                  sub={`${num(liveMinutes, 0)} lane-minutes · ${cost(liveCost)}`}
                  tip="Provider cost of live transcription divided by lane-minutes (mic and speaker count separately). Same source as the cost table below."
                />
                <RailCell
                  label="Live STT success"
                  value={worstLive ? `${Number(worstLive.success_rate).toFixed(1)}%` : "—"}
                  tone={worstLive && Number(worstLive.success_rate) < 95 ? "warn" : undefined}
                  sub={worstLive ? `lowest lane · ${worstLive.provider} · 24h` : "no traffic in 24h"}
                  tip="Success rate of the weakest live transcription lane that had traffic in the last 24 hours."
                />
                <RailCell
                  label="Still open past deadline"
                  value={num(leaseSummary.stuck_open)}
                  tone={leaseSummary.stuck_open > 0 ? "danger" : undefined}
                  sub={leaseSummary.stuck_open > 0 ? "credit is held" : "none"}
                  tip="Leases still marked open after their deadline. The user's reserved credit stays held until they close."
                />
              </Rail>
            ) : null}
            <details open className="group border-t border-hairline-subtle">
              <summary className="flex cursor-pointer list-none items-center justify-between px-4 py-2.5 text-[12px] font-medium text-ink-tertiary transition-colors hover:text-ink [&::-webkit-details-marker]:hidden">
                Per-lane detail ({flux.length})
                <span aria-hidden="true" className="transition-transform duration-200 ease-out group-open:rotate-90">›</span>
              </summary>
            <Grid
              minWidth={620}
              columns={[
                { key: "lane", label: "Lane" },
                { key: "leases", label: "Leases", align: "right" },
                { key: "settled", label: "Settled", align: "right" },
                { key: "reserved", label: "Reserved", align: "right" },
                { key: "billed", label: "Billed", align: "right" },
                { key: "drift", label: "Drift", align: "right" },
                { key: "audio", label: "Audio", align: "right" },
              ]}
            >
              {flux.map((row) => {
                const drift =
                  row.drift_pct === null ? null : Number(row.drift_pct);
                return (
                  <Row key={`${row.lane}-${row.model}`}>
                    <Cell>
                      <span className="flex items-center gap-2">
                        <AudioWaveform
                          aria-hidden="true"
                          className="size-3.5 shrink-0 text-info"
                        />
                        <span className="min-w-0">
                          <span className="flex items-center gap-2 font-semibold text-ink">
                            {row.lane}
                            {row.stranded > 0 ? (
                              <Tip
                                content={`${row.stranded} lease${row.stranded === 1 ? "" : "s"} never closed at the end of the meeting — billed one full 120 s reservation.`}
                              >
                                <Chip tone="warn" className="whitespace-nowrap">
                                  {row.stranded} timed out
                                </Chip>
                              </Tip>
                            ) : null}
                          </span>
                          <span
                            className={cn(
                              NUM,
                              "block text-[10px] text-ink-faint",
                            )}
                          >
                            {row.model}
                          </span>
                        </span>
                      </span>
                    </Cell>
                    <Cell align="right" className={NUM}>
                      {row.leases}
                    </Cell>
                    <Cell align="right">
                      <span className="flex items-center justify-end gap-1.5">
                        <span className={NUM}>{row.finalized}</span>
                      </span>
                    </Cell>
                    <Cell align="right" className={NUM}>
                      {num(Number(row.reserved_credits), 1)}
                    </Cell>
                    <Cell align="right" className={cn(NUM, "text-ink")}>
                      {num(Number(row.billed_credits), 1)}
                    </Cell>
                    <Cell
                      align="right"
                      className={cn(
                        NUM,
                        "font-semibold",
                        drift === null
                          ? MUTED
                          : drift > 40
                            ? "text-warn"
                            : drift < 0
                              ? "text-danger"
                              : "text-ok",
                      )}
                    >
                      {pct(drift, 1)}
                    </Cell>
                    <Cell align="right" className={cn(NUM, "text-ink-faint")}>
                      {num(Number(row.billed_minutes), 1)}m
                    </Cell>
                  </Row>
                );
              })}
            </Grid>
            </details>
            </>
          )}
        </Deck>

        {/* ── Models ────────────────────────────────────────────────────── */}
        <Deck className="col-span-12 overflow-hidden">
          <DeckHeader
            label={`Consumption by model · ${days}d`}
            tone="brand"
            title="Estimated COGS per model"
            note="Models in use today, at provider list prices. Unrated models fall back to credits billed."
          >
            <span className={cn(NUM, "text-[12px] font-semibold text-ink")}>
              {cost(totalCost)}
            </span>
          </DeckHeader>
          {models.length === 0 ? (
            <Blank icon={Cpu} title="No model traffic in this window">
              Every model the product calls is broken out here.
            </Blank>
          ) : (
            <Grid
              minWidth={760}
              columns={[
                { key: "model", label: "Model" },
                { key: "provider", label: "Provider" },
                { key: "requests", label: "Requests", align: "right" },
                { key: "tokens", label: "Tokens", align: "right" },
                { key: "audio", label: "Audio", align: "right" },
                { key: "credits", label: "Credits", align: "right" },
                { key: "cost", label: "Est. COGS", align: "right" },
                { key: "share", label: "Share", align: "right" },
              ]}
            >
              {modelsShown.map((row) => {
                const share =
                  totalCost > 0
                    ? (Number(row.estimated_cost_usd) / totalCost) * 100
                    : 0;
                return (
                  <Row key={`${row.provider}-${row.model}`}>
                    <Cell className={cn(NUM, "font-semibold text-ink")}>
                      {row.model}
                    </Cell>
                    <Cell>
                      <Chip>{row.provider}</Chip>
                    </Cell>
                    <Cell align="right" className={NUM}>
                      {num(Number(row.requests))}
                    </Cell>
                    <Cell align="right" className={NUM}>
                      {compact(Number(row.tokens_in) + Number(row.tokens_out))}
                    </Cell>
                    <Cell align="right" className={NUM}>
                      {Number(row.audio_minutes) > 0
                        ? `${num(Number(row.audio_minutes), 1)}m`
                        : "—"}
                    </Cell>
                    <Cell align="right" className={NUM}>
                      {num(Number(row.credits), 1)}
                    </Cell>
                    <Cell align="right" className={cn(NUM, "text-ink")}>
                      {cost(Number(row.estimated_cost_usd))}
                    </Cell>
                    <Cell align="right">
                      <span className="flex items-center justify-end gap-2">
                        <span className="hidden h-1 w-14 overflow-hidden rounded-full bg-white/[0.07] sm:block">
                          <span
                            className="block h-full rounded-full bg-brand-400/70"
                            style={{
                              width: `${
                                modelMax > 0
                                  ? (Number(row.estimated_cost_usd) /
                                      modelMax) *
                                    100
                                  : 0
                              }%`,
                            }}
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
              {modelsFolded.length ? (
                <Row>
                  <Cell className="text-ink-tertiary">
                    + {modelsFolded.length} smaller models (under 1% each)
                  </Cell>
                  <Cell>{null}</Cell>
                  <Cell align="right" className={cn(NUM, "text-ink-tertiary")}>
                    {num(modelsFolded.reduce((n, r) => n + Number(r.requests), 0))}
                  </Cell>
                  <Cell>{null}</Cell>
                  <Cell>{null}</Cell>
                  <Cell align="right" className={cn(NUM, "text-ink-tertiary")}>
                    {num(modelsFolded.reduce((n, r) => n + Number(r.credits), 0), 1)}
                  </Cell>
                  <Cell align="right" className={cn(NUM, "text-ink-tertiary")}>
                    {cost(modelsFolded.reduce((n, r) => n + Number(r.estimated_cost_usd), 0))}
                  </Cell>
                  <Cell>{null}</Cell>
                </Row>
              ) : null}
            </Grid>
          )}
        </Deck>
      </div>
    </div>
  );
}
