import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { Activity, Cpu, Mic, Zap } from "lucide-react";
import { DualTrend } from "@/components/console/charts";
import {
  Blank,
  Cell,
  Deck,
  DeckHeader,
  Grid,
  Meter,
  NUM,
  PageHead,
  Rail,
  RailCell,
  Row,
  type SignalTone,
  ago,
  compact,
  num,
  pct,
} from "@/components/console/kit";
import { getAccountSnapshot, packExpiryHint } from "@/lib/account";
import { createClient } from "@/lib/supabase/server";
import { requireSupabaseData } from "@/lib/supabase/result";
import { cn } from "@/lib/utils";

export const metadata: Metadata = {
  title: "Usage",
  robots: { index: false, follow: false },
};

const WINDOW_DAYS = 30;

type UsageLog = {
  id: string;
  request_type: string;
  credit_cost: number | null;
  duration_seconds: number | null;
  tokens_in: number | null;
  tokens_out: number | null;
  created_at: string | null;
};

/**
 * What each request lane did, in the customer's terms.
 *
 * Deliberately says nothing about which provider or model served the call.
 * Which engine answers is an implementation detail that changes as we tune
 * routing and fallbacks; surfacing it would turn an internal decision into an
 * apparent promise, and it is not information a customer can act on. The
 * mapping is many-to-one for exactly that reason — primary and fallback lanes
 * are the same capability from the outside.
 */
const CAPABILITY: Record<string, { label: string; tone: SignalTone }> = {
  gemini_stream: { label: "Live answers", tone: "idle" },
  openrouter_stream: { label: "Live answers", tone: "idle" },
  gemini_generate: { label: "Answers", tone: "idle" },
  openrouter_generate: { label: "Answers", tone: "idle" },
  // Deciding whether a spoken turn is a question worth answering.
  openrouter_decision: { label: "Question detection", tone: "idle" },
  deepgram_flux: { label: "Live transcription", tone: "idle" },
  deepgram_nova: { label: "Live transcription", tone: "idle" },
  soniox_stream: { label: "Live transcription", tone: "idle" },
  openai_stt: { label: "Transcription", tone: "idle" },
  openrouter_stt: { label: "Transcription", tone: "idle" },
  // gemini_* / openai_vision are retired routes kept for historical rows.
  openrouter_vision: { label: "Screen understanding", tone: "idle" },
  openai_vision: { label: "Screen understanding", tone: "idle" },
  gemini_vision: { label: "Screen understanding", tone: "idle" },
};

const OTHER = { label: "Other", tone: "idle" as SignalTone };

function capabilityOf(requestType: string) {
  return CAPABILITY[requestType] ?? OTHER;
}

/** Local calendar days, oldest first — one bucket per day so gaps stay visible. */
function buildDayBuckets(days: number) {
  const buckets = new Map<
    string,
    { credits: number; minutes: number; requests: number }
  >();
  const today = new Date();
  today.setHours(0, 0, 0, 0);

  for (let i = days - 1; i >= 0; i -= 1) {
    const day = new Date(today);
    day.setDate(today.getDate() - i);
    buckets.set(day.toISOString().slice(0, 10), {
      credits: 0,
      minutes: 0,
      requests: 0,
    });
  }
  return buckets;
}

function shortLabel(iso: string): string {
  return new Date(`${iso}T00:00:00`).toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
  });
}

export default async function UsagePage() {
  const snapshot = await getAccountSnapshot();
  if (!snapshot) redirect("/sign-in?next=/dashboard/usage");

  const { plan, usage, packCredits, credit } = snapshot;
  const creditLimit =
    plan?.credit_limit ?? 0;

  const since = new Date();
  since.setDate(since.getDate() - (WINDOW_DAYS - 1));
  since.setHours(0, 0, 0, 0);
  const until = new Date();

  const supabase = await createClient();
  const result = await supabase.rpc("get_my_usage_dashboard", {
    p_since: since.toISOString(), p_until: until.toISOString(),
  });
  const dashboard = requireSupabaseData(result, "load usage dashboard") as {
    groups: Array<{ day: string; request_type: string; requests: number; credits: number;
      duration_seconds: number; tokens_out: number; last_at: string }>;
    latest: UsageLog[];
  };
  const logs = dashboard.latest;
  const buckets = buildDayBuckets(WINDOW_DAYS);
  const byCapability = new Map<
    string,
    { count: number; credits: number; tone: SignalTone; last: string | null }
  >();
  let requestCount = 0, windowCredits = 0, windowMinutes = 0, tokensOut = 0;
  for (const group of dashboard.groups) {
    requestCount += group.requests;
    windowCredits += group.credits;
    windowMinutes += group.duration_seconds / 60;
    tokensOut += group.tokens_out;
    const bucket = buckets.get(group.day);
    if (bucket) {
      bucket.credits += group.credits;
      bucket.minutes += group.duration_seconds / 60;
      bucket.requests += group.requests;
    }
    const capability = capabilityOf(group.request_type);
    const entry = byCapability.get(capability.label) ?? {
      count: 0, credits: 0, tone: capability.tone, last: null,
    };
    entry.count += group.requests;
    entry.credits += group.credits;
    if (!entry.last || group.last_at > entry.last) entry.last = group.last_at;
    byCapability.set(capability.label, entry);
  }

  const capabilities = [...byCapability.entries()].sort(
    (a, b) => b[1].credits - a[1].credits,
  );
  const capabilityMax = Math.max(
    ...capabilities.map(([, stats]) => stats.credits),
    0,
  );

  const trend = [...buckets].map(([iso, value]) => ({
    day: shortLabel(iso),
    primary: Math.round(value.credits * 10) / 10,
    secondary: Math.round(value.minutes * 10) / 10,
  }));

  const activeDays = [...buckets.values()].filter((b) => b.requests > 0).length;

  const periodUsed = usage?.total_credits ?? 0;
  const periodShare = creditLimit > 0 ? (periodUsed / creditLimit) * 100 : 0;

  return (
    <div className="mf-stagger space-y-3">
      <PageHead
        eyebrow={`Last ${WINDOW_DAYS} days`}
        title="Usage"
        description="Real-time breakdown of AI requests and transcription minutes charged to your account."
      />

      <Rail>
        <RailCell
          label={`Credits spent · ${WINDOW_DAYS}d`}
          value={num(windowCredits, 1)}
          sub={`${compact(requestCount)} requests recorded`}
          tip="Credits follow provider cost across transcription, answers, screen understanding, and retries."
        />
        <RailCell
          label="This billing period"
          value={num(Math.round(periodUsed))}
          unit={creditLimit > 0 ? `of ${compact(creditLimit)}` : undefined}
          tone={
            periodShare >= 95
              ? "danger"
              : periodShare >= 80
                ? "warn"
                : undefined
          }
          sub={
            creditLimit > 0
              ? `${pct(periodShare)} allowance used`
              : "Unmetered plan"
          }
        />
        <RailCell
          label="Transcribed"
          value={num(windowMinutes, 1)}
          unit="min"
          sub="Direct audio lanes"
          tip="Real audio duration. Assistant processing time is not counted here."
        />
        <RailCell
          label="Add-on balance"
          value={num(packCredits, Number.isInteger(packCredits) ? 0 : 1)}
          sub={packExpiryHint(credit, packCredits)}
        />

        <RailCell
          label="Requests"
          value={compact(requestCount)}
          sub={
            activeDays
              ? `Avg ${num(requestCount / activeDays, 1)} / active day`
              : "No activity in window"
          }
        />
        <RailCell
          label="Active days"
          value={num(activeDays)}
          unit={`of ${WINDOW_DAYS}`}
          sub={
            logs[0]
              ? `Last active ${ago(logs[0].created_at)}`
              : "No sessions yet"
          }
        />
        <RailCell
          label="Words generated"
          value={compact(Math.round(tokensOut * 0.75))}
          sub="~output words drafted"
          tip="Estimate from the total volume of answers generated."
        />
        <RailCell
          label="Capabilities used"
          value={num(capabilities.length)}
          sub={capabilities[0]?.[0] ?? "None yet"}
        />
      </Rail>

      <div className="grid grid-cols-12 gap-3">
        <Deck className="col-span-12 overflow-hidden lg:col-span-8">
          <DeckHeader
            tone="brand"
            title="Credits & transcription per day"
            note="Daily volume trend of AI credit spend and audio minutes."
          />
          <div className="p-3 sm:p-4">
            <DualTrend
              data={trend}
              primaryLabel="Credits"
              secondaryLabel="Transcribed minutes"
              formatPrimary={(value) => `${num(value, 1)} credits`}
              formatSecondary={(value) => `${num(value, 1)} min`}
            />
          </div>
        </Deck>

        <Deck className="col-span-12 lg:col-span-4">
          <DeckHeader
            title="This billing period"
            note="Monthly allowance and credit balance breakdown."
          />
          <div className="space-y-3 p-3.5 sm:p-4">
            <Meter
              label="Monthly credits"
              pct={Math.min(periodShare, 100)}
              tone={
                periodShare >= 95
                  ? "danger"
                  : periodShare >= 80
                    ? "warn"
                    : "brand"
              }
              value={
                creditLimit > 0
                  ? `${Math.round(periodUsed)} / ${compact(creditLimit)}`
                  : num(Math.round(periodUsed))
              }
              trailing={
                creditLimit > 0 ? (
                  <span className="font-sans text-[11px] font-semibold text-brand-300">
                    ({pct(periodShare)})
                  </span>
                ) : null
              }
            />
            <dl className="space-y-2.5 border-t border-hairline-subtle pt-3 text-[12.5px]">
              <div className="flex items-center justify-between gap-2">
                <dt className="font-medium text-ink-secondary">Pack balance</dt>
                <dd className={cn(NUM, "text-[13px] font-semibold text-ink")}>
                  {num(packCredits, Number.isInteger(packCredits) ? 0 : 1)}
                </dd>
              </div>
              <div className="flex items-center justify-between gap-2">
                <dt className="font-medium text-ink-secondary">
                  Requests this period
                </dt>
                <dd className={cn(NUM, "text-[13px] font-semibold text-ink")}>
                  {num(usage?.total_requests ?? 0)}
                </dd>
              </div>
              <div className="flex items-center justify-between gap-2">
                <dt className="font-medium text-ink-secondary">Current plan</dt>
                <dd className="text-[13px] font-semibold text-ink">
                  {plan?.name ?? "Free"}
                </dd>
              </div>
            </dl>
          </div>
        </Deck>

        <Deck className="col-span-12 overflow-hidden lg:col-span-7">
          <DeckHeader
            tone="ok"
            title="Where your credits went"
            note="What each part of the assistant cost you over this window."
          >
            <span className={cn(NUM, "text-[12px] font-semibold text-ink")}>
              {num(windowCredits, 1)}
            </span>
          </DeckHeader>
          {capabilities.length === 0 ? (
            <Blank icon={Activity} title="No requests in this window">
              Once you run a session in the desktop app, every request shows up
              here within seconds.
            </Blank>
          ) : (
            <>
              {/* Mobile card list: clean, high-density, no horizontal scroll required */}
              <div className="divide-y divide-hairline-subtle sm:hidden">
                {capabilities.map(([label, stats]) => {
                  const share =
                    windowCredits > 0 ? (stats.credits / windowCredits) * 100 : 0;
                  return (
                    <div key={label} className="space-y-1.5 p-3.5">
                      <div className="flex items-center justify-between gap-2">
                        <span className="flex items-center gap-2 text-[13px] font-semibold text-ink">
                          <span
                            aria-hidden="true"
                            className={cn(
                              "size-2 shrink-0 rounded-full",
                              stats.tone === "brand"
                                ? "bg-brand-400"
                                : stats.tone === "ok"
                                  ? "bg-ok"
                                  : stats.tone === "info"
                                    ? "bg-info"
                                    : stats.tone === "warn"
                                      ? "bg-warn"
                                      : "bg-ink-faint",
                            )}
                          />
                          {label}
                        </span>
                        <div className="flex items-baseline gap-1.5">
                          <span className={cn(NUM, "text-[13px] font-bold text-ink")}>
                            {num(stats.credits, 1)} cr
                          </span>
                          <span className={cn(NUM, "text-[11px] font-medium text-ink-tertiary")}>
                            ({share.toFixed(0)}%)
                          </span>
                        </div>
                      </div>

                      <div className="relative h-1 w-full overflow-hidden rounded-full bg-white/[0.07]">
                        <div
                          className="mf-grow h-full rounded-full bg-brand-400/80"
                          style={{
                            width: `${
                              capabilityMax > 0
                                ? (stats.credits / capabilityMax) * 100
                                : 0
                            }%`,
                          }}
                        />
                      </div>

                      <div className="flex items-center justify-between text-[11px] text-ink-tertiary">
                        <span>{compact(stats.count)} requests</span>
                        <span>Last: {ago(stats.last)}</span>
                      </div>
                    </div>
                  );
                })}
              </div>

              {/* Desktop table */}
              <div className="hidden sm:block">
                <Grid
                  minWidth={520}
                  columns={[
                    { key: "capability", label: "Capability" },
                    { key: "requests", label: "Requests", align: "right" },
                    { key: "credits", label: "Credits", align: "right" },
                    { key: "share", label: "Share", align: "right" },
                    { key: "last", label: "Last used", align: "right" },
                  ]}
                >
                  {capabilities.map(([label, stats]) => {
                    const share =
                      windowCredits > 0 ? (stats.credits / windowCredits) * 100 : 0;
                    return (
                      <Row key={label} className="mf-row-nudge">
                        <Cell className="font-semibold text-ink">
                          <span className="flex items-center gap-2">
                            <span
                              aria-hidden="true"
                              className={cn(
                                "size-1.5 shrink-0 rounded-full",
                                stats.tone === "brand"
                                  ? "bg-brand-400"
                                  : stats.tone === "ok"
                                    ? "bg-ok"
                                    : stats.tone === "info"
                                      ? "bg-info"
                                      : stats.tone === "warn"
                                        ? "bg-warn"
                                        : "bg-ink-faint",
                              )}
                            />
                            {label}
                          </span>
                        </Cell>
                        <Cell align="right" className={NUM}>
                          {compact(stats.count)}
                        </Cell>
                        <Cell align="right" className={cn(NUM, "text-ink")}>
                          {num(stats.credits, 1)}
                        </Cell>
                        <Cell align="right">
                          <span className="flex items-center justify-end gap-2">
                            <span className="hidden h-1 w-14 overflow-hidden rounded-full bg-white/[0.07] sm:block">
                              <span
                                className="mf-grow block h-full rounded-full bg-white/40"
                                style={{
                                  width: `${
                                    capabilityMax > 0
                                      ? (stats.credits / capabilityMax) * 100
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
                        <Cell
                          align="right"
                          className={cn(NUM, "text-ink-secondary")}
                        >
                          {ago(stats.last)}
                        </Cell>
                      </Row>
                    );
                  })}
                </Grid>
              </div>
            </>
          )}
        </Deck>

        <Deck className="col-span-12 overflow-hidden lg:col-span-5">
          <DeckHeader
            tone="info"
            title="Latest requests"
            note="The last twelve calls charged to your account."
          />
          {logs.length === 0 ? (
            <Blank icon={Mic} title="Nothing recorded yet">
              Individual requests appear here as soon as you use the assistant.
            </Blank>
          ) : (
            <ul className="mf-stagger-tight divide-y divide-hairline-subtle">
              {logs.slice(0, 12).map((log, index) => {
                const capability = capabilityOf(log.request_type);
                return (
                  <li
                    key={`${log.created_at}-${index}`}
                    className="mf-row-nudge flex items-center justify-between gap-3 px-3.5 py-2 hover:bg-white/[0.02] sm:px-4"
                  >
                    <span className="flex min-w-0 items-center gap-2">
                      <span
                        aria-hidden="true"
                        className={cn(
                          "size-1.5 shrink-0 rounded-full",
                          capability.tone === "brand"
                            ? "bg-brand-400"
                            : capability.tone === "ok"
                              ? "bg-ok"
                              : capability.tone === "info"
                                ? "bg-info"
                                : capability.tone === "warn"
                                  ? "bg-warn"
                                  : "bg-ink-faint",
                        )}
                      />
                      <span className="truncate text-[12.5px] font-medium text-ink">
                        {capability.label}
                      </span>
                    </span>
                    <span className="flex shrink-0 items-center gap-3">
                      <span
                        className={cn(
                          NUM,
                          "text-[11.5px] font-medium text-ink-secondary",
                        )}
                      >
                        {num(log.credit_cost ?? 0, 1)} cr
                      </span>
                      <span
                        className={cn(NUM, "text-[10.5px] text-ink-tertiary")}
                      >
                        {ago(log.created_at)}
                      </span>
                    </span>
                  </li>
                );
              })}
            </ul>
          )}
        </Deck>
      </div>

      <Deck className="flex flex-wrap items-center justify-between gap-3 p-3.5 sm:px-4 sm:py-3">
        <div className="flex items-center gap-2.5">
          <Zap aria-hidden="true" className="size-4 shrink-0 text-brand-400" />
          <p className="text-[12px] leading-relaxed text-ink-secondary">
            Credits reflect exact audio duration and answer length with zero
            upfront rounding.
          </p>
        </div>
        <span className="inline-flex items-center gap-1.5 rounded-md border border-white/[0.08] bg-white/[0.03] px-2.5 py-1 font-sans text-[11px] font-semibold text-ink-secondary">
          <Cpu aria-hidden="true" className="size-3 text-brand-300" />
          Window: {WINDOW_DAYS}d
        </span>
      </Deck>
    </div>
  );
}
