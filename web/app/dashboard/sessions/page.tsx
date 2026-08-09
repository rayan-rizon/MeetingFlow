import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { ChevronLeft, ChevronRight, History, MonitorDown } from "lucide-react";
import {
  DataTable,
  EmptyState,
  Panel,
  SectionHeader,
  StatTile,
  Td,
} from "@/components/ui/primitives";
import {
  formatDate,
  formatRelative,
  getAccountSnapshot,
  type SessionRow,
} from "@/lib/account";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = {
  title: "Sessions",
  robots: { index: false, follow: false },
};

const PAGE_SIZE = 20;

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
  const { data, count } = await supabase
    .from("user_sessions")
    .select(
      "id,meeting_type,question_count,duration_minutes,started_at,ended_at,created_at,summary",
      { count: "exact" },
    )
    .eq("user_id", snapshot.user.id)
    .order("created_at", { ascending: false })
    .range(from, from + PAGE_SIZE - 1);

  const sessions = (data ?? []) as SessionRow[];
  const total = count ?? 0;
  const pageCount = Math.max(Math.ceil(total / PAGE_SIZE), 1);

  const totalMinutes = sessions.reduce(
    (sum, s) => sum + (s.duration_minutes ?? 0),
    0,
  );
  const totalQuestions = sessions.reduce(
    (sum, s) => sum + (s.question_count ?? 0),
    0,
  );

  return (
    <div className="space-y-6">
      <SectionHeader
        eyebrow="History"
        title="Sessions"
        description="Every completed meeting the desktop app has synced to your account."
      />

      <div className="grid gap-4 sm:grid-cols-3">
        <StatTile label="Total sessions" value={total.toLocaleString()} />
        <StatTile
          label="Minutes on this page"
          value={totalMinutes.toLocaleString()}
          unit="min"
        />
        <StatTile
          label="Questions on this page"
          value={totalQuestions.toLocaleString()}
        />
      </div>

      <Panel className="overflow-hidden p-0">
        {sessions.length === 0 ? (
          <div className="p-5">
            <EmptyState
              icon={History}
              title="Nothing here yet"
              description="Sessions appear once you finish a meeting in the desktop app with your account signed in."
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
          </div>
        ) : (
          <>
            <DataTable
              columns={[
                { key: "type", label: "Meeting" },
                { key: "summary", label: "Summary" },
                { key: "questions", label: "Questions", align: "right" },
                { key: "duration", label: "Duration", align: "right" },
                { key: "when", label: "Ended", align: "right" },
              ]}
            >
              {sessions.map((session) => (
                <tr
                  key={session.id}
                  className="transition-colors hover:bg-white/[0.02]"
                >
                  <Td className="font-semibold text-ink">
                    {session.meeting_type || "General"}
                  </Td>
                  <Td className="max-w-md">
                    <span className="line-clamp-1 text-ink-tertiary">
                      {session.summary?.trim() || "—"}
                    </span>
                  </Td>
                  <Td align="right" className="tabular">
                    {session.question_count ?? 0}
                  </Td>
                  <Td align="right" className="tabular">
                    {session.duration_minutes ?? 0} min
                  </Td>
                  <Td align="right">
                    <span title={formatDate(session.ended_at ?? session.created_at)}>
                      {formatRelative(session.ended_at ?? session.created_at)}
                    </span>
                  </Td>
                </tr>
              ))}
            </DataTable>

            {pageCount > 1 ? (
              <div className="flex items-center justify-between border-t border-hairline-subtle px-4 py-3">
                <p className="text-xs text-ink-tertiary">
                  Page <span className="tabular">{page}</span> of{" "}
                  <span className="tabular">{pageCount}</span> ·{" "}
                  <span className="tabular">{total}</span> sessions
                </p>
                <div className="flex items-center gap-2">
                  <PagerLink
                    href={`/dashboard/sessions?page=${page - 1}`}
                    disabled={page <= 1}
                    label="Previous"
                  >
                    <ChevronLeft className="size-4" />
                  </PagerLink>
                  <PagerLink
                    href={`/dashboard/sessions?page=${page + 1}`}
                    disabled={page >= pageCount}
                    label="Next"
                  >
                    <ChevronRight className="size-4" />
                  </PagerLink>
                </div>
              </div>
            ) : null}
          </>
        )}
      </Panel>
    </div>
  );
}

function PagerLink({
  href,
  disabled,
  label,
  children,
}: {
  href: string;
  disabled: boolean;
  label: string;
  children: React.ReactNode;
}) {
  const className =
    "flex size-8 items-center justify-center rounded-lg border border-hairline bg-white/[0.03] text-ink-secondary transition-colors";

  if (disabled) {
    return (
      <span
        aria-disabled="true"
        aria-label={label}
        className={`${className} pointer-events-none opacity-40`}
      >
        {children}
      </span>
    );
  }

  return (
    <Link href={href} aria-label={label} className={`${className} hover:bg-white/[0.08] hover:text-ink`}>
      {children}
    </Link>
  );
}
