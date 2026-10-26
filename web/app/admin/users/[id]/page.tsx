import { getSoftwareAdoption } from "@/lib/admin";
import { softwarePlatformName, softwareVersionName } from "@/lib/software-adoption";
import { CountryFlag } from "@/components/admin/country-flag";
import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { ArrowLeft, History, Receipt, Sparkles, Zap } from "lucide-react";
import { Lifespan, Spark, StackStrip } from "@/components/console/charts";
import {
  Blank,
  Cell,
  Chip,
  Deck,
  DeckHeader,
  Grid,
  MICRO,
  MUTED,
  Meter,
  NUM,
  Rail,
  RailCell,
  Row,
  type SignalTone,
  ago,
  compact,
  cost,
  money,
  num,
  pct,
} from "@/components/console/kit";
import { formatDate } from "@/lib/account";
import {
  getUserAccessState,
  getUserCreditPacks,
  getUserDetail,
  getUserEconomics,
  type UserCreditPack,
  getUserUsageBreakdown,
  requireAdmin,
  withAdmin,
} from "@/lib/admin";
import { formatMoney, type Currency } from "@/lib/plans";
import { createClient } from "@/lib/supabase/server";
import { requireSupabaseData } from "@/lib/supabase/result";
import { cn } from "@/lib/utils";
import { AccessControlForm, PlanOverrideForm, RoleForm } from "./user-controls";

export const metadata: Metadata = { title: "User" };
export const dynamic = "force-dynamic";

const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

type Subscription = {
  plan_id?: string;
  status?: string;
  current_period_start?: string;
  current_period_end?: string;
  cancel_at_period_end?: boolean;
  stripe_subscription_id?: string;
  stripe_customer_id?: string;
};

function statusTone(status: string | undefined): SignalTone {
  if (status === "past_due" || status === "unpaid") return "danger";
  if (status === "canceled" || status === "incomplete") return "warn";
  if (status === "trialing") return "info";
  if (!status) return "idle";
  return "ok";
}

/**
 * The one-sentence answer the page exists to give.
 *
 * Every other figure here is an input to "is this account worth keeping"; a
 * dossier that makes the reader assemble that conclusion themselves has done
 * only half the job. Each branch is a genuinely different situation, so none
 * of them share a template.
 */
function verdict(
  planCents: number,
  currency: Currency,
  cost30d: number,
  requests: number,
  activeDays: number,
): { tone: SignalTone; headline: string; detail: string } {
  if (requests === 0) {
    return {
      tone: "warn",
      headline: "Never activated",
      detail:
        "This account has not made a single billable request since it signed up.",
    };
  }

  if (planCents === 0) {
    return cost30d > 1
      ? {
          tone: "danger",
          headline: `${cost(cost30d)} a month, unpaid`,
          detail:
            "A free account consuming real provider spend. Worth a conversion nudge, or a limit.",
        }
      : {
          tone: "idle",
          headline: "Free, and cheap to serve",
          detail: `${cost(cost30d)} of provider cost over the last 30 days.`,
        };
  }

  if (currency !== "USD") {
    return {
      tone: "brand",
      headline: `${formatMoney(planCents)} a month`,
      detail: `${cost(cost30d)} of USD provider cost over 30 days. Margin is not inferred without an accounting exchange rate.`,
    };
  }

  const monthly = planCents / 100;
  if (cost30d <= 0) {
    return {
      tone: "ok",
      headline: `${money(planCents)} a month, no cost`,
      detail: `Paying but dormant — no requests in the last 30 days across ${activeDays} lifetime active days.`,
    };
  }

  const ratio = monthly / cost30d;
  if (ratio < 1) {
    return {
      tone: "danger",
      headline: `Costs ${(1 / ratio).toFixed(1)}× what it pays`,
      detail: `${money(planCents)} a month against ${cost(cost30d)} of provider spend. Underwater at this rate.`,
    };
  }
  if (ratio < 3) {
    return {
      tone: "warn",
      headline: `Returns ${ratio.toFixed(1)}× its cost`,
      detail: `${money(planCents)} a month against ${cost(cost30d)} of provider spend. Thin, but positive.`,
    };
  }
  return {
    tone: "ok",
    headline: `Returns ${ratio.toFixed(ratio >= 10 ? 0 : 1)}× its cost`,
    detail: `${money(planCents)} a month against ${cost(cost30d)} of provider spend over 30 days.`,
  };
}

const PACK_TONE: Record<UserCreditPack["status"], SignalTone> = {
  active: "ok",
  used: "idle",
  expired: "warn",
  refunded: "danger",
};

export default async function AdminUserDetailPage({
  params,
}: {
  params: Promise<{ id: string }>;
}) {
  const { id } = await params;
  if (!UUID_PATTERN.test(id)) {
    // Gate first, so a malformed link still sends a stranger to sign-in.
    await requireAdmin();
    notFound();
  }

  const supabase = await createClient();
  const [session, [detail, access, economics, creditUsage, plansResult, software, packs]] =
    await withAdmin(() => Promise.all([
      getUserDetail(id),
      getUserAccessState(id),
      getUserEconomics(id),
      getUserUsageBreakdown(id, 30),
      supabase
        .from("subscription_plans")
        .select("id,name,price_usd_cents")
        .order("sort_order"),
      getSoftwareAdoption(90, id),
      getUserCreditPacks(id),
    ]));
  const planRows = requireSupabaseData(
    plansResult,
    "load admin user plan names",
  );

  if (!detail?.user) notFound();

  const { user, usage, sessions, recent_requests: requests, role } = detail;
  const subscription = (detail.subscription ?? {}) as Subscription;
  const current = usage[0];
  const readOnly = session.role !== "admin";
  // The database clock, not this process's: it is the timebase first_seen and
  // last_seen were measured on, so the lifespan track stays internally
  // consistent (and reading Date.now() during render would not be pure).
  const now = new Date(economics.generated_at).getTime();

  const activePacks = packs.filter((pack) => pack.status === "active");

  const currentPlan = planRows?.find(
    (plan) => plan.id === subscription.plan_id,
  );
  const planName = currentPlan?.name ?? "Free";
  // Global USD pricing since 2026-09-27.
  const currency = "USD" as const;
  const planCents = currentPlan?.price_usd_cents ?? 0;

  const call = verdict(
    planCents,
    currency,
    economics.cost_30d,
    economics.requests,
    economics.active_days,
  );
  const monthlyMargin =
    currency === "USD" ? planCents / 100 - economics.cost_30d : null;

  // Every lane, not the top few: the shares underneath have to add to the
  // total cost printed above them, or the strip is quietly lying.
  const laneSegments = economics.lanes
    .filter((lane) => Number(lane.cost_usd) > 0)
    // Biggest share gets the strongest grey step.
    .sort((a, b) => Number(b.cost_usd) - Number(a.cost_usd))
    .map((lane) => ({
      key: lane.request_type,
      label: lane.request_type.replace(/_/g, " "),
      value: Number(lane.cost_usd),
      tone: "idle" as SignalTone,
    }));

  const laneMax = Math.max(
    ...economics.lanes.map((lane) => Number(lane.cost_usd)),
    0,
  );

  // Oldest period first, so the sparkline reads left to right in time.
  const usageTrend = [...usage]
    .reverse()
    .map((row) => Number(row.total_credits ?? 0));

  const VERDICT_RING: Record<string, string> = {
    ok: "from-ok/[0.12]",
    warn: "from-warn/[0.12]",
    danger: "from-danger/[0.12]",
    idle: "from-white/[0.05]",
    brand: "from-brand-400/[0.12]",
    info: "from-info/[0.12]",
  };

  return (
    <div className="mf-stagger space-y-3">
      {/* ── Dossier header ─────────────────────────────────────────────────
          Identity and verdict share one band. The account's whole life runs
          along the bottom of it, which is the thing a per-account page can
          show that a directory row never can. */}
      <Deck
        className={cn(
          "relative overflow-hidden bg-gradient-to-br to-surface-raised",
          VERDICT_RING[call.tone],
        )}
      >
        <Link
          href="/admin/users"
          className={cn(
            MICRO,
            "absolute left-3.5 top-3 z-10 inline-flex items-center gap-1.5 text-ink-tertiary transition-colors hover:text-ink-secondary",
          )}
        >
          <ArrowLeft aria-hidden="true" className="size-3" />
          All users
        </Link>

        <div className="flex flex-col gap-4 px-3.5 pb-3 pt-8 lg:flex-row lg:items-start lg:justify-between lg:gap-8">
          <div className="flex min-w-0 items-center gap-3">
            <span
              aria-hidden="true"
              className={cn(
                NUM,
                "mf-settle grid size-10 shrink-0 place-items-center rounded-lg border border-hairline bg-white/[0.06] text-[13px] font-semibold text-ink-secondary",
              )}
            >
              {(user.full_name || user.email).slice(0, 2).toUpperCase()}
            </span>
            <div className="min-w-0">
              <h1 className="flex items-center gap-2 font-display text-[20px] font-bold leading-tight tracking-tight text-ink">
                <span className="truncate">{user.full_name || user.email}</span>
                <CountryFlag code={user.country_code} />
              </h1>
              <p className="mt-1 flex flex-wrap items-center gap-x-2 gap-y-0.5 text-[11.5px] text-ink-tertiary">
                <span className="truncate">{user.email}</span>
                {user.country_code ? (
                  <>
                    <span aria-hidden="true" className="text-ink-faint">
                      ·
                    </span>
                    <span className={NUM}>{user.country_code}</span>
                  </>
                ) : null}
                <span aria-hidden="true" className="text-ink-faint">
                  ·
                </span>
                <span className={NUM}>
                  {(user.currency ?? "usd").toUpperCase()}
                </span>
              </p>
              <div className="mt-2 flex flex-wrap items-center gap-1.5">
                {role ? <Chip tone="brand">{role}</Chip> : null}
                <Chip tone={statusTone(subscription.status)}>
                  {planName} · {subscription.status ?? "free"}
                </Chip>
                {subscription.cancel_at_period_end ? (
                  <Chip tone="warn">ending</Chip>
                ) : null}
                {access.is_suspended ? (
                  <Chip tone="danger">suspended</Chip>
                ) : null}
                {!user.email_confirmed_at ? (
                  <Chip tone="warn">unverified</Chip>
                ) : null}
                {economics.has_context_profile ? null : (
                  <Chip tone="idle">no context profile</Chip>
                )}
              </div>
            </div>
          </div>

          {/* The verdict. Deliberately the largest thing on the page. */}
          <div className="mf-settle shrink-0 lg:max-w-xs lg:text-right">
            <p className={cn(MICRO, MUTED)}>Standing</p>
            <p
              className={cn(
                "mt-1 font-display text-[20px] font-bold leading-tight tracking-tight",
                call.tone === "ok"
                  ? "text-ok"
                  : call.tone === "warn"
                    ? "text-warn"
                    : call.tone === "danger"
                      ? "text-danger"
                      : "text-ink",
              )}
            >
              {call.headline}
            </p>
            <p className="mt-1 text-[11.5px] leading-snug text-ink-tertiary">
              {call.detail}
            </p>
          </div>
        </div>

        <div className="border-t border-hairline-subtle px-3.5 py-2.5">
          <p className={cn(MICRO, MUTED, "mb-2")}>Lifespan</p>
          <Lifespan
            joined={user.created_at}
            firstSeen={economics.first_seen}
            lastSeen={economics.last_seen}
            now={now}
          />
        </div>
      </Deck>

      <Deck>
        <DeckHeader title="Desktop app" label="Last 90 days" />
        <div className="space-y-2 px-4 py-3 text-xs text-ink-secondary">
          {!software ? <p>Software tracking setup is pending.</p> : !software.versions.length ? <p>No recent app version reported. Older releases do not send app check-ins.</p> : software.versions.map(v =>
            <p key={`${v.platform}-${v.architecture}-${v.version}-${v.build}-${v.channel}`}>
              <strong className="text-ink">{softwarePlatformName(v.platform)} {softwareVersionName(v.version)}</strong>
              {" · "}{v.architecture}{" · Build "}{v.build}{" · "}{v.channel}{" · "}{num(v.devices)} installation(s){" · Last seen "}{ago(v.last_seen)}
            </p>
          )}
        </div>
      </Deck>

      {/* ── Counters ───────────────────────────────────────────────────── */}
      <Rail>
        <RailCell
          label="Credits this period"
          value={num(Math.round(current?.total_credits ?? 0))}
          spark={
            usageTrend.length > 1 ? <Spark data={usageTrend} /> : undefined
          }
          sub={`${num(economics.credits, 0)} lifetime`}
          tip="Credits charged against this account in the current billing period. The sparkline is the last six periods."
        />
        <RailCell
          label="AI cost · 30d"
          value={cost(economics.cost_30d)}
          sub={`${cost(economics.lifetime_cost_usd)} lifetime`}
          tip="Estimated provider cost of everything this account has run, at list prices."
        />
        <RailCell
          label="Monthly margin"
          value={
            monthlyMargin === null
              ? "—"
              : `${monthlyMargin < 0 ? "−" : ""}${cost(Math.abs(monthlyMargin))}`
          }
          tone={
            monthlyMargin === null
              ? "idle"
              : monthlyMargin < 0
              ? "danger"
              : planCents > 0
                ? "ok"
                : "idle"
          }
          sub={`${formatMoney(planCents)}/mo plan · ${cost(economics.cost_30d)} USD cost`}
          tip={
            monthlyMargin === null
              ? "Revenue and provider cost use different currencies. Margin requires an accounting exchange rate, so no conversion is guessed here."
              : "What this account pays per month, minus what it cost to serve over the last 30 days."
          }
        />
        <RailCell
          label="Active days"
          value={num(economics.active_days)}
          tone={economics.active_days === 0 ? "warn" : undefined}
          sub={
            economics.last_seen
              ? `last request ${ago(economics.last_seen)}`
              : "never made a request"
          }
          tip="Distinct calendar days with at least one request — a habit, rather than time since signup."
        />

        <RailCell
          label="Requests"
          value={compact(economics.requests)}
          sub={`${compact(economics.requests_30d)} in the last 30 days`}
        />
        <RailCell
          label="Meetings"
          value={num(economics.sessions)}
          sub={`${num(economics.meeting_minutes)} min assisted`}
          tip="Meetings the desktop app reported as finished, and the wall-clock time inside them."
        />
        <RailCell
          label="Audio transcribed"
          value={num(economics.audio_minutes, 1)}
          unit="min"
          sub="lifetime, STT lanes only"
          tip="Real audio duration through the transcription lanes. This is not comparable to the runtime figure in usage history, which counts every request's duration including model latency."
        />
        <RailCell
          label="Credit packs"
          value={num(economics.pack_credits, 0)}
          sub={
            activePacks.length > 0
              ? `${activePacks.map((pack) => pack.pack_name).join(", ")} active`
              : economics.pack_spend_cents > 0
                ? `${formatMoney(economics.pack_spend_cents)} spent on packs`
                : "no packs purchased"
          }
          tip="Credits bought outside the subscription. Spent after plan credits, soonest-expiring first; packs bought since 26 Oct 2026 expire after 30 days."
        />
      </Rail>

      <div className="grid grid-cols-12 gap-3.5">
        <div className="col-span-12 space-y-3 lg:col-span-8">
          <PlanOverrideForm
            userId={id}
            currentPlanId={subscription.plan_id ?? "free"}
            currentStatus={subscription.status ?? "active"}
            plans={planRows ?? []}
            readOnly={readOnly}
          />

          <Deck className="overflow-hidden">
            <DeckHeader
              label="Lifetime"
              tone="danger"
              title="Where this account's cost goes"
            >
              <span className={cn(NUM, "text-[12px] font-semibold text-ink")}>
                {cost(economics.lifetime_cost_usd)}
              </span>
            </DeckHeader>
            {economics.lanes.length === 0 ? (
              <Blank icon={Sparkles} title="Nothing consumed yet">
                This account has never made a billable request, so there is no
                cost to attribute.
              </Blank>
            ) : (
              <div className="space-y-2.5 p-3.5">
                {laneSegments.length > 1 ? (
                  <StackStrip segments={laneSegments} monochrome className="pb-1" />
                ) : null}
                <div className="mf-stagger-tight space-y-1.5">
                  {economics.lanes.map((lane) => (
                    <Meter
                      key={lane.request_type}
                      label={
                        <span className="font-mono">{lane.request_type}</span>
                      }
                      pct={
                        laneMax > 0
                          ? (Number(lane.cost_usd) / laneMax) * 100
                          : 0
                      }
                      tone="idle"
                      value={cost(Number(lane.cost_usd))}
                      trailing={
                        <span
                          className={cn(NUM, "shrink-0 text-[10px]", MUTED)}
                        >
                          {compact(lane.requests)} calls
                        </span>
                      }
                    />
                  ))}
                </div>
              </div>
            )}
          </Deck>

          {/*
            The lifetime deck above answers "what did this account cost us".
            This one answers "where did my credits go", which is the question
            every billing conversation actually starts with — and it has to be
            in credits, because that is the unit on the user's own dashboard.
          */}
          <Deck className="overflow-hidden">
            <DeckHeader label="Last 30 days" title="Where their credits went">
              <span className={cn(NUM, "text-[12px] font-semibold text-ink")}>
                {num(
                  creditUsage.reduce(
                    (sum, row) => sum + Number(row.credits),
                    0,
                  ),
                  1,
                )}{" "}
                cr
              </span>
            </DeckHeader>
            {creditUsage.length === 0 ? (
              <Blank icon={Sparkles} title="No usage in the last 30 days">
                Nothing has been billed to this account in the window.
              </Blank>
            ) : (
              <Grid
                minWidth={560}
                columns={[
                  { key: "what", label: "What" },
                  { key: "credits", label: "Credits", align: "right" },
                  { key: "share", label: "Share", align: "right" },
                  { key: "calls", label: "Calls", align: "right" },
                  { key: "detail", label: "Volume", align: "right" },
                  { key: "last", label: "Last used", align: "right" },
                ]}
              >
                {creditUsage.map((row) => {
                  const isAudio = Number(row.audio_minutes) > 0;
                  return (
                    <Row key={row.request_type}>
                      <Cell>
                        <span className="text-ink">{row.label}</span>
                        <span className={cn(NUM, "ml-2 text-[10px]", MUTED)}>
                          {row.request_type}
                        </span>
                      </Cell>
                      <Cell align="right" className={cn(NUM, "text-ink")}>
                        {num(Number(row.credits), 1)}
                      </Cell>
                      <Cell align="right" className={NUM}>
                        {pct(Number(row.share_percent), 0)}
                      </Cell>
                      <Cell align="right" className={NUM}>
                        {compact(Number(row.requests))}
                      </Cell>
                      <Cell align="right" className={cn(NUM, MUTED)}>
                        {isAudio
                          ? `${num(Number(row.audio_minutes), 1)} min`
                          : `${compact(Number(row.tokens_in) + Number(row.tokens_out))} tok`}
                      </Cell>
                      <Cell align="right" className={cn(NUM, MUTED)}>
                        {row.last_used_at ? ago(row.last_used_at) : "—"}
                      </Cell>
                    </Row>
                  );
                })}
              </Grid>
            )}
          </Deck>

          <Deck className="overflow-hidden">
            <DeckHeader
              label="Credit Boost"
              title="Packs on this account"
              note="Spent after plan credits, soonest-expiring first. Packs bought since 26 Oct 2026 expire 30 days after purchase."
            />
            {packs.length === 0 ? (
              <Blank icon={Zap} title="No packs">
                Credit Boost purchases appear here with what is left and when it
                expires.
              </Blank>
            ) : (
              <Grid
                minWidth={560}
                columns={[
                  { key: "pack", label: "Pack" },
                  { key: "bought", label: "Bought" },
                  { key: "left", label: "Left", align: "right" },
                  { key: "expires", label: "Expires", align: "right" },
                ]}
              >
                {packs.map((pack) => (
                  <Row key={pack.lot_id} className="mf-row-nudge">
                    <Cell className="text-ink">
                      {pack.pack_name}
                      <Chip tone={PACK_TONE[pack.status]} className="ml-2">
                        {pack.status}
                      </Chip>
                    </Cell>
                    <Cell className={cn(NUM, "text-ink-faint")}>
                      {formatDate(pack.purchased_at)}
                      {pack.amount_cents ? ` · ${formatMoney(pack.amount_cents)}` : ""}
                    </Cell>
                    <Cell align="right" className={NUM}>
                      {num(pack.remaining_credits, 0)} / {num(pack.granted_credits, 0)}
                    </Cell>
                    <Cell align="right" className={cn(NUM, "text-ink-faint")}>
                      {pack.expires_at ? formatDate(pack.expires_at) : "never"}
                    </Cell>
                  </Row>
                ))}
              </Grid>
            )}
          </Deck>

          <Deck className="overflow-hidden">
            <DeckHeader
              label="Billing periods"
              title="Usage history"
              note="Runtime counts every request's duration, model latency included — not just audio."
            />
            {usage.length === 0 ? (
              <Blank icon={Receipt} title="No usage recorded">
                Each billing period is summarised here once the account starts
                consuming credits.
              </Blank>
            ) : (
              <Grid
                minWidth={480}
                columns={[
                  { key: "period", label: "Period" },
                  { key: "credits", label: "Credits", align: "right" },
                  { key: "runtime", label: "Runtime", align: "right" },
                  { key: "requests", label: "Requests", align: "right" },
                ]}
              >
                {usage.map((row, index) => (
                  <Row key={row.period_start} className="mf-row-nudge">
                    <Cell className="text-ink">
                      {formatDate(row.period_start)}
                      {index === 0 ? (
                        <Chip tone="brand" className="ml-2">
                          current
                        </Chip>
                      ) : null}
                    </Cell>
                    <Cell align="right" className={NUM}>
                      {num(Math.round(row.total_credits ?? 0))}
                    </Cell>
                    <Cell align="right" className={NUM}>
                      {num(row.total_minutes ?? 0, 1)} min
                    </Cell>
                    <Cell align="right" className={NUM}>
                      {num(row.total_requests ?? 0)}
                    </Cell>
                  </Row>
                ))}
              </Grid>
            )}
          </Deck>

          <Deck className="overflow-hidden">
            <DeckHeader
              label="Diagnostics"
              title="Recent requests"
              note="The last 15 AI calls charged to this account."
            />
            {requests.length === 0 ? (
              <Blank icon={Sparkles} title="No requests recorded">
                Individual calls appear here as soon as the account uses the
                assistant.
              </Blank>
            ) : (
              <Grid
                minWidth={520}
                columns={[
                  { key: "type", label: "Lane" },
                  { key: "model", label: "Model" },
                  { key: "cost", label: "Credits", align: "right" },
                  { key: "when", label: "When", align: "right" },
                ]}
              >
                {requests.map((request, index) => (
                  <Row
                    key={`${request.created_at}-${index}`}
                    className="mf-row-nudge"
                  >
                    <Cell>
                      <span className="flex items-center gap-2">
                        <span
                          aria-hidden="true"
                          className={cn(
                            "size-1.5 shrink-0 rounded-full bg-ink-faint",
                          )}
                        />
                        <span className={cn(NUM, "text-ink")}>
                          {request.request_type}
                        </span>
                      </span>
                    </Cell>
                    <Cell className={cn(NUM, "text-[11px] text-ink-faint")}>
                      {request.model_used ?? "—"}
                    </Cell>
                    <Cell align="right" className={NUM}>
                      {num(request.credit_cost ?? 0, 1)}
                    </Cell>
                    <Cell align="right" className={cn(NUM, "text-ink-faint")}>
                      {ago(request.created_at)}
                    </Cell>
                  </Row>
                ))}
              </Grid>
            )}
          </Deck>
        </div>

        <aside className="col-span-12 space-y-3 lg:col-span-4">
          <Deck>
            <DeckHeader label="Account" title="Identity and billing" />
            <dl className="divide-y divide-hairline-subtle">
              <Field label="Signed up" value={formatDate(user.created_at)} />
              <Field label="Last sign-in" value={ago(user.last_sign_in_at)} />
              <Field
                label="Context profile"
                value={economics.has_context_profile ? "built" : "not set up"}
                tone={economics.has_context_profile ? undefined : "warn"}
              />
              <Field
                label="Renews"
                value={
                  subscription.current_period_end
                    ? formatDate(subscription.current_period_end)
                    : "—"
                }
              />
              <Field
                label="Cancels at period end"
                value={subscription.cancel_at_period_end ? "yes" : "no"}
                tone={subscription.cancel_at_period_end ? "warn" : undefined}
              />
              <Field
                label="Stripe customer"
                value={
                  user.stripe_customer_id ??
                  subscription.stripe_customer_id ??
                  "none"
                }
                mono
              />
              <Field
                label="Subscription"
                value={subscription.stripe_subscription_id ?? "none"}
                mono
              />
              <Field label="User id" value={user.id} mono />
            </dl>
          </Deck>

          <RoleForm
            userId={id}
            currentRole={role}
            isSelf={id === session.userId}
            readOnly={readOnly}
          />

          <AccessControlForm
            userId={id}
            isSuspended={access.is_suspended}
            isSelf={id === session.userId}
            readOnly={readOnly}
          />

          <Deck>
            <DeckHeader
              label="Recent meetings"
              title="Last sessions"
              note={
                economics.sessions > sessions.length
                  ? `Newest ${sessions.length} of ${economics.sessions}.`
                  : undefined
              }
            />
            {sessions.length === 0 ? (
              <Blank icon={History} title="None recorded">
                Meetings appear once the desktop app reports a finished session.
              </Blank>
            ) : (
              <ul className="mf-stagger-tight divide-y divide-hairline-subtle">
                {sessions.slice(0, 6).map((item) => (
                  <li
                    key={item.id}
                    className="mf-row-nudge flex items-center justify-between gap-3 px-3.5 py-2 hover:bg-white/[0.02]"
                  >
                    <span className="min-w-0">
                      <span className="block truncate text-[12px] font-semibold text-ink">
                        {item.meeting_type || "General"}
                      </span>
                      <span
                        className={cn(
                          MICRO,
                          MUTED,
                          "normal-case tracking-[0.04em]",
                        )}
                      >
                        {item.question_count}{" "}
                        {item.question_count === 1 ? "question" : "questions"}
                      </span>
                    </span>
                    <span
                      className={cn(NUM, "shrink-0 text-right text-[11px]")}
                    >
                      <span className="block text-ink-secondary">
                        {item.duration_minutes}m
                      </span>
                      <span className="block text-ink-faint">
                        {ago(item.created_at)}
                      </span>
                    </span>
                  </li>
                ))}
              </ul>
            )}
          </Deck>
        </aside>
      </div>
    </div>
  );
}

function Field({
  label,
  value,
  mono,
  tone,
}: {
  label: string;
  value: string;
  mono?: boolean;
  tone?: SignalTone;
}) {
  return (
    <div className="mf-row-nudge flex items-baseline justify-between gap-3 px-3.5 py-1.5 hover:bg-white/[0.02]">
      <dt className={cn(MICRO, MUTED, "shrink-0")}>{label}</dt>
      {/* `title` rather than the styled Tip: a wrapper element between <dl>
          and <dd> is invalid markup, and these are opaque ids where the only
          thing anyone wants on hover is the untruncated string. */}
      <dd
        title={mono ? value : undefined}
        className={cn(
          "min-w-0 truncate text-right text-[12px]",
          mono ? cn(NUM, "text-[11px] text-ink-faint") : "text-ink-secondary",
          tone === "warn" && "text-warn",
        )}
      >
        {value}
      </dd>
    </div>
  );
}
