import type { Metadata } from "next";
import Link from "next/link";
import { Suspense } from "react";
import { ChevronLeft, ChevronRight, ShieldHalf, Users } from "lucide-react";
import {
  DataTable,
  EmptyState,
  Panel,
  SectionHeader,
  StatusPill,
  Td,
} from "@/components/ui/primitives";
import { formatRelative, subscriptionTone } from "@/lib/account";
import { listUsers, requireAdmin } from "@/lib/admin";
import { createClient } from "@/lib/supabase/server";
import { UserSearch } from "./user-search";
import { InviteUserForm } from "./invite-user-form";

export const metadata: Metadata = { title: "Users" };
export const dynamic = "force-dynamic";

const PAGE_SIZE = 25;

export default async function AdminUsersPage({
  searchParams,
}: {
  searchParams: Promise<{ q?: string; plan?: string; page?: string }>;
}) {
  const session = await requireAdmin();

  const { q, plan, page: pageParam } = await searchParams;
  const page = Math.max(Number.parseInt(pageParam ?? "1", 10) || 1, 1);

  const supabase = await createClient();
  const [rows, { data: planRows }] = await Promise.all([
    listUsers({
      search: q,
      plan,
      limit: PAGE_SIZE,
      offset: (page - 1) * PAGE_SIZE,
    }),
    supabase.from("subscription_plans").select("id,name").order("sort_order"),
  ]);

  // Every row carries the same window total, so the first one is enough.
  const total = Number(rows[0]?.total_count ?? 0);
  const pageCount = Math.max(Math.ceil(total / PAGE_SIZE), 1);

  const query = new URLSearchParams();
  if (q) query.set("q", q);
  if (plan) query.set("plan", plan);
  const pageHref = (next: number) => {
    const search = new URLSearchParams(query);
    search.set("page", String(next));
    return `/admin/users?${search.toString()}`;
  };

  return (
    <div className="space-y-5">
      <SectionHeader
        eyebrow={`${total.toLocaleString()} accounts`}
        title="Users"
        description="Every account, its plan, and how much of that plan it is using this period."
      />

      <InviteUserForm readOnly={session.role !== "admin"} />

      <Suspense fallback={<div className="skeleton h-12 rounded-xl" />}>
        <UserSearch plans={planRows ?? []} />
      </Suspense>

      <Panel className="overflow-hidden p-0">
        {rows.length === 0 ? (
          <div className="p-5">
            <EmptyState
              icon={Users}
              title="No accounts match"
              description={
                q || plan
                  ? "Try a different search term, or clear the plan filter."
                  : "No users have signed up yet."
              }
            />
          </div>
        ) : (
          <>
            <DataTable
              columns={[
                { key: "user", label: "User" },
                { key: "plan", label: "Plan" },
                { key: "credits", label: "Credits", align: "right" },
                { key: "minutes", label: "Runtime", align: "right" },
                { key: "seen", label: "Last seen", align: "right" },
                { key: "joined", label: "Joined", align: "right" },
              ]}
            >
              {rows.map((row) => {
                const creditPct =
                  row.credit_limit > 0
                    ? Math.min(
                        (Number(row.credits_used) / row.credit_limit) * 100,
                        100,
                      )
                    : 0;

                return (
                  <tr
                    key={row.user_id}
                    className="transition-colors hover:bg-white/[0.02]"
                  >
                    <Td>
                      <Link
                        href={`/admin/users/${row.user_id}`}
                        className="group flex items-center gap-3"
                      >
                        <span className="flex size-8 shrink-0 items-center justify-center rounded-lg bg-white/[0.06] font-mono text-[11px] font-bold text-ink-secondary">
                          {(row.full_name || row.email || "?")
                            .slice(0, 2)
                            .toUpperCase()}
                        </span>
                        <span className="min-w-0">
                          <span className="flex items-center gap-2">
                            <span className="truncate font-semibold text-ink group-hover:text-brand-300">
                              {row.full_name || row.email}
                            </span>
                            {row.is_staff ? (
                              <ShieldHalf className="size-3 shrink-0 text-brand-400" />
                            ) : null}
                          </span>
                          {row.full_name ? (
                            <span className="block truncate text-xs text-ink-faint">
                              {row.email}
                            </span>
                          ) : null}
                        </span>
                      </Link>
                    </Td>

                    <Td>
                      <span className="flex flex-wrap items-center gap-1.5">
                        <span className="font-medium text-ink-secondary">
                          {row.plan_name ?? "Free"}
                        </span>
                        {row.status && row.status !== "active" ? (
                          <StatusPill tone={subscriptionTone(row.status)}>
                            {row.status}
                          </StatusPill>
                        ) : null}
                        {row.cancel_at_period_end ? (
                          <StatusPill tone="warn">ending</StatusPill>
                        ) : null}
                      </span>
                    </Td>

                    <Td align="right">
                      <span className="flex items-center justify-end gap-2">
                        <span className="h-1 w-12 overflow-hidden rounded-full bg-white/[0.07]">
                          <span
                            className={`block h-full rounded-full ${
                              creditPct >= 95
                                ? "bg-danger"
                                : creditPct >= 80
                                  ? "bg-warn"
                                  : "bg-brand-400"
                            }`}
                            style={{ width: `${creditPct}%` }}
                          />
                        </span>
                        <span className="tabular">
                          {Math.round(Number(row.credits_used))}
                          <span className="text-ink-faint">
                            /{row.credit_limit || "—"}
                          </span>
                        </span>
                      </span>
                    </Td>

                    <Td align="right" className="tabular">
                      {Number(row.minutes_used).toFixed(0)}
                      <span className="text-ink-faint">
                        /{row.usage_limit_minutes || "—"}
                      </span>
                    </Td>

                    <Td align="right">{formatRelative(row.last_sign_in_at)}</Td>
                    <Td align="right">{formatRelative(row.created_at)}</Td>
                  </tr>
                );
              })}
            </DataTable>

            {pageCount > 1 ? (
              <div className="flex items-center justify-between border-t border-hairline-subtle px-4 py-3">
                <p className="text-xs text-ink-tertiary">
                  Page <span className="tabular">{page}</span> of{" "}
                  <span className="tabular">{pageCount}</span>
                </p>
                <div className="flex items-center gap-2">
                  <Pager href={pageHref(page - 1)} disabled={page <= 1} label="Previous">
                    <ChevronLeft className="size-4" />
                  </Pager>
                  <Pager
                    href={pageHref(page + 1)}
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
