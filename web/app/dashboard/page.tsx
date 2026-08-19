import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import {
  ArrowUpRight,
  Check,
  History,
  MessageSquareText,
  MonitorDown,
  Sparkles,
  SlidersHorizontal,
  Timer,
  Zap,
} from "lucide-react";
import { AllowanceGauge } from "@/components/app/allowance-gauge";
import {
  Card,
  EmptyState,
  Panel,
  SectionHeader,
  StatusPill,
} from "@/components/ui/primitives";
import {
  assistedMinutes,
  displayName,
  formatDate,
  formatRelative,
  getAccountSnapshot,
  subscriptionTone,
  type SessionRow,
} from "@/lib/account";
import { createClient } from "@/lib/supabase/server";
import { cn } from "@/lib/utils";

export const metadata: Metadata = {
  title: "Overview",
  robots: { index: false, follow: false },
};

export default async function DashboardOverviewPage() {
  const snapshot = await getAccountSnapshot();
  if (!snapshot) redirect("/sign-in?next=/dashboard");

  const { user, plan, subscription, usage, currency, packCredits } = snapshot;
  const supabase = await createClient();

  const [{ data: sessionRows, count: sessionCount }, { count: profileCount }] =
    await Promise.all([
      supabase
        .from("user_sessions")
        .select(
          "id,meeting_type,question_count,duration_minutes,started_at,ended_at,created_at,summary",
          { count: "exact" },
        )
        .eq("user_id", user.id)
        .order("created_at", { ascending: false })
        .limit(5),
      supabase
        .from("user_setup_profiles")
        .select("user_id", { count: "exact", head: true })
        .eq("user_id", user.id),
    ]);

  const sessions = (sessionRows ?? []) as SessionRow[];

  const creditsUsed = usage?.total_credits ?? 0;
  const requests = usage?.total_requests ?? 0;
  const creditLimit =
    currency === "BDT"
      ? (plan?.credit_limit_bdt ?? plan?.credit_limit ?? 0)
      : (plan?.credit_limit ?? 0);

  const creditsLeft =
    creditLimit < 0
      ? Infinity
      : Math.max(creditLimit - creditsUsed, 0) + packCredits;
  const usedShare = creditLimit > 0 ? creditsUsed / creditLimit : 0;
  const nearLimit = creditLimit > 0 && usedShare >= 0.8;
  const minutesLeft = assistedMinutes(creditsLeft);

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
  const hasProfile = (profileCount ?? 0) > 0;
  const hasSession = totalSessions > 0;
  const hasUsage = requests > 0 || creditsUsed > 0;
  // Sessions can only be produced by the desktop app, so either signal proves
  // it is installed — there is nothing else to detect it with.
  const hasApp = hasSession || hasUsage;

  const steps: {
    key: string;
    done: boolean;
    href: string | null;
    icon: React.ComponentType<{ className?: string }>;
    title: string;
    body: string;
  }[] = [
    {
      key: "app",
      done: hasApp,
      href: "/download",
      icon: MonitorDown,
      title: "Install the desktop app",
      body: "The assistant runs natively on macOS and Windows.",
    },
    {
      key: "profile",
      done: hasProfile,
      href: "/dashboard/setup",
      icon: SlidersHorizontal,
      title: "Build your context profile",
      body: "Your resume, role and job description shape every answer.",
    },
    {
      key: "meeting",
      done: hasSession,
      // No href: this one is done in the desktop app, not on the web. Linking
      // it to /download would be the third install prompt on one screen.
      href: null,
      icon: MessageSquareText,
      title: "Run your first meeting",
      body: "Start a session in the app; the summary lands here.",
    },
  ];

  const doneCount = steps.filter((step) => step.done).length;

  /*
   * Shown to new accounts only.
   *
   * Gating on "all three steps done" meant a long-standing customer who never
   * filled in a context profile kept being shown a getting-started checklist
   * for the rest of their life. The test is instead whether the account has
   * ever actually used the product — a completed meeting, or any request at
   * all. Past that point it is not getting started, whatever is still
   * unticked, and the profile nudge moves to the aside where it does not imply
   * the product is unfinished.
   */
  const showGettingStarted = !hasSession && !hasUsage;

  return (
    <div className="mf-stagger space-y-6">
      {/* ── Header ──────────────────────────────────────────────────────── */}
      <div className="flex flex-col gap-5 sm:flex-row sm:items-end sm:justify-between">
        <div>
          <p className="mf-eyebrow">
            {subscription?.current_period_end
              ? `Resets ${formatDate(subscription.current_period_end)}`
              : "Resets each billing period"}
          </p>
          <h1 className="mt-2 font-display text-3xl font-bold tracking-tight text-ink">
            Welcome back, {displayName(user).split(" ")[0]}
          </h1>
          <p className="mt-1.5 text-sm text-ink-secondary">
            {hasSession
              ? `You have run ${totalSessions.toLocaleString()} ${totalSessions === 1 ? "meeting" : "meetings"} with Meeting Flow.`
              : hasUsage
                ? "Your allowance and recent activity are below."
                : "A couple of things left before your first assisted meeting."}
          </p>
        </div>
        <div className="flex items-center gap-2">
          <StatusPill tone={subscriptionTone(subscription?.status)}>
            {subscription?.status ?? "active"}
          </StatusPill>
          <StatusPill tone="brand">{plan?.name ?? "Free"}</StatusPill>
        </div>
      </div>

      {/* ── Getting started. Present only until it is finished. ──────────── */}
      {showGettingStarted ? (
        <Panel className="overflow-hidden p-0">
          <div className="flex flex-wrap items-center justify-between gap-4 border-b border-hairline-subtle px-5 py-4">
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

          <ul className="mf-stagger-tight grid sm:grid-cols-3">
            {steps.map((step, index) => {
              const Icon = step.icon;
              return (
                <li
                  key={step.key}
                  className={cn(
                    "border-hairline-subtle",
                    index > 0 && "border-t sm:border-l sm:border-t-0",
                  )}
                >
                  {step.done ? (
                    <div className="flex h-full items-start gap-3 px-5 py-4 opacity-60">
                      <span className="mt-0.5 flex size-8 shrink-0 items-center justify-center rounded-lg border border-ok/30 bg-ok-dim text-ok">
                        <Check className="size-4" />
                      </span>
                      <span className="min-w-0">
                        <span className="block text-[13px] font-semibold text-ink line-through decoration-ink-faint">
                          {step.title}
                        </span>
                        <span className="mt-0.5 block text-xs text-ink-tertiary">
                          Done
                        </span>
                      </span>
                    </div>
                  ) : step.href ? (
                    <Link
                      href={step.href}
                      className="group flex h-full items-start gap-3 px-5 py-4 transition-colors hover:bg-white/[0.03]"
                    >
                      <span className="mt-0.5 flex size-8 shrink-0 items-center justify-center rounded-lg border border-hairline-subtle bg-white/[0.03] text-ink-tertiary transition-colors group-hover:border-brand-400/40 group-hover:text-brand-300">
                        <Icon className="size-4" />
                      </span>
                      <span className="min-w-0 flex-1">
                        <span className="flex items-center gap-1.5 text-[13px] font-semibold text-ink">
                          {step.title}
                          <ArrowUpRight className="size-3.5 shrink-0 text-ink-faint transition-transform group-hover:-translate-y-0.5 group-hover:translate-x-0.5" />
                        </span>
                        <span className="mt-0.5 block text-xs leading-relaxed text-ink-tertiary">
                          {step.body}
                        </span>
                      </span>
                    </Link>
                  ) : (
                    <div className="flex h-full items-start gap-3 px-5 py-4">
                      <span className="mt-0.5 flex size-8 shrink-0 items-center justify-center rounded-lg border border-hairline-subtle bg-white/[0.03] text-ink-faint">
                        <Icon className="size-4" />
                      </span>
                      <span className="min-w-0 flex-1">
                        <span className="block text-[13px] font-semibold text-ink">
                          {step.title}
                        </span>
                        <span className="mt-0.5 block text-xs leading-relaxed text-ink-tertiary">
                          {step.body}
                        </span>
                      </span>
                    </div>
                  )}
                </li>
              );
            })}
          </ul>
        </Panel>
      ) : null}

      {/* ── Allowance. The gauge is the answer; the rows are the detail. ── */}
      <Panel className="p-5 sm:p-6">
        <SectionHeader
          eyebrow="Allowance"
          title="This billing period"
          description="Credits follow provider cost across transcription, answers, vision, reports, and retries."
          action={
            <Link
              href="/dashboard/usage"
              className="inline-flex items-center gap-1.5 text-[13px] font-semibold text-brand-300 transition-colors hover:text-brand-200"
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
          />

          <dl className="mf-stagger-tight grid w-full flex-1 gap-x-8 gap-y-5 sm:grid-cols-2">
            <Figure
              icon={Timer}
              label="Typical assisted time left"
              value={minutesLeft === null ? "Flexible" : `~${minutesLeft.toLocaleString()}`}
              unit={minutesLeft === null ? undefined : "min"}
              hint="AI, two audio lanes, vision and reports together"
            />
            <Figure
              icon={Zap}
              label="Credits used"
              value={Math.round(creditsUsed).toLocaleString()}
              unit={creditLimit < 0 ? undefined : `of ${creditLimit.toLocaleString()}`}
              hint={
                creditLimit > 0
                  ? `${Math.round(usedShare * 100)}% of this period's allowance`
                  : "Unmetered on this plan"
              }
            />
            <Figure
              icon={MessageSquareText}
              label="AI requests"
              value={requests.toLocaleString()}
              hint="This billing period"
            />
            <Figure
              icon={Sparkles}
              label="Add-on balance"
              value={packCredits.toFixed(1)}
              hint="Non-expiring pack credits, spent first"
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
            eyebrow="History"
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
                          {formatRelative(session.ended_at ?? session.created_at)}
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
        <aside className="space-y-5">
          {/* Plan first: it is the thing most likely to be acted on. */}
          <Card className="p-5">
            <p className="mf-eyebrow mb-4">Plan</p>
            <div className="flex items-baseline justify-between gap-3">
              <span className="font-display text-xl font-bold text-ink">
                {plan?.name ?? "Free"}
              </span>
              <span className="tabular text-sm text-ink-secondary">
                {plan && plan.price_usd_cents > 0
                  ? `$${(plan.price_usd_cents / 100).toFixed(2)}/mo`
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
                label="Typical assisted time"
                value={
                  creditLimit < 0
                    ? "Flexible"
                    : `~${(assistedMinutes(creditLimit) ?? 0).toLocaleString()} min`
                }
              />
              {plan?.max_languages ? (
                <PlanRow label="Languages" value={String(plan.max_languages)} />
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
              {plan && plan.price_usd_cents > 0 ? "Manage plan" : "Compare plans"}
            </Link>
          </Card>

          {/* A shortcut for established accounts; a nag for new ones, who are
              already being asked for this in the checklist above. */}
          {!showGettingStarted ? (
            <Card className="p-5">
              <p className="mf-eyebrow mb-4">Tune your answers</p>
              <p className="text-[13px] leading-relaxed text-ink-tertiary">
                {hasProfile
                  ? "Answers are grounded in your context profile. Keeping the role and job description current is the biggest lever on answer quality."
                  : "You have not built a context profile yet. Adding your resume, role and job description is the biggest lever on answer quality."}
              </p>
              <Link
                href="/dashboard/setup"
                className="mt-4 flex h-10 w-full items-center justify-center gap-2 rounded-lg border border-hairline bg-white/[0.04] text-[13px] font-semibold text-ink transition-colors hover:bg-white/[0.08]"
              >
                <SlidersHorizontal className="size-4" />
                Edit context profile
              </Link>
            </Card>
          ) : null}
        </aside>
      </div>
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
        <span className="mf-eyebrow">{label}</span>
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
