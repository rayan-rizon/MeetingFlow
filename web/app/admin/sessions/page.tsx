import type { Metadata } from "next";
import Link from "next/link";
import { History, Layers } from "lucide-react";
import { HourLoad } from "@/components/console/charts";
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
  PageHead,
  Pagination,
  Rail,
  RailCell,
  Row,
  WindowPicker,
  ago,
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
import { cn } from "@/lib/utils";

export const metadata: Metadata = { title: "Sessions" };
export const dynamic = "force-dynamic";

const PAGE_SIZE = 40;

type SessionRow = {
  id: string;
  user_id: string;
  meeting_type: string | null;
  question_count: number | null;
  duration_minutes: number | null;
  started_at: string | null;
  ended_at: string | null;
  created_at: string | null;
};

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

  let query = supabase
    .from("user_sessions")
    .select(
      "id,user_id,meeting_type,question_count,duration_minutes,started_at,ended_at,created_at",
      { count: "exact" },
    )
    .order("created_at", { ascending: false })
    .range(from, from + PAGE_SIZE - 1);

  if (typeFilter) query = query.eq("meeting_type", typeFilter);

  const [{ data, count }, meetings, hourly] = await Promise.all([
    query,
    getMeetingBreakdown(days),
    getHourlyActivity(days),
  ]);

  const rows = (data ?? []) as SessionRow[];
  const total = count ?? 0;
  const pageCount = Math.max(Math.ceil(total / PAGE_SIZE), 1);

  // The profile lookup is a second round trip rather than a join because
  // `user_sessions` has no FK PostgREST can embed through to `profiles`, and a
  // page of 40 ids is a cheap `in` filter.
  const userIds = [...new Set(rows.map((row) => row.user_id))];
  const { data: profileRows } = userIds.length
    ? await supabase
        .from("profiles")
        .select("id,email,full_name")
        .in("id", userIds)
    : { data: [] };

  const profiles = new Map(
    (profileRows ?? []).map((profile) => [
      profile.id as string,
      profile as { id: string; email: string | null; full_name: string | null },
    ]),
  );

  const windowSessions = meetings.reduce(
    (sum, row) => sum + Number(row.sessions),
    0,
  );
  const windowMinutes = meetings.reduce(
    (sum, row) => sum + Number(row.total_minutes),
    0,
  );
  const windowUsers = Math.max(...meetings.map((row) => Number(row.users)), 0);
  const meetingMax = Math.max(...meetings.map((row) => Number(row.sessions)), 0);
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
                href={days === 30 ? "/admin/sessions" : `/admin/sessions?days=${days}`}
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
                        <span className={cn(NUM, "shrink-0 text-[10px]", MUTED)}>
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
            note="Request volume by hour, UTC. Amber is the peak."
          />
          <div className="p-4">
            <HourLoad data={hourly} />
          </div>
        </Deck>
      </div>

      <Deck className="overflow-hidden">
        <DeckHeader
          label="Log"
          title={typeFilter ? `${typeFilter} meetings` : "Every meeting"}
          note="Newest first."
        >
          <span className={cn(NUM, "text-[12px] font-semibold", MUTED)}>
            {total.toLocaleString()}
          </span>
        </DeckHeader>

        {rows.length === 0 ? (
          <Blank icon={History} title="No sessions recorded">
            {typeFilter
              ? `No meetings of type "${typeFilter}" have been recorded yet.`
              : "Sessions appear here once users finish meetings in the desktop app."}
          </Blank>
        ) : (
          <>
            <Grid
              minWidth={680}
              columns={[
                { key: "type", label: "Meeting" },
                { key: "user", label: "Account" },
                { key: "questions", label: "Questions", align: "right" },
                { key: "duration", label: "Duration", align: "right" },
                { key: "rate", label: "Per 10 min", align: "right" },
                { key: "when", label: "When", align: "right" },
              ]}
            >
              {rows.map((row) => {
                const profile = profiles.get(row.user_id);
                const minutes = row.duration_minutes ?? 0;
                const questions = row.question_count ?? 0;
                // Question density says more about how hard the assistant was
                // working than a raw count does — a 3-question 60-minute
                // meeting and a 3-question 5-minute one are not the same event.
                const density = minutes > 0 ? (questions / minutes) * 10 : null;

                return (
                  <Row key={row.id}>
                    <Cell className="font-semibold text-ink">
                      {row.meeting_type || "General"}
                    </Cell>
                    <Cell className="max-w-[220px]">
                      <Link
                        href={`/admin/users/${row.user_id}`}
                        className="block truncate transition-colors hover:text-brand-300"
                      >
                        {profile?.full_name || profile?.email || (
                          <span className={cn(NUM, "text-ink-faint")}>
                            {row.user_id.slice(0, 8)}…
                          </span>
                        )}
                      </Link>
                    </Cell>
                    <Cell align="right" className={NUM}>
                      {questions}
                    </Cell>
                    <Cell align="right" className={NUM}>
                      {minutes} min
                    </Cell>
                    <Cell align="right" className={cn(NUM, "text-ink-faint")}>
                      {density === null ? "—" : density.toFixed(1)}
                    </Cell>
                    <Cell align="right" className={cn(NUM, "text-ink-faint")}>
                      {ago(row.created_at)}
                    </Cell>
                  </Row>
                );
              })}
            </Grid>

            <Pagination
              page={page}
              pageCount={pageCount}
              hrefFor={hrefFor}
              total={total}
              unit="meetings"
            />
          </>
        )}
      </Deck>
    </div>
  );
}
