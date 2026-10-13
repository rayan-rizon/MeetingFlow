import type { Metadata } from "next";
import Link from "next/link";
import { CreditCard, ShieldAlert, Webhook } from "lucide-react";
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
  ago,
  num,
  shortDate,
} from "@/components/console/kit";
import { requireAdmin } from "@/lib/admin";
import { createClient } from "@/lib/supabase/server";
import { requireSupabaseData } from "@/lib/supabase/result";
import { ClearRefusal } from "./clear-refusal";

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

function UserLink({ id, email }: { id: string; email: string | null }) {
  return (
    <Link href={`/admin/users/${id}`} className="text-ink hover:text-brand-300">
      {email ?? id.slice(0, 8)}
    </Link>
  );
}

export default async function AdminBillingPage() {
  const session = await requireAdmin();
  const canEdit = session.role === "admin";

  const supabase = await createClient();
  const purchases = requireSupabaseData(await supabase.from("confirmed_purchases")
    .select("transaction_id,user_id,product_id,purchase_type,amount_cents,currency,occurred_at")
    .order("occurred_at", { ascending: false }).limit(100), "load confirmed purchases");
  const [overviewResult, winbackResult] = await Promise.all([
    supabase.rpc("admin_billing_abuse_overview"),
    supabase.rpc("admin_winback_stats"),
  ]);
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

  const refusalTotal = Object.values(overview.free_refusals ?? {}).reduce(
    (sum, n) => sum + Number(n),
    0,
  );
  const webhookTotal = Number(overview.webhook_ok_7d) + Number(overview.webhook_errors_7d);
  const webhookFailRate = webhookTotal > 0 ? Number(overview.webhook_errors_7d) / webhookTotal : 0;

  return (
    <div className="space-y-4">
      <PageHead
        eyebrow="Commerce"
        title="Billing & abuse"
        description="Accounts whose payments need attention, money that came back, and Free accounts the abuse guard refused. Stripe stays the source of truth for payments; this is the list to act on."
      />

      <Deck>
        <DeckHeader label="Payments" title="Confirmed purchases" note="Latest 100 live payments recorded since purchase tracking was enabled. Includes desktop purchases, renewals, and credit packs. Amounts are collected gross payments before refunds, separate from estimated MRR." />
        {!purchases?.length ? <Blank>No confirmed purchases recorded yet.</Blank> : <Grid minWidth={680} columns={[
          { key: "account", label: "Account" }, { key: "product", label: "Product" },
          { key: "type", label: "Type" }, { key: "amount", label: "Paid", align: "right" },
          { key: "transaction", label: "Transaction" }, { key: "date", label: "Date", align: "right" },
        ]}>
          {purchases.map(p => <Row key={p.transaction_id}>
            <Cell>{p.user_id ? <UserLink id={p.user_id} email={null} /> : "Deleted account"}</Cell>
            <Cell>{p.product_id}</Cell><Cell>{p.purchase_type.replaceAll("_", " ")}</Cell>
            <Cell align="right">{new Intl.NumberFormat("en", { style: "currency", currency: p.currency }).format(Number(p.amount_cents)/100)}</Cell>
            <Cell>{p.transaction_id}</Cell><Cell align="right">{shortDate(p.occurred_at)}</Cell>
          </Row>)}
        </Grid>}
      </Deck>

      <Rail>
        <RailCell
          label="Payment issues"
          value={num(overview.payment_issues.length)}
          sub="past due, unpaid, incomplete"
          tone={overview.payment_issues.length > 0 ? "warn" : undefined}
        />
        <RailCell
          label="Renewal overdue"
          value={num(overview.renewal_overdue.length)}
          sub="period ended, no renewal yet"
          tone={overview.renewal_overdue.length > 0 ? "danger" : undefined}
        />
        <RailCell
          label="Free refusals"
          value={num(refusalTotal)}
          sub="this month"
        />
        <RailCell
          label="Webhook failures"
          value={num(Number(overview.webhook_errors_7d))}
          sub={`${(webhookFailRate * 100).toFixed(1)}% of ${num(webhookTotal)} in 7 days`}
          tone={Number(overview.webhook_errors_7d) > 0 ? "danger" : undefined}
        />
      </Rail>

      <Deck>
        <DeckHeader
          label="Payments"
          tone="warn"
          title="Payment issues"
          note="A failed renewal keeps the plan for 7 days at a reduced allowance, then drops to Free; Stripe retries for 14 days and then cancels."
        />
        {overview.payment_issues.length === 0 ? (
          <Blank icon={CreditCard}>No failed or incomplete payments.</Blank>
        ) : (
          <Grid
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
                <Cell><Chip tone={row.status === "past_due" ? "warn" : "danger"}>{row.status}</Chip></Cell>
                <Cell>{row.in_payment_grace ? `${row.effective_plan} (grace)` : row.effective_plan}</Cell>
                <Cell align="right">{row.grace_ends_at ? shortDate(row.grace_ends_at) : "—"}</Cell>
              </Row>
            ))}
          </Grid>
        )}
      </Deck>

      <div className="grid gap-4 lg:grid-cols-2">
        <Deck>
          <DeckHeader
            label="Renewals"
            tone="danger"
            title="Renewal overdue"
            note="Paid rows past their period end. Stripe renews within about an hour; after 3 days without one the account falls back to Free. Check the webhook if this is not empty."
          />
          {overview.renewal_overdue.length === 0 ? (
            <Blank>Every paid period is current.</Blank>
          ) : (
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
          )}
        </Deck>

        <Deck>
          <DeckHeader
            label="Win-back"
            tone="ok"
            title="Retention offer"
            note={`30% off for 3 months, offered once per account in the cancellation flow. ${num(Number(winback.saved_30d))} of ${num(Number(winback.offered_30d))} kept their subscription in the last 30 days (${(saveRate * 100).toFixed(0)}%).`}
          />
          {winback.recent.length === 0 ? (
            <Blank>No retention offers shown yet.</Blank>
          ) : (
            <Grid
              minWidth={420}
              columns={[
                { key: "user", label: "Account" },
                { key: "offered", label: "Offered", align: "right" },
                { key: "result", label: "Result", align: "right" },
              ]}
            >
              {winback.recent.map((row) => (
                <Row key={row.user_id}>
                  <Cell><UserLink id={row.user_id} email={row.email} /></Cell>
                  <Cell align="right">{ago(row.offered_at)}</Cell>
                  <Cell align="right">
                    {row.redeemed_at ? <Chip tone="ok">Saved</Chip> : <Chip>Offered</Chip>}
                  </Cell>
                </Row>
              ))}
            </Grid>
          )}
        </Deck>

        <Deck>
          <DeckHeader
            label="Churn"
            title="Cancelling at period end"
            note="Still paid until the date shown — the window for a win-back offer."
          />
          {overview.cancel_scheduled.length === 0 ? (
            <Blank>No scheduled cancellations.</Blank>
          ) : (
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
          )}
        </Deck>
      </div>

      <Deck>
        <DeckHeader
          label="Reversals"
          tone="danger"
          title="Refunded and disputed credit packs"
          note="Credits are taken back in proportion to the refund; a dispute takes all of them and also cancels a disputed subscription."
        />
        {overview.pack_reversals.length === 0 ? (
          <Blank>No refunds or disputes on credit packs.</Blank>
        ) : (
          <Grid
            columns={[
              { key: "user", label: "Account" },
              { key: "pack", label: "Pack" },
              { key: "amount", label: "Paid", align: "right" },
              { key: "revoked", label: "Revoked", align: "right" },
              { key: "when", label: "When", align: "right" },
            ]}
          >
            {overview.pack_reversals.map((row, index) => (
              <Row key={`${row.user_id}-${index}`}>
                <Cell><UserLink id={row.user_id} email={row.email} /></Cell>
                <Cell>{row.pack_id}</Cell>
                <Cell align="right">{(row.amount_cents / 100).toFixed(2)} {row.currency}</Cell>
                <Cell align="right">{num(row.credits_revoked)} / {num(row.credits_granted)}</Cell>
                <Cell align="right">{ago(row.revoked_at)}</Cell>
              </Row>
            ))}
          </Grid>
        )}
      </Deck>

      <div className="grid gap-4 lg:grid-cols-2">
        <Deck>
          <DeckHeader
            label="Abuse guard"
            tone="brand"
            title="Refused Free accounts (this month)"
            note="Free credits are per verified account/mailbox. Client device IDs are abuse signals, not attested physical identity. Disposable and aliased mailboxes are checked. Paid plans bypass Free admission."
          />
          {overview.refused_accounts.length === 0 ? (
            <Blank icon={ShieldAlert}>No Free accounts refused this month.</Blank>
          ) : (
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
          )}
        </Deck>

        <Deck>
          <DeckHeader
            label="Devices"
            title="Devices with several accounts (90 days)"
            note="Hashed device ids. Many accounts on one machine is the farming pattern the guard exists for."
          />
          {overview.shared_devices.length === 0 ? (
            <Blank>No device has been used by more than one account.</Blank>
          ) : (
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
          )}
        </Deck>
      </div>

      <Deck>
        <DeckHeader
          label="Stripe"
          tone={Number(overview.webhook_errors_7d) > 0 ? "danger" : "ok"}
          title="Webhook failures"
          note="Stripe retries a failed delivery for 3 days. A lasting failure means plans stop following payments — fix it before the retries run out."
        />
        {overview.webhook_recent_errors.length === 0 ? (
          <Blank icon={Webhook}>No webhook failures recorded.</Blank>
        ) : (
          <Grid
            minWidth={420}
            columns={[
              { key: "event", label: "Event" },
              { key: "error", label: "Error" },
              { key: "when", label: "When", align: "right" },
            ]}
          >
            {overview.webhook_recent_errors.map((row, index) => (
              <Row key={`${row.created_at}-${index}`}>
                <Cell className="font-mono">{row.event_type}</Cell>
                <Cell>{row.error_code ?? "—"}</Cell>
                <Cell align="right">{ago(row.created_at)}</Cell>
              </Row>
            ))}
          </Grid>
        )}
      </Deck>
    </div>
  );
}
