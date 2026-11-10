import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { History } from "lucide-react";
import {
  Blank,
  Cell,
  Deck,
  DeckHeader,
  Grid,
  MUTED,
  NUM,
  PageHead,
  Pagination,
  Rail,
  RailCell,
  Row,
  ago,
  compact,
  num,
  shortDate,
} from "@/components/console/kit";
import { getAccountSnapshot, type SessionRow } from "@/lib/account";
import { createClient } from "@/lib/supabase/server";
import { requireSupabaseData } from "@/lib/supabase/result";
import { cn } from "@/lib/utils";

export const metadata: Metadata = {
  title: "Sessions",
  robots: { index: false, follow: false },
};

const PAGE_SIZE = 30;

export default async function SessionsPage({
  searchParams,
}: {
  searchParams: Promise<{ page?: string }>;
}) {
  const snapshot = await getAccountSnapshot();
  if (!snapshot) redirect("/sign-in?next=/dashboard/sessions");

  const { page: pageParam } = await searchParams;
  const page = Math.max(Number.parseInt(pageParam ?? "1", 10) || 1, 1);
  const from = (page - 1) * PAGE_SIZE;

  const supabase = await createClient();
  const result = await supabase
    .from("user_sessions")
    .select(
      "id,meeting_type,question_count,duration_minutes,started_at,ended_at,created_at,summary",
      { count: "exact" },
    )
    .eq("user_id", snapshot.user.id)
    .order("created_at", { ascending: false })
    .range(from, from + PAGE_SIZE - 1);

  const sessions = (requireSupabaseData(result, "load session history") ??
    []) as SessionRow[];
  const total = result.count ?? 0;
  const pageCount = Math.max(Math.ceil(total / PAGE_SIZE), 1);

  const minutes = sessions.reduce(
    (sum, s) => sum + (s.duration_minutes ?? 0),
    0,
  );
  const questions = sessions.reduce(
    (sum, s) => sum + (s.question_count ?? 0),
    0,
  );
  const types = new Set(sessions.map((s) => s.meeting_type || "General"));
  const avgMinutes = sessions.length ? minutes / sessions.length : 0;

  return (
    <div className="mf-stagger space-y-4">
      <PageHead
        eyebrow="History"
        title="Sessions"
        description="Every completed meeting the desktop app has synced to your account. Transcript content is never stored — only these counters and the summary the app wrote."
      />

      <Rail className="lg:grid-cols-4">
        <RailCell
          label="Total sessions"
          value={compact(total)}
          sub={
            pageCount > 1
              ? `showing ${sessions.length} on this page`
              : "all time"
          }
        />
        <RailCell
          label="Minutes on this page"
          value={num(minutes)}
          unit="min"
          sub={`${num(avgMinutes, 1)} min average length`}
        />
        <RailCell
          label="Questions on this page"
          value={num(questions)}
          sub={
            sessions.length
              ? `${num(questions / sessions.length, 1)} per meeting`
              : "none yet"
          }
        />
        <RailCell
          label="Meeting types"
          value={num(types.size)}
          sub={sessions[0]?.meeting_type || "none yet"}
        />
      </Rail>

      <Deck className="overflow-hidden">
        <DeckHeader title="Every meeting" note="Newest first.">
          <span className={cn(NUM, "text-[12px] font-semibold", MUTED)}>
            {total.toLocaleString()}
          </span>
        </DeckHeader>

        {sessions.length === 0 ? (
          <Blank icon={History} title="Nothing here yet">
            Sessions appear once you finish a meeting in the desktop app with
            your account signed in.
          </Blank>
        ) : (
          <>
            <Grid
              minWidth={760}
              columns={[
                { key: "type", label: "Meeting" },
                { key: "summary", label: "Summary" },
                { key: "questions", label: "Questions", align: "right" },
                { key: "duration", label: "Duration", align: "right" },
                { key: "rate", label: "Per 10 min", align: "right" },
                { key: "when", label: "Ended", align: "right" },
              ]}
            >
              {sessions.map((session) => {
                const mins = session.duration_minutes ?? 0;
                const asked = session.question_count ?? 0;
                // Density says more about how hard the assistant worked than a
                // raw count: three questions in five minutes and three in an
                // hour are not the same meeting.
                const density = mins > 0 ? (asked / mins) * 10 : null;

                return (
                  <Row key={session.id} className="mf-row-nudge">
                    <Cell className="min-w-0 max-w-[200px] font-semibold text-ink">
                      <span className="block truncate" title={session.meeting_type || "General"}>
                        {session.meeting_type || "General"}
                      </span>
                    </Cell>
                    <Cell className="min-w-0 max-w-sm">
                      <span
                        className="line-clamp-1 text-ink-tertiary"
                        title={session.summary?.trim() || undefined}
                      >
                        {session.summary?.trim() || "—"}
                      </span>
                    </Cell>
                    <Cell align="right" className={NUM}>
                      {asked}
                    </Cell>
                    <Cell align="right" className={NUM}>
                      {mins} min
                    </Cell>
                    <Cell align="right" className={cn(NUM, "text-ink-faint")}>
                      {density === null ? "—" : density.toFixed(1)}
                    </Cell>
                    <Cell align="right">
                      <span className={cn(NUM, "block text-ink-secondary")}>
                        {ago(session.ended_at ?? session.created_at)}
                      </span>
                      <span
                        className={cn(NUM, "block text-[10px] text-ink-faint")}
                      >
                        {shortDate(session.ended_at ?? session.created_at)}
                      </span>
                    </Cell>
                  </Row>
                );
              })}
            </Grid>

            <Pagination
              page={page}
              pageCount={pageCount}
              hrefFor={(next) => `/dashboard/sessions?page=${next}`}
              total={total}
              unit={total === 1 ? "meeting" : "meetings"}
            />
          </>
        )}
      </Deck>
    </div>
  );
}
