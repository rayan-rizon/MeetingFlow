import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import {
  ArrowUpRight,
  History,
  MessageSquareText,
  MonitorDown,
  Sparkles,
  SlidersHorizontal,
  Timer,
  Zap,
} from "lucide-react";
import {
  Card,
  EmptyState,
  Meter,
  Panel,
  SectionHeader,
  StatTile,
  StatusPill,
} from "@/components/ui/primitives";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import {
  displayName,
  formatDate,
  formatRelative,
  getAccountSnapshot,
  subscriptionTone,
  type SessionRow,
} from "@/lib/account";
import { createClient } from "@/lib/supabase/server";
import { getReleases } from "@/lib/downloads";

export const metadata: Metadata = {
  title: "Overview",
  robots: { index: false, follow: false },
};

export default async function DashboardOverviewPage() {
  const snapshot = await getAccountSnapshot();
  if (!snapshot) redirect("/sign-in?next=/dashboard");

  const { user, plan, subscription, usage, currency, packCredits } = snapshot;
  const supabase = await createClient();

  const { data: sessionRows } = await supabase
    .from("user_sessions")
    .select(
      "id,meeting_type,question_count,duration_minutes,started_at,ended_at,created_at,summary",
    )
    .eq("user_id", user.id)
    .order("created_at", { ascending: false })
    .limit(5);

  const sessions = (sessionRows ?? []) as SessionRow[];
  const releases = getReleases();

  const creditsUsed = usage?.total_credits ?? 0;
  const requests = usage?.total_requests ?? 0;
  const creditLimit = currency === "BDT"
    ? (plan?.credit_limit_bdt ?? plan?.credit_limit ?? 0)
    : (plan?.credit_limit ?? 0);

  const creditsLeft =
    creditLimit < 0 ? Infinity : Math.max(creditLimit - creditsUsed, 0) + packCredits;
  const nearLimit = creditLimit > 0 && creditsUsed / creditLimit >= 0.8;
  const assistedMinutesLeft = Number.isFinite(creditsLeft)
    ? Math.floor(creditsLeft / 17)
    : null;

  const totalMeetingMinutes = sessions.reduce(
    (sum, s) => sum + (s.duration_minutes ?? 0),
    0,
  );

  return (
    <div className="space-y-8">
      {/* ── Header ──────────────────────────────────────────────────────── */}
      <div className="flex flex-col gap-5 sm:flex-row sm:items-end sm:justify-between">
        <div>
          <p className="mf-eyebrow">
            {new Date().toLocaleDateString("en-US", {
              weekday: "long",
              month: "long",
              day: "numeric",
            })}
          </p>
          <h1 className="mt-2 font-display text-3xl font-bold tracking-tight text-ink">
            Welcome back, {displayName(user).split(" ")[0]}
          </h1>
          <p className="mt-1.5 text-sm text-ink-secondary">
            {subscription?.current_period_end
              ? `Your ${plan?.name ?? "Free"} allowance resets ${formatDate(subscription.current_period_end)}.`
              : "Your allowance resets at the start of each billing period."}
          </p>
        </div>
        <div className="flex items-center gap-2">
          <StatusPill tone={subscriptionTone(subscription?.status)}>
            {subscription?.status ?? "active"}
          </StatusPill>
          <StatusPill tone="brand">{plan?.name ?? "Free"}</StatusPill>
        </div>
      </div>

      {/* ── At a glance ─────────────────────────────────────────────────── */}
      <section
        aria-label="Usage at a glance"
        className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4"
      >
        <StatTile
          label="Credits left"
          value={creditLimit < 0 ? "∞" : Math.round(creditsLeft).toLocaleString()}
          unit={creditLimit < 0 ? undefined : `of ${creditLimit.toLocaleString()}`}
          icon={Zap}
          hint={nearLimit ? "Running low this cycle" : "This billing period"}
        />
        <StatTile
          label="Typical assisted time left"
          value={assistedMinutesLeft === null ? "Flexible" : `~${assistedMinutesLeft}`}
          unit="min"
          icon={Timer}
          hint="AI + two audio lanes + vision + reports"
        />
        <StatTile
          label="AI requests"
          value={requests.toLocaleString()}
          icon={MessageSquareText}
          hint="This billing period"
        />
        <StatTile
          label="Recent meetings"
          value={sessions.length}
          icon={History}
          hint={
            totalMeetingMinutes > 0
              ? `${totalMeetingMinutes} min captured`
              : "No sessions yet"
          }
        />
      </section>

      <div className="grid gap-5 xl:grid-cols-[minmax(0,1fr)_340px]">
        <div className="space-y-5">
          {/* ── Allowance ─────────────────────────────────────────────── */}
          <Panel className="p-5">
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
            <div className="mt-7 grid gap-5 sm:grid-cols-2">
              <Meter
                label="AI credits"
                used={creditsUsed}
                limit={creditLimit}
                icon={Zap}
              />
              <div className="rounded-xl border border-hairline-subtle bg-white/[0.02] p-4">
                <p className="mf-eyebrow">Add-on balance</p>
                <p className="tabular mt-2 text-2xl font-bold text-ink">{packCredits.toFixed(1)}</p>
                <p className="mt-1 text-xs text-ink-tertiary">Non-expiring pack credits</p>
              </div>
            </div>

            {nearLimit ? (
              <div className="mt-5 flex flex-col gap-3 rounded-xl border border-warn/25 bg-warn-dim p-4 sm:flex-row sm:items-center sm:justify-between">
                <p className="text-[13px] text-warn">
                  You have used {Math.round((creditsUsed / creditLimit) * 100)}%
                  of your credits. Sessions stop when the allowance runs out.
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

          {/* ── Recent sessions ───────────────────────────────────────── */}
          <Panel className="p-5">
            <SectionHeader
              eyebrow="History"
              title="Recent sessions"
              action={
                <Link
                  href="/dashboard/sessions"
                  className="inline-flex items-center gap-1.5 text-[13px] font-semibold text-brand-300 transition-colors hover:text-brand-200"
                >
                  View all
                  <ArrowUpRight className="size-3.5" />
                </Link>
              }
            />

            <div className="mt-5">
              {sessions.length === 0 ? (
                <EmptyState
                  icon={History}
                  title="No sessions recorded yet"
                  description="Start a meeting in the desktop app. Once it ends, the session summary appears here."
                  action={
                    <Link
                      href="/download"
                      className="inline-flex h-10 items-center gap-2 rounded-full bg-brand-400 px-5 text-[13px] font-bold text-brand-fg transition-colors hover:bg-brand-300"
                    >
                      <MonitorDown className="size-4" />
                      Get the desktop app
                    </Link>
                  }
                />
              ) : (
                <ul className="divide-y divide-white/[0.05]">
                  {sessions.map((session) => (
                    <li
                      key={session.id}
                      className="flex items-center gap-4 py-3.5 first:pt-0 last:pb-0"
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
              )}
            </div>
          </Panel>
        </div>

        {/* ── Aside ─────────────────────────────────────────────────────── */}
        <aside className="space-y-5">
          {/* Next steps, not an ad: what this account still needs configured. */}
          <Card className="overflow-hidden p-0">
            <div className="border-b border-hairline-subtle bg-white/[0.02] px-5 py-4">
              <p className="mf-eyebrow">Get set up</p>
            </div>
            <ul className="divide-y divide-white/[0.05]">
              <SetupRow
                href="/download"
                icon={<MonitorDown className="size-4" />}
                title="Install the desktop app"
                body="The assistant runs natively on macOS and Windows."
              />
              <SetupRow
                href="/dashboard/setup"
                icon={<SlidersHorizontal className="size-4" />}
                title="Build your context profile"
                body="Resume, role and job description shape every answer."
              />
              <SetupRow
                href="/dashboard/billing"
                icon={<Sparkles className="size-4" />}
                title="Review your plan"
                body="Credits, runtime and model access per tier."
              />
            </ul>
          </Card>

          {/* Downloads */}
          <Card className="p-5">
            <p className="mf-eyebrow mb-4">Desktop builds</p>
            <div className="space-y-2">
              {releases
                .filter((release) => release.id !== "linux")
                .map((release) => {
                  const Icon = release.id === "mac" ? AppleIcon : WindowsIcon;
                  const live = release.status === "live";

                  return live ? (
                    <a
                      key={release.id}
                      href={release.href}
                      className="flex items-center gap-3 rounded-xl border border-hairline-subtle bg-white/[0.02] px-4 py-3 transition-colors hover:border-hairline hover:bg-white/[0.05]"
                    >
                      <Icon className="size-4 shrink-0 text-ink-secondary" />
                      <span className="flex-1 text-[13px] font-semibold text-ink">
                        {release.name}
                      </span>
                      <StatusPill tone="ok">Live</StatusPill>
                    </a>
                  ) : (
                    <div
                      key={release.id}
                      className="flex items-center gap-3 rounded-xl border border-hairline-subtle bg-white/[0.01] px-4 py-3 opacity-60"
                    >
                      <Icon className="size-4 shrink-0 text-ink-faint" />
                      <span className="flex-1 text-[13px] font-semibold text-ink-tertiary">
                        {release.name}
                      </span>
                      <StatusPill tone="neutral">Soon</StatusPill>
                    </div>
                  );
                })}
            </div>
          </Card>

          {/* Plan summary */}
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
                value={creditLimit < 0 ? "Flexible" : `~${Math.floor(creditLimit / 17).toLocaleString()} min`}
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
        </aside>
      </div>
    </div>
  );
}

function SetupRow({
  href,
  icon,
  title,
  body,
}: {
  href: string;
  icon: React.ReactNode;
  title: string;
  body: string;
}) {
  return (
    <li>
      <Link
        href={href}
        className="group flex items-start gap-3 px-5 py-4 transition-colors hover:bg-white/[0.03]"
      >
        <span className="mt-0.5 flex size-8 shrink-0 items-center justify-center rounded-lg border border-hairline-subtle bg-white/[0.03] text-ink-tertiary transition-colors group-hover:text-brand-300">
          {icon}
        </span>
        <span className="min-w-0 flex-1">
          <span className="block text-[13px] font-semibold text-ink">{title}</span>
          <span className="mt-0.5 block text-xs leading-relaxed text-ink-tertiary">
            {body}
          </span>
        </span>
        <ArrowUpRight className="mt-1 size-3.5 shrink-0 text-ink-faint transition-transform group-hover:-translate-y-0.5 group-hover:translate-x-0.5" />
      </Link>
    </li>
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
