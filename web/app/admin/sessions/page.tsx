import type { Metadata } from "next";
import Link from "next/link";
import { History, Layers } from "lucide-react";
import { HourLoad } from "@/components/console/charts";
import {
  Blank,
  Chip,
  Deck,
  DeckHeader,
  MICRO,
  MUTED,
  Meter,
  NUM,
  PageHead,
  Pagination,
  Rail,
  RailCell,
  WindowPicker,
  compact,
  num,
} from "@/components/console/kit";
import {
  getHourlyActivity,
  getMeetingBreakdown,
  parseWindow,
  requireAdmin,
} from "@/lib/admin";
import { createClient } from "@/lib/supabase/server";
import { requireSupabaseData } from "@/lib/supabase/result";
import { cn } from "@/lib/utils";
import { AccountLog, type AccountSessionRow } from "./account-log";

export const metadata: Metadata = { title: "Sessions" };
export const dynamic = "force-dynamic";

/** Accounts per page, not meetings — the log groups by person. */
const PAGE_SIZE = 40;

/** How many of an account's meetings the expanded row carries. */
const RECENT_PER_ACCOUNT = 8;

export default async function AdminSessionsPage({
  searchParams,
}: {
  searchParams: Promise<{ page?: string; days?: string; type?: string }>;
}) {
  await requireAdmin();

  const params = await searchParams;
  const days = parseWindow(params.days);
  const typeFilter = params.type?.trim() || null;
  const page = Math.max(Number.parseInt(params.page ?? "1", 10) || 1, 1);
  const from = (page - 1) * PAGE_SIZE;

  const supabase = await createClient();

  // The grouping, the totals and the profile join all happen in
  // `admin_session_accounts`. Doing it here instead would mean aggregating a
  // page of rows, and per-page totals change as you paginate — the whole point
  // of the account row is that its numbers cover everything that account did.
  const [accountsResult, accountCountResult, meetings, hourly] =
    await Promise.all([
      supabase.rpc("admin_session_accounts", {
        p_type: typeFilter,
        p_limit: PAGE_SIZE,
        p_offset: from,
        p_recent: RECENT_PER_ACCOUNT,
      }),
      supabase.rpc("admin_session_account_count", { p_type: typeFilter }),
      getMeetingBreakdown(days),
      getHourlyActivity(days),
    ]);

  const accountRows = requireSupabaseData(
    accountsResult,
    "load admin session accounts",
  );
  const accountCount = requireSupabaseData(
    accountCountResult,
    "load admin session account count",
  );

  // PostgREST serialises `numeric` and `bigint` as strings so no precision is
  // lost in JSON. They are display figures here, well inside float range, and
  // the component formats them — so coerce once, at the boundary, rather than
  // letting a string reach a `.toFixed()` call.
  const accounts = (accountRows ?? []).map((row: Record<string, unknown>) => ({
    ...row,
    meetings: Number(row.meetings ?? 0),
    questions: Number(row.questions ?? 0),
    minutes: Number(row.minutes ?? 0),
    avg_minutes: row.avg_minutes === null ? null : Number(row.avg_minutes),
    density: row.density === null ? null : Number(row.density),
    recent: (row.recent ?? []) as AccountSessionRow["recent"],
  })) as AccountSessionRow[];
  const accountTotal = Number(accountCount ?? 0);
  const pageCount = Math.max(Math.ceil(accountTotal / PAGE_SIZE), 1);

  // Still shown in the header as the all-time meeting count, which is a
  // different figure from the number of accounts the log now pages through.
  const meetingTotalResult = await supabase
    .from("user_sessions")
    .select("id", { count: "exact", head: true });
  requireSupabaseData(meetingTotalResult, "load admin session total");
  const total = meetingTotalResult.count ?? 0;

  const windowSessions = meetings.reduce(
    (sum, row) => sum + Number(row.sessions),
    0,
  );
  const windowMinutes = meetings.reduce(
    (sum, row) => sum + Number(row.total_minutes),
    0,
  );
  const windowUsers = Math.max(...meetings.map((row) => Number(row.users)), 0);
  const meetingMax = Math.max(
    ...meetings.map((row) => Number(row.sessions)),
    0,
  );
  const avgMinutes = windowSessions > 0 ? windowMinutes / windowSessions : 0;

  const hrefFor = (next: number) => {
    const search = new URLSearchParams();
    if (typeFilter) search.set("type", typeFilter);
    if (days !== 30) search.set("days", String(days));
    search.set("page", String(next));
    return `/admin/sessions?${search.toString()}`;
  };

  return (
    <div className="space-y-4">
      <PageHead
        eyebrow={`${total.toLocaleString()} recorded all time`}
        title="Sessions"
        description="Completed meetings across every account. Transcript content is never stored — only these counters."
      >
        <WindowPicker days={days} basePath="/admin/sessions" />
      </PageHead>

      <Rail className="lg:grid-cols-4">
        <RailCell
          label={`Meetings · ${days}d`}
          value={compact(windowSessions)}
          sub={`${compact(total)} since launch`}
          tip="Sessions the desktop app reported as finished inside the window."
        />
        <RailCell
          label="Time in meetings"
          value={num(windowMinutes)}
          unit="min"
          sub={`${num(avgMinutes, 1)} min average length`}
          tip="Total wall-clock minutes users spent in assisted meetings."
        />
        <RailCell
          label="Distinct users"
          value={num(windowUsers)}
          sub={
            windowUsers > 0
              ? `${num(windowSessions / windowUsers, 1)} meetings each`
              : "no meetings in this window"
          }
          tip="Accounts that completed at least one meeting in the window."
        />
        <RailCell
          label="Meeting types"
          value={num(meetings.length)}
          sub={meetings[0] ? `${meetings[0].meeting_type} leads` : "none yet"}
          tip="Distinct meeting types selected. The type steers which context the assistant leans on."
        />
      </Rail>

      <div className="grid grid-cols-12 gap-4">
        <Deck className="col-span-12 lg:col-span-5">
          <DeckHeader
            label={`Mix · ${days}d`}
            tone="info"
            title="What people meet about"
            note="Select a type to filter the log below."
          >
            {typeFilter ? (
              <Link
                href={
                  days === 30
                    ? "/admin/sessions"
                    : `/admin/sessions?days=${days}`
                }
                className={cn(MICRO, "text-brand-300 hover:text-brand-200")}
              >
                Clear →
              </Link>
            ) : null}
          </DeckHeader>
          {meetings.length === 0 ? (
            <Blank icon={Layers} title="No meetings in this window">
              Every meeting carries a type; the mix appears here.
            </Blank>
          ) : (
            <div className="space-y-1.5 p-4">
              {meetings.map((row) => {
                const search = new URLSearchParams();
                search.set("type", row.meeting_type);
                if (days !== 30) search.set("days", String(days));
                const active = typeFilter === row.meeting_type;

                return (
                  <Link
                    key={row.meeting_type}
                    href={`/admin/sessions?${search.toString()}`}
                    className={cn(
                      "block rounded-md transition-opacity",
                      typeFilter && !active && "opacity-50 hover:opacity-100",
                    )}
                  >
                    <Meter
                      label={
                        <span className="flex items-center gap-1.5">
                          {row.meeting_type}
                          {active ? <Chip tone="brand">filtered</Chip> : null}
                        </span>
                      }
                      pct={
                        meetingMax > 0
                          ? (Number(row.sessions) / meetingMax) * 100
                          : 0
                      }
                      tone="info"
                      value={num(Number(row.sessions))}
                      trailing={
                        <span
                          className={cn(NUM, "shrink-0 text-[10px]", MUTED)}
                        >
                          {row.users} {row.users === 1 ? "user" : "users"} ·{" "}
                          {row.avg_minutes}m · {row.avg_questions}q
                        </span>
                      }
                    />
                  </Link>
                );
              })}
            </div>
          )}
        </Deck>

        <Deck className="col-span-12 lg:col-span-7">
          <DeckHeader
            label={`Load by hour · ${days}d`}
            title="When meetings happen"
            note="Completed meetings by hour, UTC. Amber is the peak."
          />
          <div className="p-4">
            <HourLoad data={hourly} primary="sessions" />
          </div>
        </Deck>
      </div>

      <Deck className="overflow-hidden">
        <DeckHeader
          label="Log"
          title={
            typeFilter
              ? `Accounts running ${typeFilter} meetings`
              : "By account"
          }
          note="One row per person, most recently active first. Expand a row for their meetings."
        >
          <span className={cn(NUM, "text-[12px] font-semibold", MUTED)}>
            {accountTotal.toLocaleString()}
          </span>
        </DeckHeader>

        {accounts.length === 0 ? (
          <Blank icon={History} title="No sessions recorded">
            {typeFilter
              ? `No meetings of type "${typeFilter}" have been recorded yet.`
              : "Sessions appear here once users finish meetings in the desktop app."}
          </Blank>
        ) : (
          <>
            <AccountLog rows={accounts} recentCap={RECENT_PER_ACCOUNT} />

            <Pagination
              page={page}
              pageCount={pageCount}
              hrefFor={hrefFor}
              total={accountTotal}
              unit="accounts"
            />
          </>
        )}
      </Deck>
    </div>
  );
}
