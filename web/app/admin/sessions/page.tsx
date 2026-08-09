import type { Metadata } from "next";
import Link from "next/link";
import { ChevronLeft, ChevronRight, History } from "lucide-react";
import {
  DataTable,
  EmptyState,
  Panel,
  SectionHeader,
  StatTile,
  Td,
} from "@/components/ui/primitives";
import { formatRelative } from "@/lib/account";
import { requireAdmin } from "@/lib/admin";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "Sessions" };
export const dynamic = "force-dynamic";

const PAGE_SIZE = 30;

type Row = {
  id: string;
  user_id: string;
  meeting_type: string | null;
  question_count: number | null;
  duration_minutes: number | null;
  created_at: string | null;
};

export default async function AdminSessionsPage({
  searchParams,
}: {
  searchParams: Promise<{ page?: string }>;
}) {
  await requireAdmin();

  const { page: pageParam } = await searchParams;
  const page = Math.max(Number.parseInt(pageParam ?? "1", 10) || 1, 1);
  const from = (page - 1) * PAGE_SIZE;

  const supabase = await createClient();
  const { data, count } = await supabase
    .from("user_sessions")
    .select(
      "id,user_id,meeting_type,question_count,duration_minutes,created_at",
      { count: "exact" },
    )
    .order("created_at", { ascending: false })
    .range(from, from + PAGE_SIZE - 1);

  const rows = (data ?? []) as Row[];
  const total = count ?? 0;
  const pageCount = Math.max(Math.ceil(total / PAGE_SIZE), 1);

  const minutes = rows.reduce((sum, row) => sum + (row.duration_minutes ?? 0), 0);
  const questions = rows.reduce((sum, row) => sum + (row.question_count ?? 0), 0);

  return (
    <div className="space-y-5">
      <SectionHeader
        eyebrow={`${total.toLocaleString()} recorded`}
        title="Sessions"
        description="Completed meetings across every account. Transcript content is never stored — only these counters."
      />

      <div className="grid gap-4 sm:grid-cols-3">
        <StatTile label="Total sessions" value={total.toLocaleString()} />
        <StatTile
          label="Minutes on this page"
          value={minutes.toLocaleString()}
          unit="min"
        />
        <StatTile
          label="Questions on this page"
          value={questions.toLocaleString()}
        />
      </div>

      <Panel className="overflow-hidden p-0">
        {rows.length === 0 ? (
          <div className="p-5">
            <EmptyState
              icon={History}
              title="No sessions recorded"
              description="Sessions appear here once users finish meetings in the desktop app."
            />
          </div>
        ) : (
          <>
            <DataTable
              columns={[
                { key: "type", label: "Meeting" },
                { key: "user", label: "User" },
                { key: "questions", label: "Questions", align: "right" },
                { key: "duration", label: "Duration", align: "right" },
                { key: "when", label: "When", align: "right" },
              ]}
            >
              {rows.map((row) => (
                <tr key={row.id} className="transition-colors hover:bg-white/[0.02]">
                  <Td className="font-semibold text-ink">
                    {row.meeting_type || "General"}
                  </Td>
                  <Td>
                    <Link
                      href={`/admin/users/${row.user_id}`}
                      className="font-mono text-[11px] text-ink-tertiary transition-colors hover:text-brand-300"
                    >
                      {row.user_id.slice(0, 8)}…
                    </Link>
                  </Td>
                  <Td align="right" className="tabular">
                    {row.question_count ?? 0}
                  </Td>
                  <Td align="right" className="tabular">
                    {row.duration_minutes ?? 0} min
                  </Td>
                  <Td align="right">{formatRelative(row.created_at)}</Td>
                </tr>
              ))}
            </DataTable>

            {pageCount > 1 ? (
              <div className="flex items-center justify-between border-t border-hairline-subtle px-4 py-3">
                <p className="text-xs text-ink-tertiary">
                  Page <span className="tabular">{page}</span> of{" "}
                  <span className="tabular">{pageCount}</span>
                </p>
                <div className="flex items-center gap-2">
                  <Pager
                    href={`/admin/sessions?page=${page - 1}`}
                    disabled={page <= 1}
                    label="Previous"
                  >
                    <ChevronLeft className="size-4" />
                  </Pager>
                  <Pager
                    href={`/admin/sessions?page=${page + 1}`}
                    disabled={page >= pageCount}
                    label="Next"
                  >
                    <ChevronRight className="size-4" />
                  </Pager>
                </div>
              </div>
            ) : null}
          </>
        )}
      </Panel>
    </div>
  );
}

function Pager({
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
  const base =
    "flex size-8 items-center justify-center rounded-lg border border-hairline bg-white/[0.03] text-ink-secondary transition-colors";

  if (disabled) {
    return (
      <span
        aria-disabled="true"
        aria-label={label}
        className={`${base} pointer-events-none opacity-40`}
      >
        {children}
      </span>
    );
  }

  return (
    <Link
      href={href}
      aria-label={label}
      className={`${base} hover:bg-white/[0.08] hover:text-ink`}
    >
      {children}
    </Link>
  );
}
