import type { Metadata } from "next";
import Link from "next/link";
import { Suspense } from "react";
import { ShieldHalf, Users } from "lucide-react";
import {
  Blank,
  Cell,
  Chip,
  Deck,
  DeckHeader,
  Grid,
  MICRO,
  MUTED,
  NUM,
  PageHead,
  Pagination,
  Rail,
  RailCell,
  Row,
  type SignalTone,
  Tip,
  ago,
  compact,
  cost,
  num,
} from "@/components/console/kit";
import {
  getEffectiveUserLimits,
  getOverviewV2,
  getRevenueByCurrency,
  listUsersV2,
  requireAdmin,
  type UserSort,
} from "@/lib/admin";
import { formatMoney } from "@/lib/plans";
import { createClient } from "@/lib/supabase/server";
import { requireSupabaseData } from "@/lib/supabase/result";
import { cn } from "@/lib/utils";
import { InviteUserForm } from "./invite-user-form";
import { UserSearch } from "./user-search";

export const metadata: Metadata = { title: "Users" };
export const dynamic = "force-dynamic";

const PAGE_SIZE = 25;

const SORTS: { key: UserSort; label: string }[] = [
  { key: "recent", label: "Newest" },
  { key: "active", label: "Last active" },
  { key: "cost", label: "AI cost" },
  { key: "usage", label: "Credits" },
  { key: "value", label: "Plan value" },
];

/** Filters the operator actually reaches for, including three non-statuses. */
const FILTERS: { key: string; label: string; tone: SignalTone }[] = [
  { key: "past_due", label: "Past due", tone: "danger" },
  { key: "canceling", label: "Canceling", tone: "warn" },
  { key: "trialing", label: "Trialing", tone: "info" },
  { key: "unverified", label: "Unverified", tone: "idle" },
  { key: "staff", label: "Staff", tone: "brand" },
];

function statusTone(status: string | null): SignalTone {
  if (status === "past_due" || status === "unpaid") return "danger";
  if (status === "canceled" || status === "incomplete") return "warn";
  if (status === "trialing") return "info";
  return "ok";
}

export default async function AdminUsersPage({
  searchParams,
}: {
  searchParams: Promise<{
    q?: string;
    plan?: string;
    status?: string;
    sort?: string;
    page?: string;
  }>;
}) {
  const session = await requireAdmin();

  const params = await searchParams;
  const page = Math.max(Number.parseInt(params.page ?? "1", 10) || 1, 1);
  const sort = (SORTS.find((s) => s.key === params.sort)?.key ??
    "recent") as UserSort;
  const status = params.status?.trim() || undefined;

  const supabase = await createClient();
  const [baseRows, plansResult, overview, revenueByCurrency] = await Promise.all([
    listUsersV2({
      search: params.q,
      plan: params.plan,
      status,
      sort,
      limit: PAGE_SIZE,
      offset: (page - 1) * PAGE_SIZE,
    }),
    supabase.from("subscription_plans").select("id,name").order("sort_order"),
    getOverviewV2(30),
    getRevenueByCurrency(30),
  ]);
  const effectiveLimits = await getEffectiveUserLimits(
    baseRows.map((row) => row.user_id),
  );
  const limitByUser = new Map(effectiveLimits.map((row) => [row.user_id, row]));
  const rows = baseRows.map((row) => {
    const effective = limitByUser.get(row.user_id);
    return effective
      ? {
          ...row,
          credit_limit: effective.credit_limit,
          plan_cents: effective.plan_cents,
        }
      : row;
  });
  const planRows = requireSupabaseData(plansResult, "load admin plan filters");

  // Every row carries the same window total, so the first one is enough.
  const total = Number(rows[0]?.total_count ?? 0);
  const pageCount = Math.max(Math.ceil(total / PAGE_SIZE), 1);
  const filtered = Boolean(params.q || params.plan || status);

  const linkWith = (next: Record<string, string | undefined>) => {
    const search = new URLSearchParams();
    const merged = {
      q: params.q,
      plan: params.plan,
      status,
      sort: sort === "recent" ? undefined : sort,
      ...next,
    };
    for (const [key, value] of Object.entries(merged)) {
      if (value) search.set(key, value);
    }
    const qs = search.toString();
    return qs ? `/admin/users?${qs}` : "/admin/users";
  };

  const hrefFor = (next: number) => {
    const base = linkWith({});
    const joiner = base.includes("?") ? "&" : "?";
    return `${base}${joiner}page=${next}`;
  };

  return (
    <div className="space-y-4">
      <PageHead
        eyebrow={`${total.toLocaleString()} ${filtered ? "matching" : "accounts"}`}
        title="Users"
        description="Every account, what it pays, what it has consumed, and how much of its allowance is left this period."
      />

      <Rail className="lg:grid-cols-4">
        <RailCell
          label="Total accounts"
          value={compact(overview.totals.users)}
          sub={`${overview.totals.verified_users} verified · ${overview.totals.countries} ${
            overview.totals.countries === 1 ? "country" : "countries"
          }`}
        />
        <RailCell
          label="Paying"
          value={num(overview.totals.paying_subscribers)}
          sub={
            revenueByCurrency.length > 0
              ? `${revenueByCurrency
                  .filter((row) => Number(row.recurring_mrr_cents) > 0)
                  .map((row) =>
                    formatMoney(
                      Number(row.recurring_mrr_cents),
                      row.currency as "USD" | "BDT",
                    ),
                  )
                  .join(" + ")} MRR`
              : "No recurring revenue"
          }
          tip="Active or trialing paid accounts. Revenue stays separated by billing currency."
        />
        <RailCell
          label="Active · 30d"
          value={compact(overview.activity.mau)}
          tone={overview.activity.mau === 0 ? "warn" : undefined}
          sub={`${overview.activity.dau} today · ${overview.activity.wau} this week`}
          tip="Accounts that made at least one AI request in the last 30 days."
        />
        <RailCell
          label="At risk"
          value={num(
            overview.risk.past_due +
              overview.risk.canceling +
              overview.risk.dormant_paying,
          )}
          tone={
            overview.risk.past_due + overview.risk.canceling > 0
              ? "danger"
              : overview.risk.dormant_paying > 0
                ? "warn"
                : undefined
          }
          sub={`${overview.risk.past_due} past due · ${overview.risk.canceling} canceling · ${overview.risk.dormant_paying} dormant`}
          tip="Failed payments, subscriptions set to lapse, and paying accounts with no request in 14 days."
        />
      </Rail>

      <InviteUserForm readOnly={session.role !== "admin"} />

      <Deck className="overflow-hidden">
        <DeckHeader label="Directory" title="Accounts">
          <div className="hidden items-center gap-0.5 rounded-lg border border-hairline-subtle bg-surface-sunken p-0.5 sm:flex">
            {SORTS.map((option) => (
              <Link
                key={option.key}
                href={linkWith({
                  sort: option.key === "recent" ? undefined : option.key,
                })}
                aria-current={option.key === sort ? "true" : undefined}
                className={cn(
                  MICRO,
                  "rounded-md px-2 py-1.5 transition-colors",
                  option.key === sort
                    ? "bg-white/[0.07] text-ink"
                    : "text-ink-tertiary hover:text-ink-secondary",
                )}
              >
                {option.label}
              </Link>
            ))}
          </div>
        </DeckHeader>

        <div className="space-y-3 border-b border-hairline-subtle p-4">
          <Suspense fallback={<div className="skeleton h-10 rounded-xl" />}>
            <UserSearch plans={planRows ?? []} />
          </Suspense>

          <div className="flex flex-wrap items-center gap-1.5">
            <span className={cn(MICRO, MUTED, "mr-1")}>Filter</span>
            {FILTERS.map((filter) => {
              const active = status === filter.key;
              return (
                <Link
                  key={filter.key}
                  href={linkWith({
                    status: active ? undefined : filter.key,
                    // A filter change invalidates the current offset.
                    page: undefined,
                  })}
                  className={cn(
                    MICRO,
                    "rounded-md border px-2 py-1 transition-colors",
                    active
                      ? "border-brand-400/40 bg-brand-400/10 text-brand-300"
                      : "border-hairline-subtle text-ink-tertiary hover:border-hairline hover:text-ink-secondary",
                  )}
                >
                  {filter.label}
                </Link>
              );
            })}
            {filtered ? (
              <Link
                href="/admin/users"
                className={cn(
                  MICRO,
                  "ml-auto text-brand-300 hover:text-brand-200",
                )}
              >
                Clear all →
              </Link>
            ) : null}
          </div>
        </div>

        {rows.length === 0 ? (
          <Blank icon={Users} title="No accounts match">
            {filtered
              ? "Try a different search term, or clear the plan and status filters."
              : "No users have signed up yet. Invite one above to get started."}
          </Blank>
        ) : (
          <>
            <Grid
              minWidth={900}
              columns={[
                { key: "user", label: "Account" },
                { key: "plan", label: "Plan" },
                {
                  key: "credits",
                  label: "Credits this period",
                  align: "right",
                },
                { key: "runtime", label: "Runtime", align: "right" },
                { key: "lifetime", label: "Lifetime", align: "right" },
                { key: "cost", label: "AI cost", align: "right" },
                { key: "active", label: "Last active", align: "right" },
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
                const minutePct =
                  row.usage_limit_minutes > 0
                    ? Math.min(
                        (Number(row.minutes_used) / row.usage_limit_minutes) *
                          100,
                        100,
                      )
                    : 0;
                const barTone =
                  creditPct >= 95
                    ? "bg-danger"
                    : creditPct >= 80
                      ? "bg-warn"
                      : "bg-brand-400";

                return (
                  <Row key={row.user_id}>
                    <Cell className="max-w-[260px]">
                      <Link
                        href={`/admin/users/${row.user_id}`}
                        className="group flex items-center gap-2.5"
                      >
                        <span
                          aria-hidden="true"
                          className={cn(
                            NUM,
                            "grid size-7 shrink-0 place-items-center rounded-md bg-white/[0.06] text-[10px] font-semibold text-ink-secondary",
                          )}
                        >
                          {(row.full_name || row.email || "?")
                            .slice(0, 2)
                            .toUpperCase()}
                        </span>
                        <span className="min-w-0">
                          <span className="flex items-center gap-1.5">
                            <span className="truncate font-semibold text-ink group-hover:text-brand-300">
                              {row.full_name || row.email}
                            </span>
                            {row.is_staff ? (
                              <Tip content="Staff account — has access to this panel">
                                <ShieldHalf
                                  aria-label="Staff"
                                  className="size-3 shrink-0 text-brand-400"
                                />
                              </Tip>
                            ) : null}
                            {!row.verified ? (
                              <Chip tone="warn">unverified</Chip>
                            ) : null}
                          </span>
                          <span className="flex items-center gap-1.5 text-[11px] text-ink-faint">
                            {row.full_name ? (
                              <span className="truncate">{row.email}</span>
                            ) : null}
                            {row.country_code ? (
                              <span className={NUM}>{row.country_code}</span>
                            ) : null}
                          </span>
                        </span>
                      </Link>
                    </Cell>

                    <Cell>
                      <span className="flex flex-wrap items-center gap-1.5">
                        <span className="font-medium text-ink-secondary">
                          {row.plan_name ?? "Free"}
                        </span>
                        {row.status && row.status !== "active" ? (
                          <Chip tone={statusTone(row.status)}>
                            {row.status}
                          </Chip>
                        ) : null}
                        {row.cancel_at_period_end ? (
                          <Tip
                            content={
                              row.current_period_end
                                ? `Lapses ${new Date(row.current_period_end).toLocaleDateString("en-US", { dateStyle: "medium" })}`
                                : "Will not renew at period end"
                            }
                          >
                            <Chip tone="warn">ending</Chip>
                          </Tip>
                        ) : null}
                      </span>
                    </Cell>

                    <Cell align="right">
                      <span className="flex items-center justify-end gap-2">
                        <span className="h-1 w-12 overflow-hidden rounded-full bg-white/[0.07]">
                          <span
                            className={cn("block h-full rounded-full", barTone)}
                            style={{ width: `${creditPct}%` }}
                          />
                        </span>
                        <span className={cn(NUM, "w-20 text-right")}>
                          {Math.round(Number(row.credits_used))}
                          <span className="text-ink-faint">
                            /{row.credit_limit || "—"}
                          </span>
                        </span>
                      </span>
                    </Cell>

                    <Cell align="right">
                      <span className="flex items-center justify-end gap-2">
                        <span className="hidden h-1 w-10 overflow-hidden rounded-full bg-white/[0.07] lg:block">
                          <span
                            className="block h-full rounded-full bg-info"
                            style={{ width: `${minutePct}%` }}
                          />
                        </span>
                        <span className={cn(NUM, "w-16 text-right")}>
                          {Number(row.minutes_used).toFixed(0)}
                          <span className="text-ink-faint">
                            /{row.usage_limit_minutes || "—"}
                          </span>
                        </span>
                      </span>
                    </Cell>

                    <Cell align="right" className={NUM}>
                      {row.lifetime_requests > 0 ? (
                        <>
                          {compact(Number(row.lifetime_requests))}
                          <span className="text-ink-faint">
                            {" "}
                            · {row.lifetime_sessions}m
                          </span>
                        </>
                      ) : (
                        <span className="text-ink-faint">never used</span>
                      )}
                    </Cell>

                    <Cell
                      align="right"
                      className={cn(
                        NUM,
                        // A free account that has cost real money is the one
                        // row worth picking out of a directory page.
                        row.plan_cents === 0 &&
                          Number(row.lifetime_cost_usd) > 1
                          ? "text-warn"
                          : "text-ink",
                      )}
                    >
                      {cost(Number(row.lifetime_cost_usd))}
                    </Cell>

                    <Cell align="right" className={cn(NUM, "text-ink-faint")}>
                      {ago(row.last_active_at)}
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
              unit="accounts"
            />
          </>
        )}
      </Deck>
    </div>
  );
}
