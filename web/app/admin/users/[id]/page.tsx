import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { ArrowLeft, Clock, MessageSquareText, Zap } from "lucide-react";
import {
  Card,
  DataTable,
  Panel,
  SectionHeader,
  StatTile,
  StatusPill,
  Td,
} from "@/components/ui/primitives";
import { formatDate, formatRelative, subscriptionTone } from "@/lib/account";
import { getUserAccessState, getUserDetail, requireAdmin } from "@/lib/admin";
import { createClient } from "@/lib/supabase/server";
import { AccessControlForm, PlanOverrideForm, RoleForm } from "./user-controls";

export const metadata: Metadata = { title: "User" };
export const dynamic = "force-dynamic";

type Subscription = {
  plan_id?: string;
  status?: string;
  current_period_start?: string;
  current_period_end?: string;
  cancel_at_period_end?: boolean;
  stripe_subscription_id?: string;
};

export default async function AdminUserDetailPage({
  params,
}: {
  params: Promise<{ id: string }>;
}) {
  const session = await requireAdmin();
  const { id } = await params;

  const supabase = await createClient();
  const [detail, access, { data: planRows }] = await Promise.all([
    getUserDetail(id),
    getUserAccessState(id),
    supabase.from("subscription_plans").select("id,name").order("sort_order"),
  ]);

  if (!detail?.user) notFound();

  const { user, usage, sessions, recent_requests: requests, role } = detail;
  const subscription = (detail.subscription ?? {}) as Subscription;
  const current = usage[0];
  const readOnly = session.role !== "admin";

  return (
    <div className="space-y-6">
      <div>
        <Link
          href="/admin/users"
          className="inline-flex items-center gap-2 text-[13px] font-medium text-ink-tertiary transition-colors hover:text-ink-secondary"
        >
          <ArrowLeft className="size-3.5" />
          All users
        </Link>

        <div className="mt-5 flex flex-wrap items-start justify-between gap-4">
          <div className="flex items-center gap-4">
            <span className="flex size-12 items-center justify-center rounded-xl bg-white/[0.06] font-mono text-sm font-bold text-ink-secondary">
              {(user.full_name || user.email).slice(0, 2).toUpperCase()}
            </span>
            <div className="min-w-0">
              <h1 className="font-display text-2xl font-bold text-ink">
                {user.full_name || user.email}
              </h1>
              <p className="mt-0.5 text-[13px] text-ink-tertiary">
                {user.email}
              </p>
            </div>
          </div>

          <div className="flex flex-wrap items-center gap-2">
            {role ? <StatusPill tone="brand">{role}</StatusPill> : null}
            <StatusPill tone={subscriptionTone(subscription.status)}>
              {subscription.status ?? "free"}
            </StatusPill>
            {user.email_confirmed_at ? (
              <StatusPill tone="ok">verified</StatusPill>
            ) : (
              <StatusPill tone="warn">unverified</StatusPill>
            )}
          </div>
        </div>
      </div>

      {/* ── Snapshot ────────────────────────────────────────────────────── */}
      <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">
        <StatTile
          label="Credits this period"
          value={Math.round(current?.total_credits ?? 0).toLocaleString()}
          icon={Zap}
        />
        <StatTile
          label="Runtime this period"
          value={(current?.total_minutes ?? 0).toFixed(1)}
          unit="min"
          icon={Clock}
        />
        <StatTile
          label="Requests this period"
          value={(current?.total_requests ?? 0).toLocaleString()}
          icon={MessageSquareText}
        />
        <StatTile
          label="Sessions recorded"
          value={sessions.length.toLocaleString()}
          hint="most recent 10"
        />
      </div>

      <div className="grid gap-5 lg:grid-cols-[minmax(0,1fr)_360px]">
        <div className="space-y-5">
          <PlanOverrideForm
            userId={id}
            currentPlanId={subscription.plan_id ?? "free"}
            currentStatus={subscription.status ?? "active"}
            plans={planRows ?? []}
            readOnly={readOnly}
          />

          {/* ── Usage history ───────────────────────────────────────────── */}
          <Panel className="overflow-hidden p-0">
            <div className="border-b border-hairline-subtle px-6 py-5">
              <SectionHeader eyebrow="Billing periods" title="Usage history" />
            </div>
            {usage.length === 0 ? (
              <p className="p-5 text-[13px] text-ink-tertiary">
                No usage recorded yet.
              </p>
            ) : (
              <DataTable
                columns={[
                  { key: "period", label: "Period" },
                  { key: "credits", label: "Credits", align: "right" },
                  { key: "minutes", label: "Minutes", align: "right" },
                  { key: "requests", label: "Requests", align: "right" },
                ]}
              >
                {usage.map((row) => (
                  <tr key={row.period_start}>
                    <Td className="text-ink">{formatDate(row.period_start)}</Td>
                    <Td align="right" className="tabular">
                      {Math.round(row.total_credits ?? 0).toLocaleString()}
                    </Td>
                    <Td align="right" className="tabular">
                      {(row.total_minutes ?? 0).toFixed(1)}
                    </Td>
                    <Td align="right" className="tabular">
                      {(row.total_requests ?? 0).toLocaleString()}
                    </Td>
                  </tr>
                ))}
              </DataTable>
            )}
          </Panel>

          {/* ── Recent requests ─────────────────────────────────────────── */}
          <Panel className="overflow-hidden p-0">
            <div className="border-b border-hairline-subtle px-6 py-5">
              <SectionHeader
                eyebrow="Diagnostics"
                title="Recent requests"
                description="The last 15 AI calls charged to this account."
              />
            </div>
            {requests.length === 0 ? (
              <p className="p-5 text-[13px] text-ink-tertiary">
                No requests recorded.
              </p>
            ) : (
              <DataTable
                columns={[
                  { key: "type", label: "Type" },
                  { key: "model", label: "Model" },
                  { key: "cost", label: "Credits", align: "right" },
                  { key: "when", label: "When", align: "right" },
                ]}
              >
                {requests.map((request, i) => (
                  <tr key={`${request.created_at}-${i}`}>
                    <Td className="text-ink">{request.request_type}</Td>
                    <Td className="font-mono text-[12px]">
                      {request.model_used ?? "—"}
                    </Td>
                    <Td align="right" className="tabular">
                      {(request.credit_cost ?? 0).toFixed(1)}
                    </Td>
                    <Td align="right">{formatRelative(request.created_at)}</Td>
                  </tr>
                ))}
              </DataTable>
            )}
          </Panel>
        </div>

        <aside className="space-y-5">
          <Card className="p-5">
            <p className="mf-eyebrow mb-4">Account</p>
            <dl className="space-y-3 text-[13px]">
              <Row label="Joined" value={formatDate(user.created_at)} />
              <Row label="Last sign-in" value={formatRelative(user.last_sign_in_at)} />
              <Row label="Country" value={user.country_code ?? "—"} />
              <Row label="Currency" value={user.currency ?? "USD"} />
              <Row
                label="Stripe customer"
                value={user.stripe_customer_id ?? "none"}
                mono
              />
              <Row
                label="Subscription"
                value={subscription.stripe_subscription_id ?? "none"}
                mono
              />
              <Row
                label="Period ends"
                value={formatDate(subscription.current_period_end ?? null)}
              />
              <Row
                label="Cancels at period end"
                value={subscription.cancel_at_period_end ? "yes" : "no"}
              />
              <Row label="User id" value={user.id} mono />
            </dl>
          </Card>

          <RoleForm
            userId={id}
            currentRole={role}
            isSelf={id === session.userId}
            readOnly={readOnly}
          />

          <AccessControlForm
            userId={id}
            isSuspended={access.is_suspended}
            isSelf={id === session.userId}
            readOnly={readOnly}
          />

          <Card className="p-5">
            <p className="mf-eyebrow mb-4">Recent sessions</p>
            {sessions.length === 0 ? (
              <p className="text-[13px] text-ink-tertiary">None recorded.</p>
            ) : (
              <ul className="space-y-2.5">
                {sessions.slice(0, 6).map((item) => (
                  <li
                    key={item.id}
                    className="flex items-center justify-between gap-3 text-[13px]"
                  >
                    <span className="truncate text-ink-secondary">
                      {item.meeting_type || "General"}
                    </span>
                    <span className="tabular shrink-0 text-xs text-ink-faint">
                      {item.duration_minutes}m · {formatRelative(item.created_at)}
                    </span>
                  </li>
                ))}
              </ul>
            )}
          </Card>
        </aside>
      </div>
    </div>
  );
}

function Row({
  label,
  value,
  mono,
}: {
  label: string;
  value: string;
  mono?: boolean;
}) {
  return (
    <div className="flex items-baseline justify-between gap-3">
      <dt className="shrink-0 text-ink-tertiary">{label}</dt>
      <dd
        className={`min-w-0 truncate text-right text-ink-secondary ${
          mono ? "font-mono text-[11px]" : ""
        }`}
        title={value}
      >
        {value}
      </dd>
    </div>
  );
}
