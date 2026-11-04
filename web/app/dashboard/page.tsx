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
  packExpiryHint,
  subscriptionTone,
  type SessionRow,
} from "@/lib/account";
import { creditRunway } from "@/lib/credit-runway";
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

/** Request types only a running meeting produces: live transcription and answers. */
const MEETING_REQUEST_TYPES = [
  "deepgram_flux",
  "deepgram_nova",
  "soniox_stream",
  "assemblyai_stream",
  "openrouter_stt",
  "openrouter_stream",
  "openrouter_generate",
  "openrouter_decision",
];

export default async function DashboardOverviewPage() {
  const snapshot = await getAccountSnapshot();
  if (!snapshot) redirect("/sign-in?next=/dashboard");

  const { user, plan, subscription, usage, packCredits, credit } = snapshot;
  const supabase = await createClient();

  const [sessionResult, lifetimeRequestResult, meetingRequestResult, downloadCta] = await Promise.all(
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
      // Any live transcription or answer means a meeting ran. The apps keep
      // meetings on the device; `user_sessions` has never been written, so
      // gating on it left this checklist up forever.
      supabase
        .from("usage_logs")
        .select("id")
        .eq("user_id", user.id)
        .in("request_type", MEETING_REQUEST_TYPES)
        .limit(1),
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
  const meetingRequestRows = requireSupabaseData(
    meetingRequestResult,
    "load dashboard meeting usage",
  );
  const sessionCount = sessionResult.count;

  const sessions = (sessionRows ?? []) as SessionRow[];

  const creditsUsed = usage?.total_credits ?? 0;
  const requests = usage?.total_requests ?? 0;
  const creditLimit =
    plan?.credit_limit ?? 0;

  const usedShare = creditLimit > 0 ? creditsUsed / creditLimit : 0;
  // Judged on everything the customer can still spend (allowance plus pack),
  // the same rule as the gauge, sidebar, Billing and the apps.
  const creditsLeft = Math.max(0, creditLimit - creditsUsed) + packCredits;
  const nearLimit = creditLimit > 0 && creditRunway(creditsLeft, creditLimit) !== "normal";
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
  const hasMeeting = hasSession || (meetingRequestRows?.length ?? 0) > 0;
  // Sessions and requests can only be produced by the desktop app, so either
  // signal proves it is installed — there is nothing else to detect it with.
  const hasApp = hasMeeting || hasUsage;

  /*
   * Two steps, both of which happen off the web.
   *
   * The context profile used to be a third rung pointing at a web editor; it
   * is now built in the desktop app where it is read, so the checklist stops
   * at "install" and "run one meeting".
   */
  const steps = [
    { key: "app", done: hasApp },
    { key: "meeting", done: hasMeeting },
  ];
  const doneCount = steps.filter((step) => step.done).length;

  /*
   * Shown until the app is installed and a meeting has run (live
   * transcription or an answer), or until it is dismissed. Requests outside a
   * meeting, such as a CV upload, keep the first-meeting step open.
   */
  const gettingStartedDismissed =
    (await cookies()).get(GETTING_STARTED_COOKIE)?.value === user.id;
  const showGettingStarted = !(hasApp && hasMeeting) && !gettingStartedDismissed;

  return (
    <div className="mf-stagger space-y-5 sm:space-y-6">
      {/* ── Header ──────────────────────────────────────────────────────── */}
      <div className="flex flex-col gap-3 sm:flex-row sm:items-end sm:justify-between sm:gap-5">
        <div className="min-w-0">
          <div className="mb-2 flex flex-wrap items-center gap-2 sm:hidden">
            <StatusPill
              tone={subscriptionTone(subscription?.status)}
              className={PILL}
            >
              {(subscription?.status ?? "active").replaceAll("_", " ")}
            </StatusPill>
            <StatusPill className={PILL}>{plan?.name ?? "Free"} plan</StatusPill>
          </div>
          <h1 className="font-display text-2xl font-bold tracking-tight text-ink sm:text-3xl text-balance">
            Welcome back, {displayName(user).split(" ")[0]}
          </h1>
          <p className="mt-1 text-[13px] leading-relaxed text-ink-secondary sm:text-sm text-pretty">
            {hasSession
              ? `You have run ${totalSessions.toLocaleString()} ${totalSessions === 1 ? "meeting" : "meetings"} with Meeting Flow.`
              : hasUsage
                ? "Your allowance and recent activity are below."
                : "A couple of things left before your first assisted meeting."}
          </p>
        </div>
        <div className="hidden sm:flex items-center gap-2 shrink-0">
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
            <div className="flex flex-wrap items-center justify-between gap-3.5 border-b border-hairline-subtle py-3.5 pl-4 pr-12 sm:py-4 sm:pl-5 sm:pr-14">
              <div>
                <p className="mf-eyebrow">Getting started</p>
                <p className="mt-1 font-display text-base font-bold text-ink sm:mt-1.5 sm:text-lg">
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
                {hasMeeting ? (
                  <DoneStep title="Run your first meeting" />
                ) : (
                  <div className="flex h-full items-start gap-3 px-4 py-3.5 sm:px-5 sm:py-4">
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
      <Panel className="p-4 sm:p-6">
        <SectionHeader
          title="This billing period"
          description="Credits follow provider cost across transcription, answers, vision, reports, and retries."
          action={
            <Link
              href="/dashboard/usage"
              className="inline-flex items-center gap-1.5 text-[12.5px] font-medium text-ink-secondary transition-colors hover:text-ink sm:text-[13px]"
            >
              Usage detail
              <ArrowUpRight className="size-3.5" />
            </Link>
          }
        />

        <div className="mt-5 flex flex-col items-center gap-6 sm:mt-6 sm:gap-8 lg:flex-row lg:items-center lg:gap-10">
          <AllowanceGauge
            used={creditsUsed}
            limit={creditLimit}
            packCredits={packCredits}
          />

          <dl className="mf-stagger-tight grid w-full flex-1 grid-cols-2 gap-2 sm:gap-x-8 sm:gap-y-5">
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
                  ? `${Math.round(usedShare * 100)}% of limit`
                  : "Unmetered"
              }
            />
            <Figure
              icon={History}
              label="Refills"
              value={resetsAt ? formatDate(resetsAt) : "Monthly"}
              hint="Credits reset monthly"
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
              hint={packExpiryHint(credit, packCredits)}
            />
          </dl>
        </div>

        {nearLimit ? (
          <div className="mt-5 flex flex-col gap-3 rounded-xl border border-warn/25 bg-warn-dim p-3.5 sm:mt-6 sm:flex-row sm:items-center sm:justify-between sm:p-4">
            <p className="text-xs leading-relaxed text-warn sm:text-[13px]">
              You have {Math.round(creditsLeft).toLocaleString()} credits left
              {packCredits > 0 ? " including pack credits" : ""}.
              Sessions stop when they run out.
            </p>
            <Link
              href="/dashboard/billing"
              className="inline-flex h-9 shrink-0 items-center justify-center rounded-full bg-warn px-4 text-xs font-bold text-surface-base transition-opacity hover:opacity-90 active:scale-[0.98]"
            >
              Increase limit
            </Link>
          </div>
        ) : null}
      </Panel>

      <div className="grid gap-5 xl:grid-cols-[minmax(0,1fr)_340px]">
        {/* ── Recent sessions ───────────────────────────────────────────── */}
        <Panel className="p-4 sm:p-5">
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
                  className="inline-flex items-center gap-1 text-[12.5px] font-semibold text-brand-300 transition-colors hover:text-brand-200 sm:text-[13px]"
                >
                  View all
                  <ArrowUpRight className="size-3.5" />
                </Link>
              ) : undefined
            }
          />

          <div className="mt-4 sm:mt-5">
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
                      className="group -mx-1.5 flex items-center gap-3 rounded-xl px-2 py-3 transition-colors hover:bg-white/[0.02] active:bg-white/[0.04] sm:-mx-2 sm:gap-4 sm:px-2.5 sm:py-3.5"
                    >
                      <span className="flex size-9 shrink-0 items-center justify-center rounded-lg border border-hairline-subtle bg-white/[0.03] text-ink-tertiary transition-colors group-hover:border-white/[0.1] group-hover:text-ink-secondary">
                        <MessageSquareText className="size-4" />
                      </span>
                      <div className="min-w-0 flex-1">
                        <div className="flex items-center gap-2">
                          <p className="truncate text-[13px] font-semibold text-ink">
                            {session.meeting_type || "General"}
                          </p>
                          <span className="inline-flex items-center rounded bg-white/[0.04] px-1.5 py-0.5 text-[10.5px] font-medium text-ink-tertiary sm:hidden">
                            {session.duration_minutes ?? 0}m
                          </span>
                        </div>
                        <p className="mt-0.5 truncate text-xs text-ink-tertiary">
                          {session.summary?.trim() ||
                            `${session.question_count ?? 0} questions answered`}
                        </p>
                      </div>
                      <div className="shrink-0 text-right">
                        <p className="hidden tabular text-[13px] text-ink-secondary sm:block">
                          {session.duration_minutes ?? 0}
                          <span className="text-ink-faint"> min</span>
                        </p>
                        <p className="text-xs tabular text-ink-faint">
                          {formatRelative(
                            session.ended_at ?? session.created_at,
                          )}
                        </p>
                      </div>
                    </li>
                  ))}
                </ul>
                {totalMeetingMinutes > 0 ? (
                  <div className="mt-3.5 flex items-center justify-between border-t border-hairline-subtle pt-3 text-xs text-ink-faint sm:mt-4">
                    <p>
                      <span className="tabular font-medium text-ink-tertiary">
                        {totalMeetingMinutes}
                      </span>{" "}
                      minutes across these {sessions.length} sessions.
                    </p>
                    <Link
                      href="/dashboard/sessions"
                      className="font-medium text-brand-300 transition-colors hover:text-brand-200 sm:hidden"
                    >
                      All sessions →
                    </Link>
                  </div>
                ) : null}
              </>
            )}
          </div>
        </Panel>

        {/* ── Aside ─────────────────────────────────────────────────────── */}
        <aside aria-label="Plan and account summary" className="space-y-5">
          {/* Plan first: it is the thing most likely to be acted on. */}
          <Card className="p-4 sm:p-5">
            <p className="mf-eyebrow mb-3 sm:mb-4">Plan</p>
            <div className="flex items-baseline justify-between gap-3">
              <span className="font-display text-xl font-bold text-ink">
                {plan?.name ?? "Free"}
              </span>
              <span className="tabular text-sm font-semibold text-ink-secondary">
                {plan && plan.price_usd_cents > 0
                  ? `${formatMoney(
                      plan.price_usd_cents,
                    )}/mo`
                  : "$0"}
              </span>
            </div>
            <dl className="mt-4 space-y-2.5 text-[13px]">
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
              {subscription?.current_period_end ? (
                <PlanRow
                  label="Renews"
                  value={formatDate(subscription.current_period_end)}
                />
              ) : null}
            </dl>
            <Link
              href="/dashboard/billing"
              className="mt-5 flex h-11 w-full items-center justify-center rounded-full border border-hairline bg-white/[0.04] text-[13px] font-semibold text-ink transition-all hover:bg-white/[0.08] active:scale-[0.98] sm:h-10 sm:rounded-lg"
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
    <div className="flex h-full items-start gap-3 px-4 py-3.5 opacity-60 sm:px-5 sm:py-4">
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
    <div className="rounded-xl border border-white/[0.04] bg-white/[0.02] p-2.5 transition-colors hover:border-white/[0.08] sm:border-0 sm:bg-transparent sm:p-0">
      <dt className="flex items-center gap-1.5 sm:gap-2">
        <Icon className="size-3.5 shrink-0 text-ink-faint" />
        <span className="truncate text-[11.5px] font-medium text-ink-tertiary sm:text-[12.5px]">
          {label}
        </span>
      </dt>
      <dd className="mt-1 sm:mt-2">
        <span className="flex flex-wrap items-baseline gap-1 sm:gap-1.5">
          <span className="tabular font-display text-lg font-bold text-ink sm:text-2xl">
            {value}
          </span>
          {unit ? (
            <span className="text-[11px] font-medium text-ink-tertiary sm:text-[13px]">
              {unit}
            </span>
          ) : null}
        </span>
        <span className="mt-0.5 sm:mt-1 block truncate text-[10.5px] leading-tight text-ink-tertiary sm:text-xs">
          {hint}
        </span>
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
