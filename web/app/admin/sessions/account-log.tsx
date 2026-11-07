"use client";

import { Fragment, useState } from "react";
import Link from "next/link";
import { ChevronRight } from "lucide-react";
import { Cell, Grid, MICRO, MUTED, NUM, Row, ago, num } from "@/components/console/kit";
import { cn } from "@/lib/utils";

export type AccountSessionRow = {
  user_id: string;
  email: string | null;
  full_name: string | null;
  meetings: number;
  questions: number;
  minutes: number;
  avg_minutes: number | null;
  density: number | null;
  meeting_types: string[] | null;
  first_at: string | null;
  last_at: string | null;
  recent: {
    id: string;
    meeting_type: string;
    question_count: number;
    duration_minutes: number;
    created_at: string;
  }[];
};

const COLUMNS = 7;

/**
 * The meeting log, one row per account.
 *
 * It used to be one row per meeting, so a single person who ran four calls
 * filled four near-identical lines and the page answered "what happened" when
 * the question an operator actually has is "who is using this, and how hard".
 * The per-meeting detail is not gone — it is one click down, inside the row it
 * belongs to.
 *
 * Only the expansion needs to be interactive, so this is the one client
 * component on the page; the totals it renders are all computed in Postgres
 * (see `admin_session_accounts`) over every meeting an account has ever run,
 * not just the ones on this page.
 *
 * The expansion is a sibling `<tr>` rather than a nested table so the summary
 * row keeps the shared column widths — a nested table lays itself out
 * independently and the columns stop lining up with the header.
 */
export function AccountLog({
  rows,
  recentCap,
}: {
  rows: AccountSessionRow[];
  recentCap: number;
}) {
  const [open, setOpen] = useState<string | null>(null);

  return (
    <Grid
      minWidth={780}
      columns={[
        { key: "account", label: "Account" },
        { key: "meetings", label: "Meetings", align: "right" },
        { key: "questions", label: "Questions", align: "right" },
        { key: "minutes", label: "Total time", align: "right" },
        { key: "avg", label: "Avg length", align: "right" },
        { key: "rate", label: "Per 10 min", align: "right" },
        { key: "last", label: "Last meeting", align: "right" },
      ]}
    >
      {rows.map((row) => {
        const expanded = open === row.user_id;
        const label = row.full_name || row.email || `${row.user_id.slice(0, 8)}…`;
        const types = row.meeting_types ?? [];

        return (
          <Fragment key={row.user_id}>
            <Row className={cn(expanded && "bg-white/[0.02]")}>
              <Cell className="max-w-[260px] p-0">
                <button
                  type="button"
                  onClick={() => setOpen(expanded ? null : row.user_id)}
                  aria-expanded={expanded}
                  className="flex w-full items-center gap-2 px-3 py-2 text-left"
                >
                  <ChevronRight
                    aria-hidden="true"
                    className={cn(
                      "size-3.5 shrink-0 text-ink-faint transition-transform",
                      expanded && "rotate-90",
                    )}
                  />
                  <span className="min-w-0">
                    <span className="block truncate text-[12px] font-semibold text-ink">
                      {label}
                    </span>
                    <span className={cn(MICRO, MUTED, "block truncate normal-case")}>
                      {types.length > 0 ? types.join(" · ") : "—"}
                    </span>
                  </span>
                </button>
              </Cell>
              <Cell align="right" className={cn(NUM, "font-semibold text-ink")}>
                {num(row.meetings)}
              </Cell>
              <Cell align="right" className={NUM}>
                {num(row.questions)}
              </Cell>
              <Cell align="right" className={NUM}>
                {num(row.minutes)} min
              </Cell>
              <Cell align="right" className={cn(NUM, "text-ink-faint")}>
                {row.avg_minutes === null ? "—" : `${row.avg_minutes} min`}
              </Cell>
              <Cell align="right" className={cn(NUM, "text-ink-faint")}>
                {row.density === null ? "—" : row.density.toFixed(1)}
              </Cell>
              <Cell align="right" className={cn(NUM, "text-ink-faint")}>
                {ago(row.last_at)}
              </Cell>
            </Row>

            {expanded ? (
              <tr className="bg-white/[0.02] [html[data-theme=light]_&]:bg-black/[0.01]">
                <td colSpan={COLUMNS} className="px-3 pb-3 pt-0">
                  <div className="rounded-lg border border-hairline-subtle bg-black/20 [html[data-theme=light]_&]:bg-[#FAF7F2] p-2">
                    <div className="flex items-center justify-between px-1 pb-1.5">
                      <span className={cn(MICRO, MUTED)}>
                        {row.meetings > recentCap
                          ? `Latest ${recentCap} of ${num(row.meetings)}`
                          : "Every meeting"}
                      </span>
                      <Link
                        href={`/admin/users/${row.user_id}`}
                        className={cn(MICRO, "text-brand-300 hover:text-brand-200 [html[data-theme=light]_&]:text-brand-600 [html[data-theme=light]_&]:hover:text-brand-700")}
                      >
                        Open account →
                      </Link>
                    </div>
                    <table className="w-full border-collapse">
                      <tbody className="divide-y divide-hairline-subtle">
                        {row.recent.map((session) => {
                          const density =
                            session.duration_minutes > 0
                              ? (session.question_count / session.duration_minutes) * 10
                              : null;

                          return (
                            <tr key={session.id}>
                              <td className="px-2 py-1.5 text-[11px] text-ink-secondary">
                                {session.meeting_type}
                              </td>
                              <td className={cn(NUM, "px-2 py-1.5 text-right text-[11px] text-ink-secondary")}>
                                {session.question_count} q
                              </td>
                              <td className={cn(NUM, "px-2 py-1.5 text-right text-[11px] text-ink-secondary")}>
                                {session.duration_minutes} min
                              </td>
                              <td className={cn(NUM, "px-2 py-1.5 text-right text-[11px] text-ink-faint")}>
                                {density === null ? "—" : density.toFixed(1)}
                              </td>
                              <td className={cn(NUM, "px-2 py-1.5 text-right text-[11px] text-ink-faint")}>
                                {ago(session.created_at)}
                              </td>
                            </tr>
                          );
                        })}
                      </tbody>
                    </table>
                  </div>
                </td>
              </tr>
            ) : null}
          </Fragment>
        );
      })}
    </Grid>
  );
}
