import type { Metadata } from "next";
import Link from "next/link";
import { Check, CreditCard } from "lucide-react";
import type { ReactNode } from "react";
import {
  Blank,
  Cell,
  Chip,
  Deck,
  DeckHeader,
  Grid,
  PageHead,
  Rail,
  RailCell,
  Row,
  Tip,
  ago,
  num,
  shortDate,
} from "@/components/console/kit";
import { withAdmin } from "@/lib/admin";
import { createClient } from "@/lib/supabase/server";
import { requireSupabaseData } from "@/lib/supabase/result";
import { ClearRefusal } from "./clear-refusal";
import { PurchasesRead } from "@/components/admin/purchase-notifications";

export const metadata: Metadata = { title: "Billing & abuse" };
export const dynamic = "force-dynamic";

type PaymentIssue = {
  user_id: string;
  email: string | null;
  plan_id: string;
  status: string;
  current_period_end: string | null;
  in_payment_grace: boolean;
  grace_ends_at: string | null;
  effective_plan: string;
};
type RenewalOverdue = {
  user_id: string;
  email: string | null;
  plan_id: string;
  status: string;
  current_period_end: string;
};
type CancelScheduled = {
  user_id: string;
  email: string | null;
  plan_id: string;
  current_period_end: string | null;
};
type PackReversal = {
  user_id: string;
  email: string | null;
  pack_id: string;
  credits_granted: number;
  credits_revoked: number;
  amount_cents: number;
  currency: string;
  revoked_at: string | null;
};
type RefusedAccount = {
  user_id: string;
  email: string | null;
  verdict: string;
  created_at: string;
};
type SharedDevice = {
  device: string;
  accounts: number;
  first_seen: string;
  last_seen: string;
};
type Overview = {
  payment_issues: PaymentIssue[];
  renewal_overdue: RenewalOverdue[];
  cancel_scheduled: CancelScheduled[];
  pack_reversals: PackReversal[];
  free_refusals: Record<string, number>;
  refused_accounts: RefusedAccount[];
  shared_devices: SharedDevice[];
  webhook_errors_7d: number;
  webhook_ok_7d: number;
  webhook_recent_errors: { event_type: string; error_code: string | null; created_at: string }[];
};

const REFUSAL_LABEL: Record<string, string> = {
  free_device_limit: "Second account on a device",
  disposable_email: "Disposable email",
  duplicate_email: "Alias of an older account",
  device_required: "Outdated app (no device id)",
  email_required: "No email",
};

function isWithinDays(iso: string, days: number) {
  return Date.now() - new Date(iso).getTime() < days * 86_400_000;
}

function UserLink({ id, email }: { id: string; email: string | null }) {
  return (
    <Link href={`/admin/users/${id}`} className="text-ink hover:text-brand-300">
      {email ?? id.slice(0, 8)}
    </Link>
  );
}

export default async function AdminBillingPage() {
  const supabase = await createClient();
  const [session, [purchasesResult, overviewResult, winbackResult]] = await withAdmin(() =>
    Promise.all([
      supabase.from("confirmed_purchases")
        .select("transaction_id,user_id,product_id,purchase_type,amount_cents,currency,occurred_at,recorded_at")
        .order("recorded_at", { ascending: false }).limit(100),
      supabase.rpc("admin_billing_abuse_overview"),
      supabase.rpc("admin_winback_stats"),
    ]),
  );
  const canEdit = session.role === "admin";
  const purchases = requireSupabaseData(purchasesResult, "load confirmed purchases");
  const overview = requireSupabaseData(
    overviewResult,
    "load billing and abuse overview",
  ) as Overview;
  const winback = requireSupabaseData(winbackResult, "load win-back stats") as {
    offered_30d: number;
    saved_30d: number;
    recent: { user_id: string; email: string | null; offered_at: string; redeemed_at: string | null }[];
  };
  const saveRate = Number(winback.offered_30d) > 0
    ? Number(winback.saved_30d) / Number(winback.offered_30d)
    : 0;

  const webhookTotal = Number(overview.webhook_ok_7d) + Number(overview.webhook_errors_7d);
  // The RPC returns the latest failures whatever their age. Only the last
  // 7 days are actionable, matching the figure above; older ones were retried
  // or superseded long ago and only buried the page.
  const recentWebhookErrors = overview.webhook_recent_errors.filter((row) =>
    isWithinDays(row.created_at, 7),
  );
  const webhookFailRate = webhookTotal > 0 ? Number(overview.webhook_errors_7d) / webhookTotal : 0;

  type Check = {
    key: string;
    title: string;
    /** One line under the title. The reasoning lives in the hover tip. */
    note: string;
    tip: string;
    /** What the all-clear list says when nothing is wrong. */
    clear: string;
    count: number;
    table: () => ReactNode;
  };

  const checks: Check[] = [
    {
      key: "payment-issues",
      title: "Payment issues",
      note: "Past due, unpaid or incomplete.",
      tip: "A failed renewal keeps the plan for 7 days at a reduced allowance, then drops to Free. Stripe retries for 14 days and then cancels.",
      clear: "No failed or incomplete payments",
      count: overview.payment_issues.length,
      table: () => (
        <Grid
          minWidth={560}
          columns={[
            { key: "user", label: "Account" },
            { key: "plan", label: "Plan" },
            { key: "status", label: "Status" },
            { key: "access", label: "Access now" },
            { key: "grace", label: "Grace ends", align: "right" },
          ]}
        >
          {overview.payment_issues.map((row) => (
            <Row key={row.user_id}>
              <Cell><UserLink id={row.user_id} email={row.email} /></Cell>
              <Cell>{row.plan_id}</Cell>
              <Cell><Chip tone={row.status === "past_due" ? "warn" : "danger"}>{row.status.replaceAll("_", " ")}</Chip></Cell>
              <Cell>{row.in_payment_grace ? `${row.effective_plan} (grace)` : row.effective_plan}</Cell>
              <Cell align="right">{row.grace_ends_at ? shortDate(row.grace_ends_at) : "—"}</Cell>
            </Row>
          ))}
        </Grid>
      ),
    },
    {
      key: "renewal-overdue",
      title: "Renewal overdue",
      note: "Paid period ended with no renewal recorded.",
      tip: "Stripe renews within about an hour. After 3 days without one the account falls back to Free. If this list is not empty, check the webhook.",
      clear: "Every paid period is current",
      count: overview.renewal_overdue.length,
      table: () => (
        <Grid
          minWidth={420}
          columns={[
            { key: "user", label: "Account" },
            { key: "plan", label: "Plan" },
            { key: "end", label: "Ended", align: "right" },
          ]}
        >
          {overview.renewal_overdue.map((row) => (
            <Row key={row.user_id}>
              <Cell><UserLink id={row.user_id} email={row.email} /></Cell>
              <Cell>{row.plan_id}</Cell>
              <Cell align="right">{ago(row.current_period_end)}</Cell>
            </Row>
          ))}
        </Grid>
      ),
    },
    {
      key: "webhooks",
      title: "Webhook failures",
      note: "Stripe events we could not process in the last 7 days.",
      tip: "Stripe retries a failed delivery for 3 days. A lasting failure means plans stop following payments, so fix it before the retries run out.",
      clear: "Stripe webhooks are processing",
      count: recentWebhookErrors.length,
      table: () => (
        <Grid
          minWidth={420}
          columns={[
            { key: "event", label: "Event" },
            { key: "error", label: "Error" },
            { key: "when", label: "When", align: "right" },
          ]}
        >
          {recentWebhookErrors.map((row, index) => (
            <Row key={`${row.created_at}-${index}`}>
              <Cell className="font-mono">{row.event_type}</Cell>
              <Cell>{row.error_code ?? "—"}</Cell>
              <Cell align="right">{ago(row.created_at)}</Cell>
            </Row>
          ))}
        </Grid>
      ),
    },
    {
      key: "reversals",
      title: "Refunded and disputed packs",
      note: "Credit packs whose money came back.",
      tip: "Credits are taken back in proportion to the refund. A dispute takes all of them and also cancels a disputed subscription.",
      clear: "No refunds or disputes on credit packs",
      count: overview.pack_reversals.length,
      table: () => (
        <Grid
          minWidth={520}
          columns={[
            { key: "user", label: "Account" },
            { key: "pack", label: "Pack" },
            { key: "amount", label: "Paid", align: "right" },
            { key: "revoked", label: "Credits revoked", align: "right" },
            { key: "when", label: "When", align: "right" },
          ]}
        >
          {overview.pack_reversals.map((row, index) => (
            <Row key={`${row.user_id}-${index}`}>
              <Cell><UserLink id={row.user_id} email={row.email} /></Cell>
              <Cell>{row.pack_id}</Cell>
              <Cell align="right">{(row.amount_cents / 100).toFixed(2)} {row.currency}</Cell>
              <Cell align="right">{num(row.credits_revoked)} of {num(row.credits_granted)}</Cell>
              <Cell align="right">{ago(row.revoked_at)}</Cell>
            </Row>
          ))}
        </Grid>
      ),
    },
    {
      key: "cancelling",
      title: "Cancelling at period end",
      note: "Still paid until the date shown.",
      tip: "This is the window for a win-back offer before the subscription ends.",
      clear: "No scheduled cancellations",
      count: overview.cancel_scheduled.length,
      table: () => (
        <Grid
          minWidth={420}
          columns={[
            { key: "user", label: "Account" },
            { key: "plan", label: "Plan" },
            { key: "end", label: "Ends", align: "right" },
          ]}
        >
          {overview.cancel_scheduled.map((row) => (
            <Row key={row.user_id}>
              <Cell><UserLink id={row.user_id} email={row.email} /></Cell>
              <Cell>{row.plan_id}</Cell>
              <Cell align="right">{shortDate(row.current_period_end)}</Cell>
            </Row>
          ))}
        </Grid>
      ),
    },
    {
      key: "refused",
      title: "Refused Free accounts",
      note: "This month. Clear a refusal to let the account in.",
      tip: "Free credits are per verified account and mailbox. Device ids are abuse signals, not proof of one physical machine. Disposable and aliased mailboxes are checked. Paid plans skip this check.",
      clear: "No Free accounts refused this month",
      count: overview.refused_accounts.length,
      table: () => (
        <Grid
          minWidth={480}
          columns={[
            { key: "user", label: "Account" },
            { key: "why", label: "Reason" },
            { key: "action", label: "", align: "right" },
          ]}
        >
          {overview.refused_accounts.map((row) => (
            <Row key={`${row.user_id}-${row.verdict}`}>
              <Cell><UserLink id={row.user_id} email={row.email} /></Cell>
              <Cell>{REFUSAL_LABEL[row.verdict] ?? row.verdict}</Cell>
              <Cell align="right">
                {canEdit ? <ClearRefusal userId={row.user_id} /> : null}
              </Cell>
            </Row>
          ))}
        </Grid>
      ),
    },
    {
      key: "devices",
      title: "Devices with several accounts",
      note: "Last 90 days, by hashed device id.",
      tip: "Many accounts on one machine is the farming pattern the abuse guard exists for.",
      clear: "No device shared between accounts",
      count: overview.shared_devices.length,
      table: () => (
        <Grid
          minWidth={420}
          columns={[
            { key: "device", label: "Device" },
            { key: "accounts", label: "Accounts", align: "right" },
            { key: "last", label: "Last seen", align: "right" },
          ]}
        >
          {overview.shared_devices.map((row) => (
            <Row key={row.device}>
              <Cell className="font-mono">{row.device}…</Cell>
              <Cell align="right">{num(Number(row.accounts))}</Cell>
              <Cell align="right">{ago(row.last_seen)}</Cell>
            </Row>
          ))}
        </Grid>
      ),
    },
  ];

  const open = checks.filter((check) => check.count > 0);
  const clear = checks.filter((check) => check.count === 0);

  return (
    <div className="space-y-4">
      <PurchasesRead userId={session.userId} through={purchases?.[0]?.recorded_at ?? null} />
      <PageHead
        title="Billing & abuse"
        description="Payments that need action, money that came back, and Free accounts the abuse guard refused. Stripe stays the source of truth."
      />

      <Rail>
        <RailCell
          label="Payment issues"
          value={num(overview.payment_issues.length)}
          sub="Past due, unpaid, incomplete"
          tone={overview.payment_issues.length > 0 ? "warn" : undefined}
        />
        <RailCell
          label="Renewals overdue"
          value={num(overview.renewal_overdue.length)}
          sub="Period ended, not renewed"
          tone={overview.renewal_overdue.length > 0 ? "danger" : undefined}
        />
        <RailCell
          label="Webhook failures"
          value={num(Number(overview.webhook_errors_7d))}
          sub={
            webhookTotal > 0
              ? `${(webhookFailRate * 100).toFixed(1)}% of ${num(webhookTotal)} in 7 days`
              : "No events in 7 days"
          }
          tone={Number(overview.webhook_errors_7d) > 0 ? "danger" : undefined}
        />
        <RailCell
          label="Win-back"
          value={
            Number(winback.offered_30d) > 0
              ? `${num(Number(winback.saved_30d))} of ${num(Number(winback.offered_30d))}`
              : "—"
          }
          sub={
            Number(winback.offered_30d) > 0
              ? `${(saveRate * 100).toFixed(0)}% kept their plan · 30 days`
              : "No offers shown in 30 days"
          }
          tip="30% off for 3 months, offered once per account in the cancellation flow."
        />
      </Rail>

      {open.map((check) => (
        <Deck key={check.key} className="overflow-hidden">
          <DeckHeader title={check.title} note={check.note} tip={check.tip}>
            <span className="text-[12px] font-semibold tabular-nums text-ink">
              {num(check.count)}
            </span>
          </DeckHeader>
          {check.table()}
        </Deck>
      ))}

      {clear.length > 0 ? (
        <Deck>
          <DeckHeader
            title={open.length === 0 ? "All clear" : "Nothing to act on"}
            note={
              open.length === 0
                ? "Every billing and abuse check came back empty."
                : "These checks came back empty."
            }
          />
          <ul className="grid gap-x-6 gap-y-0.5 p-2 sm:grid-cols-2">
            {clear.map((check) => (
              <li key={check.key}>
                <Tip content={check.tip} className="block w-full">
                  <span className="flex items-center gap-2.5 rounded-lg px-2.5 py-2">
                    <Check aria-hidden="true" className="size-3.5 shrink-0 text-ok" />
                    <span className="min-w-0">
                      <span className="block text-[12.5px] font-medium text-ink">{check.title}</span>
                      <span className="block truncate text-[11.5px] text-ink-tertiary">{check.clear}</span>
                    </span>
                  </span>
                </Tip>
              </li>
            ))}
          </ul>
        </Deck>
      ) : null}

      <Deck className="overflow-hidden">
        <DeckHeader
          title="Recent payments"
          note="The latest 100 confirmed payments: subscriptions, renewals and credit packs, before refunds."
        />
        {!purchases?.length ? (
          <Blank icon={CreditCard} title="No payments yet">
            Payments appear here as soon as Stripe confirms them.
          </Blank>
        ) : (
          <Grid
            minWidth={740}
            columns={[
              { key: "account", label: "Account" },
              { key: "product", label: "Product" },
              { key: "type", label: "Type" },
              { key: "amount", label: "Paid", align: "right" },
              { key: "transaction", label: "Transaction" },
              { key: "date", label: "Date", align: "right" },
              { key: "refund", label: "", align: "right" },
            ]}
          >
            {purchases.map((p) => (
              <Row key={p.transaction_id}>
                <Cell>{p.user_id ? <UserLink id={p.user_id} email={null} /> : "Deleted account"}</Cell>
                <Cell>{p.product_id}</Cell>
                <Cell>{p.purchase_type.replaceAll("_", " ")}</Cell>
                <Cell align="right" className="tabular-nums text-ink">
                  {new Intl.NumberFormat("en", { style: "currency", currency: p.currency }).format(Number(p.amount_cents) / 100)}
                </Cell>
                <Cell className="max-w-[180px] truncate font-mono text-[11px] text-ink-faint">{p.transaction_id}</Cell>
                <Cell align="right">{shortDate(p.occurred_at)}</Cell>
                <Cell align="right">
                  <Link href={`/admin/refunds?tx=${encodeURIComponent(p.transaction_id)}`} className="text-ink-tertiary hover:text-brand-300">
                    Refund…
                  </Link>
                </Cell>
              </Row>
            ))}
          </Grid>
        )}
      </Deck>
    </div>
  );
}
