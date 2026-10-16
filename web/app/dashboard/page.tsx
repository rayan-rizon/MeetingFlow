import type { Metadata } from "next";
import Link from "next/link";
import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import {
  ArrowUpRight,
  Check,
  History,
  MessageSquareText,
  Sparkles,
  Zap,
} from "lucide-react";
import { AllowanceGauge } from "@/components/app/allowance-gauge";
import { DismissibleCard } from "@/components/app/dismissible-card";
import { GetAppStep } from "@/components/app/get-app-button";
import {
  Card,
  EmptyState,
  Panel,
  SectionHeader,
  StatusPill,
} from "@/components/ui/primitives";
import {
  displayName,
  formatDate,
  formatRelative,
  getAccountSnapshot,
  subscriptionTone,
  type SessionRow,
} from "@/lib/account";
import { GETTING_STARTED_COOKIE } from "@/lib/dismissed-cards";
import { getDownloadCta } from "@/lib/platform";
import { formatMoney } from "@/lib/plans";
import { createClient } from "@/lib/supabase/server";
import { requireSupabaseData } from "@/lib/supabase/result";

export const metadata: Metadata = {
  title: "Overview",
  robots: { index: false, follow: false },
};

/** Sentence-case override for the shared, all-caps status pill. */
const PILL = "px-2.5 py-0.5 font-sans text-[12px] font-medium normal-case tracking-normal";

export default async function DashboardOverviewPage() {
  const snapshot = await getAccountSnapshot();
  if (!snapshot) redirect("/sign-in?next=/dashboard");

  const { user, plan, subscription, usage, packCredits, credit } = snapshot;
  const supabase = await createClient();

  const [sessionResult, lifetimeRequestResult, downloadCta] = await Promise.all(
    [
      supabase
        .from("user_sessions")
        .select(
          "id,meeting_type,question_count,duration_minutes,started_at,ended_at,created_at,summary",
          { count: "exact" },
        )
        .eq("user_id", user.id)
        .order("created_at", { ascending: false })
        .limit(5),
      // Lifetime, not this period. `usage` is the newest billing summary only, so
      // gating on it made the getting-started checklist reappear for anyone who
      // used the app last month and not this one.
      supabase.from("usage_logs").select("id").eq("user_id", user.id).limit(1),
      getDownloadCta(),
    ],
  );

  const sessionRows = requireSupabaseData(
    sessionResult,
    "load dashboard sessions",
  );
  const lifetimeRequestRows = requireSupabaseData(
    lifetimeRequestResult,
    "load dashboard lifetime usage",
  );
  const sessionCount = sessionResult.count;

  const sessions = (sessionRows ?? []) as SessionRow[];

  const creditsUsed = usage?.total_credits ?? 0;
  const requests = usage?.total_requests ?? 0;
  const creditLimit =
    plan?.credit_limit ?? 0;

  const usedShare = creditLimit > 0 ? creditsUsed / creditLimit : 0;
  const nearLimit = creditLimit > 0 && usedShare >= 0.8;
  // The server's window end: monthly even on annual billing, and the
  // calendar month on Free. Same source as the Billing page.
  const resetsAt = credit?.resets_at ?? subscription?.current_period_end ?? null;

  const totalSessions = sessionCount ?? 0;
  const totalMeetingMinutes = sessions.reduce(
    (sum, s) => sum + (s.duration_minutes ?? 0),
    0,
  );

  /* ── Activation state ──────────────────────────────────────────────────
     A brand-new account has nothing to report, so reporting it in four
     zeroed tiles wastes the screen at exactly the moment the customer most
     needs telling what to do. These three steps drive the layout below, and
     the whole band disappears once they are done. */
  const hasSession = totalSessions > 0;
  const hasUsage = (lifetimeRequestRows?.length ?? 0) > 0;
  // Sessions and requests can only be produced by the desktop app, so either
  // signal proves it is installed — there is nothing else to detect it with.
  const hasApp = hasSession || hasUsage;

  /*
   * Two steps, both of which happen off the web.
   *
   * The context profile used to be a third rung pointing at a web editor; it
   * is now built in the desktop app where it is read, so the checklist stops
   * at "install" and "run one meeting".
   */
  const steps = [
    { key: "app", done: hasApp },
    { key: "meeting", done: hasSession },
  ];
  const doneCount = steps.filter((step) => step.done).length;

  /*
   * Keep the first-meeting action visible until a session is actually saved.
   * A request without a completed session still leaves the user without the
   * product's primary aha moment, so hiding this band based on usage alone
   * made partially active accounts lose their next best action.
   */
  const gettingStartedDismissed =
    (await cookies()).get(GETTING_STARTED_COOKIE)?.value === user.id;
  const showGettingStarted = !hasSession && !gettingStartedDismissed;

  return (
    <div className="mf-stagger space-y-6">
      {/* ── Header ──────────────────────────────────────────────────────── */}
      <div className="flex flex-col gap-5 sm:flex-row sm:items-end sm:justify-between">
        <div>
          <h1 className="font-display text-3xl font-bold tracking-tight text-ink text-balance">
            Welcome back, {displayName(user).split(" ")[0]}
          </h1>
          <p className="mt-1.5 text-sm text-ink-secondary text-pretty">
            {hasSession
              ? `You have run ${totalSessions.toLocaleString()} ${totalSessions === 1 ? "meeting" : "meetings"} with Meeting Flow.`
              : hasUsage
                ? "Your allowance and recent activity are below."
                : "A couple of things left before your first assisted meeting."}
          </p>
        </div>
        <div className="flex items-center gap-2">
          <StatusPill
            tone={subscriptionTone(subscription?.status)}
            className={PILL}
          >
            {(subscription?.status ?? "active").replaceAll("_", " ")}
          </StatusPill>
          <StatusPill className={PILL}>{plan?.name ?? "Free"} plan</StatusPill>
        </div>
      </div>

      {/* ── Getting started. Until it is finished or dismissed. ─────────── */}
      {showGettingStarted ? (
        <DismissibleCard
          cookieName={GETTING_STARTED_COOKIE}
          value={user.id}
          label="Dismiss getting started"
        >
          <Panel className="overflow-hidden p-0">
            <div className="flex flex-wrap items-center justify-between gap-4 border-b border-hairline-subtle py-4 pl-5 pr-14">
              <div>
                <p className="mf-eyebrow">Getting started</p>
                <p className="mt-1.5 font-display text-lg font-bold text-ink">
                  {doneCount} of {steps.length} done
                </p>
              </div>
              <div className="flex flex-1 items-center gap-3 sm:max-w-xs">
                <div
                  className="h-1.5 flex-1 overflow-hidden rounded-full bg-white/[0.07]"
                  role="progressbar"
                  aria-valuenow={doneCount}
                  aria-valuemin={0}
                  aria-valuemax={steps.length}
                  aria-label="Setup progress"
                >
                  <div
                    className="mf-grow h-full rounded-full bg-brand-400"
                    style={{ width: `${(doneCount / steps.length) * 100}%` }}
                  />
                </div>
              </div>
            </div>

            <ul className="mf-stagger-tight grid sm:grid-cols-2">
              <li className="border-hairline-subtle">
                {hasApp ? (
                  <DoneStep title="Install the desktop app" />
                ) : (
                  <GetAppStep cta={downloadCta} />
                )}
              </li>
              <li className="border-t border-hairline-subtle sm:border-l sm:border-t-0">
                {hasSession ? (
                  <DoneStep title="Run your first meeting" />
                ) : (
                  <div className="flex h-full items-start gap-3 px-5 py-4">
                    <span className="mt-0.5 flex size-8 shrink-0 items-center justify-center rounded-lg border border-hairline-subtle bg-white/[0.03] text-ink-faint">
                      <MessageSquareText className="size-4" />
                    </span>
                    <span className="min-w-0 flex-1">
                      <span className="block text-[13px] font-semibold text-ink">
                        Run your first meeting
                      </span>
                      <span className="mt-0.5 block text-xs leading-relaxed text-ink-tertiary">
                        Start a session in the app. Your context profile and the
                        summary both live there.
                      </span>
                    </span>
                  </div>
                )}
              </li>
            </ul>
          </Panel>
        </DismissibleCard>
      ) : null}

      {/* ── Allowance. The gauge is the answer; the rows are the detail. ── */}
      <Panel className="p-5 sm:p-6">
        <SectionHeader
          title="This billing period"
          description="Credits follow provider cost across transcription, answers, vision, reports, and retries."
          action={
            <Link
              href="/dashboard/usage"
              className="inline-flex items-center gap-1.5 text-[13px] font-medium text-ink-secondary transition-colors hover:text-ink"
            >
              Usage detail
              <ArrowUpRight className="size-3.5" />
            </Link>
          }
        />

        <div className="mt-6 flex flex-col items-center gap-8 lg:flex-row lg:items-center lg:gap-10">
          <AllowanceGauge
            used={creditsUsed}
            limit={creditLimit}
            packCredits={packCredits}
            className="-my-2 scale-[0.9] sm:my-0 sm:scale-100"
          />

          <dl className="mf-stagger-tight grid w-full flex-1 gap-x-8 gap-y-5 sm:grid-cols-2">
            {/* Credits left is the gauge's own number, so it is not repeated here. */}
            <Figure
              icon={Zap}
              label="Credits used"
              value={Math.round(creditsUsed).toLocaleString()}
              unit={
                creditLimit < 0
                  ? undefined
                  : `of ${creditLimit.toLocaleString()}`
              }
              hint={
                creditLimit > 0
                  ? `${Math.round(usedShare * 100)}% of this period's allowance`
                  : "Unmetered on this plan"
              }
            />
            <Figure
              icon={History}
              label="Refills"
              value={resetsAt ? formatDate(resetsAt) : "Monthly"}
              hint="Monthly credits reset to the full allowance"
            />
            <Figure
              icon={MessageSquareText}
              label="AI requests"
              value={requests.toLocaleString()}
              hint="This billing period"
            />
            <Figure
              icon={Sparkles}
              label="Pack credits"
              value={Math.round(packCredits).toLocaleString()}
              hint="Never expire. Used after the monthly allowance."
            />
          </dl>
        </div>

        {nearLimit ? (
          <div className="mt-6 flex flex-col gap-3 rounded-xl border border-warn/25 bg-warn-dim p-4 sm:flex-row sm:items-center sm:justify-between">
            <p className="text-[13px] text-warn">
              You have used {Math.round(usedShare * 100)}% of your credits.
              Sessions stop when the allowance runs out.
            </p>
            <Link
              href="/dashboard/billing"
              className="inline-flex h-9 shrink-0 items-center justify-center rounded-lg bg-warn px-4 text-xs font-bold text-surface-base transition-opacity hover:opacity-90"
            >
              Increase limit
            </Link>
          </div>
        ) : null}
      </Panel>

      <div className="grid gap-5 xl:grid-cols-[minmax(0,1fr)_340px]">
        {/* ── Recent sessions ───────────────────────────────────────────── */}
        <Panel className="p-5">
          <SectionHeader
            title="Recent sessions"
            description={
              totalSessions > sessions.length
                ? `Newest ${sessions.length} of ${totalSessions.toLocaleString()}.`
                : undefined
            }
            action={
              totalSessions > 0 ? (
                <Link
                  href="/dashboard/sessions"
                  className="inline-flex items-center gap-1.5 text-[13px] font-semibold text-brand-300 transition-colors hover:text-brand-200"
                >
                  View all
                  <ArrowUpRight className="size-3.5" />
                </Link>
              ) : undefined
            }
          />

          <div className="mt-5">
            {sessions.length === 0 ? (
              <EmptyState
                icon={History}
                title="No sessions recorded yet"
                description="When a meeting ends in the desktop app, its length, question count and summary appear here."
              />
            ) : (
              <>
                <ul className="mf-stagger-tight divide-y divide-white/[0.05]">
                  {sessions.map((session) => (
                    <li
                      key={session.id}
                      className="mf-row-nudge -mx-2 flex items-center gap-4 rounded-lg px-2 py-3.5 hover:bg-white/[0.02]"
                    >
                      <span className="flex size-9 shrink-0 items-center justify-center rounded-lg border border-hairline-subtle bg-white/[0.03] text-ink-tertiary">
                        <MessageSquareText className="size-4" />
                      </span>
                      <div className="min-w-0 flex-1">
                        <p className="truncate text-[13px] font-semibold text-ink">
                          {session.meeting_type || "General"}
                        </p>
                        <p className="mt-0.5 truncate text-xs text-ink-tertiary">
                          {session.summary?.trim() ||
                            `${session.question_count ?? 0} questions answered`}
                        </p>
                      </div>
                      <div className="shrink-0 text-right">
                        <p className="tabular text-[13px] text-ink-secondary">
                          {session.duration_minutes ?? 0}
                          <span className="text-ink-faint"> min</span>
                        </p>
                        <p className="text-xs text-ink-faint">
                          {formatRelative(
                            session.ended_at ?? session.created_at,
                          )}
                        </p>
                      </div>
                    </li>
                  ))}
                </ul>
                {totalMeetingMinutes > 0 ? (
                  <p className="mt-4 border-t border-hairline-subtle pt-3 text-xs text-ink-faint">
                    <span className="tabular text-ink-tertiary">
                      {totalMeetingMinutes}
                    </span>{" "}
                    minutes across these {sessions.length} sessions.
                  </p>
                ) : null}
              </>
            )}
          </div>
        </Panel>

        {/* ── Aside ─────────────────────────────────────────────────────── */}
        <aside aria-label="Plan and account summary" className="space-y-5">
          {/* Plan first: it is the thing most likely to be acted on. */}
          <Card className="p-5">
            <p className="mf-eyebrow mb-4">Plan</p>
            <div className="flex items-baseline justify-between gap-3">
              <span className="font-display text-xl font-bold text-ink">
                {plan?.name ?? "Free"}
              </span>
              <span className="tabular text-sm text-ink-secondary">
                {plan && plan.price_usd_cents > 0
                  ? `${formatMoney(
                      plan.price_usd_cents,
                    )}/mo`
                  : "$0"}
              </span>
            </div>
            <dl className="mt-4 space-y-2 text-[13px]">
              <PlanRow
                label="Credits"
                value={
                  creditLimit < 0 ? "Unlimited" : creditLimit.toLocaleString()
                }
              />
              <PlanRow
                label="Saved profiles"
                value={
                  plan?.max_profiles === -1
                    ? "Unlimited"
                    : String(plan?.max_profiles ?? 1)
                }
              />
              {plan?.max_languages ? (
                <PlanRow
                  label="Languages"
                  value={
                    plan.max_languages === -1
                      ? "Unlimited"
                      : String(plan.max_languages)
                  }
                />
              ) : null}
              {subscription?.current_period_end ? (
                <PlanRow
                  label="Renews"
                  value={formatDate(subscription.current_period_end)}
                />
              ) : null}
            </dl>
            <Link
              href="/dashboard/billing"
              className="mt-5 flex h-10 w-full items-center justify-center rounded-lg border border-hairline bg-white/[0.04] text-[13px] font-semibold text-ink transition-colors hover:bg-white/[0.08]"
            >
              {plan && plan.price_usd_cents > 0
                ? "Manage plan"
                : "Compare plans"}
            </Link>
          </Card>
        </aside>
      </div>
    </div>
  );
}

function DoneStep({ title }: { title: string }) {
  return (
    <div className="flex h-full items-start gap-3 px-5 py-4 opacity-60">
      <span className="mt-0.5 flex size-8 shrink-0 items-center justify-center rounded-lg border border-ok/30 bg-ok-dim text-ok">
        <Check className="size-4" />
      </span>
      <span className="min-w-0">
        <span className="block text-[13px] font-semibold text-ink line-through decoration-ink-faint">
          {title}
        </span>
        <span className="mt-0.5 block text-xs text-ink-tertiary">Done</span>
      </span>
    </div>
  );
}

function Figure({
  icon: Icon,
  label,
  value,
  unit,
  hint,
}: {
  icon: React.ComponentType<{ className?: string }>;
  label: string;
  value: string;
  unit?: string;
  hint: string;
}) {
  return (
    <div>
      <dt className="flex items-center gap-2">
        <Icon className="size-3.5 shrink-0 text-ink-faint" />
        <span className="text-[12.5px] font-medium text-ink-tertiary">{label}</span>
      </dt>
      <dd className="mt-2">
        <span className="flex items-baseline gap-1.5">
          <span className="tabular text-2xl font-semibold text-ink">
            {value}
          </span>
          {unit ? (
            <span className="text-[13px] font-medium text-ink-tertiary">
              {unit}
            </span>
          ) : null}
        </span>
        <span className="mt-1 block text-xs text-ink-tertiary">{hint}</span>
      </dd>
    </div>
  );
}

function PlanRow({ label, value }: { label: string; value: string }) {
  return (
    <div className="flex items-center justify-between gap-3">
      <dt className="text-ink-tertiary">{label}</dt>
      <dd className="tabular text-ink-secondary">{value}</dd>
    </div>
  );
}
