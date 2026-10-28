import type { Metadata } from "next";
import Link from "next/link";
import { Check, ChevronRight, CircleAlert, Inbox, Mail, Search, Sparkles, X } from "lucide-react";
import {
  Blank,
  Chip,
  Deck,
  DeckHeader,
  FIELD,
  MICRO,
  NUM,
  Notice,
  PageHead,
  Rail,
  RailCell,
  ReadOnlyNote,
  Tip,
  ago,
  money,
  shortDate,
  num,
  type SignalTone,
} from "@/components/console/kit";
import { withAdmin } from "@/lib/admin";
import { createClient } from "@/lib/supabase/server";
import { requireSupabaseData } from "@/lib/supabase/result";
import { cn } from "@/lib/utils";
import { DecisionForm, DraftForm, ReplyForm, SendEmailForm, TestSendForm } from "./refund-forms";

export const metadata: Metadata = { title: "Refunds" };
export const dynamic = "force-dynamic";

type RefundCheck = { key: string; label: string; status: "pass" | "warn" | "fail"; detail: string };
type Eligibility = {
  rule: string;
  verdict: "eligible" | "review" | "ineligible";
  summary: string;
  refundable_cents: number;
  suggested_cents: number;
  cancels_subscription: boolean;
  checks: RefundCheck[];
  hours_since?: number;
  window_hours?: number | null;
  credits_used?: number;
  allowance?: number | null;
};
type QueueRow = {
  id: string;
  transaction_id: string;
  user_id: string | null;
  email: string | null;
  source: "customer" | "admin";
  category: string;
  reason: string | null;
  status: "pending" | "processing" | "refunded" | "declined" | "failed";
  amount_cents: number | null;
  error: string | null;
  admin_note: string | null;
  subscription_canceled: boolean;
  decided_at: string | null;
  created_at: string;
  product_name: string;
  purchase_type: "subscription" | "renewal" | "credit_pack";
  paid_cents: number;
  currency: string;
  occurred_at: string;
  eligibility: Eligibility;
  customer_message: string | null;
  ai: { category: string; recommendation: "approve" | "decline" | "review"; reason: string; model: string } | null;
  email_drafts: { approve?: { subject: string; body: string }; decline?: { subject: string; body: string } } | null;
  email_kind: "approve" | "decline" | null;
  email_subject: string | null;
  email_status: "sent" | "skipped_demo" | "failed" | null;
  email_error: string | null;
  email_sent_at: string | null;
};
type Queue = {
  rows: QueueRow[];
  counts: {
    pending: number;
    processing: number;
    failed: number;
    refunded_30d: number;
    declined_30d: number;
    refunded_cents_30d: number;
    unsent_emails: number;
  };
};
type Customer = {
  id: string;
  email: string;
  full_name: string | null;
  country: string | null;
  created_at: string;
  last_sign_in_at: string | null;
  email_confirmed: boolean;
  suspended: boolean;
  plan_name: string;
  status: string | null;
  cancel_at_period_end: boolean;
  period_end: string | null;
  credit_limit: number;
  credits_used: number;
  pack_credits: number;
  paid_cents: number;
  refunds: number;
  linked_accounts: number;
};
type PaymentCheck = {
  transaction_id: string;
  user_id: string | null;
  email: string | null;
  product_name: string;
  purchase_type: QueueRow["purchase_type"];
  paid_cents: number;
  currency: string;
  occurred_at: string;
  refunded_cents: number;
  open_request: string | null;
  eligibility: Eligibility;
};

const VIEWS = [
  { key: "open", label: "Open" },
  { key: "refunded", label: "Refunded" },
  { key: "declined", label: "Declined" },
] as const;

const VERDICT: Record<Eligibility["verdict"], { label: string; tone: SignalTone; bar: string }> = {
  eligible: { label: "Meets policy", tone: "ok", bar: "bg-ok" },
  review: { label: "Review", tone: "warn", bar: "bg-warn" },
  ineligible: { label: "Outside policy", tone: "danger", bar: "bg-danger" },
};

const RULE_LABEL: Record<string, string> = {
  new_subscription: "New subscription: 48 h, ≤5% used, once per customer",
  renewal: "Renewal: 7 days, ≤5% used, once a year",
  credit_pack: "Credit pack: 14 days, unused",
  duplicate: "Duplicate charge: always refunded",
  plan_change: "Upgrade or return: final once used",
};

const CATEGORY_LABEL: Record<string, string> = {
  changed_mind: "Changed mind",
  not_working: "Reports a fault",
  duplicate: "Charged twice",
  unauthorized: "Not authorised",
  other: "Other",
};

const TYPE_LABEL: Record<QueueRow["purchase_type"], string> = {
  subscription: "subscription",
  renewal: "renewal",
  credit_pack: "pack",
};

function paid(cents: number, currency: string) {
  return new Intl.NumberFormat("en-US", { style: "currency", currency }).format(cents / 100);
}

/** Two or three words per check; the full sentence lives in the tooltip and in Details. */
function chipText(check: RefundCheck, e: Eligibility): string {
  const ok = check.status === "pass";
  switch (check.key) {
    case "window":
      return ok ? `${e.hours_since ?? "?"}h of ${e.window_hours ?? "?"}h` : check.status === "warn" ? "Late · fault window" : "Too late";
    case "usage": {
      if (e.allowance && e.allowance > 0) return `${Math.round((100 * Number(e.credits_used ?? 0)) / e.allowance * 10) / 10}% used`;
      return `${Number(e.credits_used ?? 0)} credits used`;
    }
    case "once": return ok ? "First refund" : "Refunded before";
    case "promo": return check.status === "fail" ? "Promo code" : "Discounted";
    case "pack": return ok ? "Unused" : check.status === "warn" ? "No credit lot" : "Credits used";
    case "duplicate": return "Duplicate";
    case "linked": return "Shared device";
    case "repeat": return "Earlier refunds";
    case "outside": return "Stripe refunds";
    case "claim": return "Customer report";
    case "refundable": return check.status === "fail" ? "Fully refunded" : "Partly refunded";
    case "account": return "Account deleted";
    case "rule": return "Upgrade";
    case "reversed": return "Reversed";
    default: return check.label;
  }
}

function StatusIcon({ status }: { status: RefundCheck["status"] }) {
  const Icon = status === "pass" ? Check : status === "warn" ? CircleAlert : X;
  return (
    <Icon
      aria-label={status}
      className={cn("size-3 shrink-0", status === "pass" ? "text-ok" : status === "warn" ? "text-warn" : "text-danger")}
      strokeWidth={2.5}
    />
  );
}

function CheckChips({ e }: { e: Eligibility }) {
  return (
    <ul className="flex flex-wrap gap-1">
      {e.checks.map((check) => (
        <li key={check.key}>
          <Tip content={check.detail}>
            <span
              className={cn(
                "inline-flex h-5.5 items-center gap-1 rounded-md px-1.5 text-[11px] font-medium",
                check.status === "pass" ? "bg-white/[0.04] text-ink-secondary" : check.status === "warn" ? "bg-warn/[0.08] text-warn" : "bg-danger/[0.08] text-danger",
              )}
            >
              <StatusIcon status={check.status} />
              {chipText(check, e)}
            </span>
          </Tip>
        </li>
      ))}
    </ul>
  );
}

function Details({ e, reason, category }: { e: Eligibility; reason?: string | null; category?: string }) {
  return (
    <details className="group/details">
      <summary className="inline-flex cursor-pointer list-none items-center gap-1 text-[11.5px] text-ink-tertiary transition-colors hover:text-ink-secondary [&::-webkit-details-marker]:hidden">
        <ChevronRight aria-hidden="true" className="size-3 transition-transform duration-200 ease-out group-open/details:rotate-90" />
        Details
      </summary>
      <div className="mt-2 space-y-2 rounded-lg bg-white/[0.025] p-2.5">
        <p className="text-[11.5px] text-ink-tertiary">{RULE_LABEL[e.rule] ?? e.rule}</p>
        <ul className="space-y-1">
          {e.checks.map((check) => (
            <li key={check.key} className="flex items-start gap-1.5 text-[12px] leading-snug">
              <span className="mt-0.5"><StatusIcon status={check.status} /></span>
              <span><span className="text-ink">{check.label}</span> <span className="text-ink-tertiary">· {check.detail}</span></span>
            </li>
          ))}
        </ul>
        {reason ? (
          <p className="whitespace-pre-line border-t border-hairline-subtle pt-2 text-[12px] text-ink-secondary">
            <span className="text-ink-tertiary">{category ? `${CATEGORY_LABEL[category] ?? category}: ` : ""}</span>“{reason}”
          </p>
        ) : null}
      </div>
    </details>
  );
}

/** Who, what and how much on the left; amount and verdict on the right. */
function Headline({
  email,
  userId,
  product,
  type,
  amountCents,
  currency,
  occurredAt,
  verdict,
}: {
  email: string | null;
  userId: string | null;
  product: string;
  type: QueueRow["purchase_type"];
  amountCents: number;
  currency: string;
  occurredAt: string;
  verdict: Eligibility["verdict"];
}) {
  return (
    <div className="flex items-start justify-between gap-3">
      <div className="min-w-0">
        <p className="truncate text-[13px] font-semibold text-ink">
          {userId ? (
            <Link href={`/admin/users/${userId}`} className="hover:text-brand-300">{email ?? userId.slice(0, 8)}</Link>
          ) : "Deleted account"}
        </p>
        <p className="text-[11.5px] text-ink-tertiary">
          {product} {TYPE_LABEL[type]} · paid {ago(occurredAt)}
        </p>
      </div>
      <div className="flex shrink-0 flex-col items-end gap-1">
        <span className={cn(NUM, "text-[14px] font-semibold text-ink")}>{paid(amountCents, currency)}</span>
        <Chip tone={VERDICT[verdict].tone}>{VERDICT[verdict].label}</Chip>
      </div>
    </div>
  );
}

const REC: Record<"approve" | "decline" | "review", { label: string; tone: SignalTone }> = {
  approve: { label: "AI: approve", tone: "ok" },
  decline: { label: "AI: decline", tone: "danger" },
  review: { label: "AI: your call", tone: "warn" },
};

/** What the AI read from the email, in one line. */
function AiVerdict({ ai }: { ai: NonNullable<QueueRow["ai"]> }) {
  return (
    <div className="flex flex-wrap items-center gap-1.5 rounded-lg bg-white/[0.025] px-2.5 py-1.5 text-[12px]">
      <Sparkles aria-hidden="true" className="size-3.5 text-brand-300" />
      <Chip tone={REC[ai.recommendation].tone}>{REC[ai.recommendation].label}</Chip>
      <span className="text-ink-secondary">{CATEGORY_LABEL[ai.category] ?? ai.category}</span>
      {ai.reason ? <span className="min-w-0 flex-1 text-ink-tertiary">· {ai.reason}</span> : null}
    </div>
  );
}

function EmailStatus({ row }: { row: QueueRow }) {
  if (row.email_status === "sent") {
    return <span className="text-ink-tertiary"> · <Mail aria-hidden="true" className="inline size-3 -translate-y-px" /> emailed {row.email_sent_at ? ago(row.email_sent_at) : ""}</span>;
  }
  if (row.email_status === "skipped_demo") return <span className="text-ink-faint"> · demo address, not emailed</span>;
  if (row.email_status === "failed") return <span className="text-danger"> · email failed</span>;
  return null;
}

function RequestCard({ row, canEdit }: { row: QueueRow; canEdit: boolean }) {
  const e = row.eligibility;
  const open = row.status === "pending" || row.status === "failed" || row.status === "processing";
  return (
    <li className="relative space-y-2.5 px-4 py-3.5 pl-5">
      <span aria-hidden="true" className={cn("absolute inset-y-3.5 left-0 w-[3px] rounded-r-full", open ? VERDICT[e.verdict].bar : "bg-white/10")} />
      <Headline
        email={row.email}
        userId={row.user_id}
        product={row.product_name}
        type={row.purchase_type}
        amountCents={row.paid_cents}
        currency={row.currency}
        occurredAt={row.occurred_at}
        verdict={e.verdict}
      />

      <p className="text-[12.5px] leading-snug text-ink-secondary">
        {row.source === "admin" ? "Opened by admin" : CATEGORY_LABEL[row.category] ?? row.category}
        <span className="text-ink-faint"> · </span>
        <span className={e.verdict === "eligible" ? "text-ok" : e.verdict === "review" ? "text-warn" : "text-danger"}>{e.summary}</span>
      </p>

      {row.customer_message || row.reason ? (
        <p className="truncate text-[12px] italic text-ink-tertiary" title={row.customer_message ?? row.reason ?? ""}>
          “{row.customer_message ?? row.reason}”
        </p>
      ) : null}

      {row.ai ? <AiVerdict ai={row.ai} /> : null}

      <CheckChips e={e} />

      {row.status === "failed" && row.error ? <Notice status="error">{row.error}</Notice> : null}

      {open ? (
        row.status === "processing" ? (
          <p className="text-[12px] text-info">Refunding… refresh in a minute.</p>
        ) : canEdit ? (
          row.ai && row.email_drafts ? (
            <div className="space-y-2">
            <ReplyForm
              requestId={row.id}
              drafts={row.email_drafts}
              initial={row.ai.recommendation === "approve" || (row.ai.recommendation === "review" && e.verdict === "eligible") ? "approve" : "decline"}
              suggestedCents={e.suggested_cents}
              maxCents={e.refundable_cents}
              currency={row.currency}
              cancelsSubscription={e.cancels_subscription}
            />
              <details className="group/redraft">
                <summary className="inline-flex cursor-pointer list-none items-center gap-1 text-[11.5px] text-ink-tertiary transition-colors hover:text-ink-secondary [&::-webkit-details-marker]:hidden">
                  <ChevronRight aria-hidden="true" className="size-3 transition-transform duration-200 ease-out group-open/redraft:rotate-90" />
                  Redraft (new email from the customer)
                </summary>
                <div className="mt-2"><DraftForm requestId={row.id} message={row.customer_message} /></div>
              </details>
              <details className="group/test">
                <summary className="inline-flex cursor-pointer list-none items-center gap-1 text-[11.5px] text-ink-tertiary transition-colors hover:text-ink-secondary [&::-webkit-details-marker]:hidden">
                  <ChevronRight aria-hidden="true" className="size-3 transition-transform duration-200 ease-out group-open/test:rotate-90" />
                  Send a test copy
                </summary>
                <div className="mt-2">
                  <TestSendForm requestId={row.id} kind={row.ai.recommendation === "decline" ? "decline" : "approve"} />
                </div>
              </details>
            </div>
          ) : (
            <div className="space-y-3">
              <DraftForm requestId={row.id} message={row.customer_message ?? row.reason} />
              <DecisionForm
                requestId={row.id}
                suggestedCents={e.refundable_cents > 0 ? e.suggested_cents : 0}
                maxCents={e.refundable_cents}
                currency={row.currency}
                cancelsSubscription={e.refundable_cents > 0 && e.cancels_subscription}
                primary={e.verdict === "eligible" && e.refundable_cents > 0}
              />
            </div>
          )
        ) : (
          <ReadOnlyNote />
        )
      ) : (
        <p className="text-[12px] text-ink-secondary">
          {row.status === "refunded" ? (
            <span className="text-ok">Refunded {row.amount_cents ? paid(row.amount_cents, row.currency) : ""}</span>
          ) : (
            <span className="text-ink">Declined</span>
          )}
          {row.subscription_canceled ? " · plan cancelled" : ""}
          {row.decided_at ? ` · ${ago(row.decided_at)}` : ""}
          {row.admin_note ? <span className="text-ink-tertiary"> · {row.admin_note}</span> : null}
          <EmailStatus row={row} />
        </p>
      )}

      {!open && canEdit && row.email_drafts && row.email_status !== "sent" && row.email_status !== "skipped_demo" ? (
        <SendEmailForm
          requestId={row.id}
          kind={row.status === "refunded" ? "approve" : "decline"}
          subject={row.email_subject ?? row.email_drafts[row.status === "refunded" ? "approve" : "decline"]?.subject ?? ""}
          body={row.email_drafts[row.status === "refunded" ? "approve" : "decline"]?.body ?? ""}
        />
      ) : null}

      <Details e={e} reason={row.reason} category={row.source === "customer" ? row.category : undefined} />
    </li>
  );
}

function PaymentLookup({ value }: { value: string }) {
  return (
    <form method="get" action="/admin/refunds" className="relative">
      <label htmlFor="refund-q" className="sr-only">Find payments by customer email or transaction id</label>
      <Search aria-hidden="true" className="pointer-events-none absolute left-2.5 top-1/2 size-3.5 -translate-y-1/2 text-ink-faint" />
      <input
        id="refund-q"
        name="q"
        type="search"
        defaultValue={value}
        placeholder="Customer email or payment id"
        maxLength={254}
        className={cn(FIELD, "w-72 pl-8")}
      />
    </form>
  );
}

function Fact({ label, value, tone }: { label: string; value: React.ReactNode; tone?: "ok" | "warn" | "danger" }) {
  return (
    <div className="min-w-0">
      <dt className="text-[11px] text-ink-tertiary">{label}</dt>
      <dd className={cn(NUM, "truncate text-[13px] font-medium", tone === "warn" ? "text-warn" : tone === "danger" ? "text-danger" : tone === "ok" ? "text-ok" : "text-ink")}>{value}</dd>
    </div>
  );
}

/** The account behind the search, in one glance. */
function CustomerCard({ c }: { c: Customer }) {
  const unlimited = c.credit_limit < 0;
  const usedShare = unlimited || c.credit_limit === 0 ? 0 : c.credits_used / c.credit_limit;
  return (
    <div className="space-y-3 border-b border-hairline-subtle px-4 py-3.5">
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div className="min-w-0">
          <Link href={`/admin/users/${c.id}`} className="block truncate text-[14px] font-semibold text-ink hover:text-brand-300">
            {c.full_name || c.email}
          </Link>
          <p className="truncate text-[11.5px] text-ink-tertiary">
            {c.email}{c.country ? ` · ${c.country}` : ""} · joined {shortDate(c.created_at)}
          </p>
        </div>
        <div className="flex flex-wrap gap-1">
          {c.suspended ? <Chip tone="danger">Suspended</Chip> : null}
          {!c.email_confirmed ? <Chip tone="warn">Email unverified</Chip> : null}
          {c.linked_accounts > 0 ? <Chip tone="warn">{c.linked_accounts} linked account{c.linked_accounts > 1 ? "s" : ""}</Chip> : null}
          {c.refunds > 0 ? <Chip tone="warn">{c.refunds} earlier refund{c.refunds > 1 ? "s" : ""}</Chip> : null}
        </div>
      </div>
      <dl className="grid grid-cols-2 gap-x-4 gap-y-2.5 sm:grid-cols-3 lg:grid-cols-6">
        <Fact label="Plan" value={`${c.plan_name}${c.status && c.status !== "active" ? ` · ${c.status.replaceAll("_", " ")}` : ""}`} tone={c.status === "past_due" ? "danger" : undefined} />
        <Fact label={c.cancel_at_period_end ? "Ends" : "Renews"} value={c.period_end ? shortDate(c.period_end) : "—"} tone={c.cancel_at_period_end ? "warn" : undefined} />
        <Fact label="Credits this period" value={unlimited ? `${num(c.credits_used)} · no cap` : `${num(c.credits_used)} / ${num(c.credit_limit)}`} tone={usedShare > 0.05 ? "warn" : undefined} />
        <Fact label="Pack credits" value={num(c.pack_credits)} />
        <Fact label="Paid (net)" value={money(c.paid_cents)} />
        <Fact label="Last sign-in" value={c.last_sign_in_at ? ago(c.last_sign_in_at) : "Never"} />
      </dl>
    </div>
  );
}

/** One payment from a search, for a request that came in by email. */
function PaymentCard({ payment, canEdit }: { payment: PaymentCheck; canEdit: boolean }) {
  const e = payment.eligibility;
  return (
    <li className="relative space-y-2.5 px-4 py-3.5 pl-5">
      <span aria-hidden="true" className={cn("absolute inset-y-3.5 left-0 w-[3px] rounded-r-full", VERDICT[e.verdict].bar)} />
      <Headline
        email={payment.email}
        userId={payment.user_id}
        product={payment.product_name}
        type={payment.purchase_type}
        amountCents={payment.paid_cents}
        currency={payment.currency}
        occurredAt={payment.occurred_at}
        verdict={e.verdict}
      />
      <p className={cn("text-[12.5px]", e.verdict === "eligible" ? "text-ok" : e.verdict === "review" ? "text-warn" : "text-danger")}>
        {e.summary}
      </p>
      <CheckChips e={e} />
      {payment.open_request ? (
        <p className="text-[12px] text-ink-secondary">In the queue below. Decide and reply there.</p>
      ) : !canEdit ? (
        <ReadOnlyNote />
      ) : payment.user_id && e.refundable_cents > 0 ? (
        <DraftForm transactionId={payment.transaction_id} />
      ) : null}
      <Details e={e} />
    </li>
  );
}

export default async function AdminRefundsPage({
  searchParams,
}: {
  searchParams: Promise<{ view?: string; before?: string; q?: string; tx?: string }>;
}) {
  const params = await searchParams;
  const view = VIEWS.some((v) => v.key === params.view) ? params.view! : "open";
  const before = params.before && !Number.isNaN(Date.parse(params.before)) ? params.before : null;
  // `tx` is what the Billing page links with; `q` is the search box.
  const query = (params.q ?? params.tx ?? "").trim().slice(0, 254) || null;

  const supabase = await createClient();
  const [session, [queueResult, searchResult]] = await withAdmin(() =>
    Promise.all([
      supabase.rpc("admin_refund_queue", { p_view: view, p_limit: 25, p_before: before }),
      query ? supabase.rpc("admin_customer_lookup", { p_query: query }) : Promise.resolve(null),
    ]),
  );
  const canEdit = session.role === "admin";
  const queue = requireSupabaseData(queueResult, "load the refund queue") as Queue;
  const lookup = searchResult
    ? (requireSupabaseData(searchResult, "look up this customer") as { customer: Customer | null; payments: PaymentCheck[] } | null)
    : undefined;
  const { counts } = queue;
  const last = queue.rows.at(-1);
  const waiting = Number(counts.pending) + Number(counts.failed);
  const ready = view === "open" ? queue.rows.filter((r) => r.status === "pending" && r.eligibility.verdict === "eligible").length : null;

  return (
    <div className="space-y-4">
      <PageHead title="Refunds" description="Search the customer, paste their email, let AI draft the reply, then refund or decline.">
        <PaymentLookup value={query ?? ""} />
      </PageHead>

      <Rail>
        <RailCell label="Waiting" value={num(waiting)} sub="To decide" tone={waiting > 0 ? "warn" : undefined} />
        <RailCell label="Meets policy" value={ready === null ? "—" : num(ready)} sub="Safe to refund" tone={ready ? "ok" : undefined} />
        <RailCell label="Failed" value={num(Number(counts.failed))} sub="Stripe refused" tone={Number(counts.failed) > 0 ? "danger" : undefined} />
        <RailCell
          label="Refunded"
          value={money(Number(counts.refunded_cents_30d))}
          sub={Number(counts.unsent_emails) > 0 ? `${num(Number(counts.unsent_emails))} ${Number(counts.unsent_emails) === 1 ? "reply" : "replies"} not sent` : `${num(Number(counts.refunded_30d))} in 30 days`}
          tone={Number(counts.unsent_emails) > 0 ? "warn" : undefined}
        />
      </Rail>

      {lookup !== undefined ? (
        <Deck className="overflow-hidden">
          {!lookup ? (
            <Blank icon={Search} title="Nobody found">
              Search the exact email on the account, or an in_… / pi_… payment id.
            </Blank>
          ) : (
            <>
              {lookup.customer ? <CustomerCard c={lookup.customer} /> : null}
              {lookup.payments.length === 0 ? (
                <Blank icon={Inbox} title="No payments in 12 months">This account has not paid us recently.</Blank>
              ) : (
                <ul className="divide-y divide-hairline-subtle">
                  {lookup.payments.map((payment) => (
                    <PaymentCard key={payment.transaction_id} payment={payment} canEdit={canEdit} />
                  ))}
                </ul>
              )}
            </>
          )}
        </Deck>
      ) : null}

      <Deck className="overflow-hidden">
        <DeckHeader title="Requests" note="Newest first">
          <nav aria-label="Request status" className="inline-flex items-center gap-0.5 rounded-lg border border-hairline-subtle bg-surface-sunken p-0.5">
            {VIEWS.map((v) => (
              <Link
                key={v.key}
                href={v.key === "open" ? "/admin/refunds" : `/admin/refunds?view=${v.key}`}
                aria-current={v.key === view ? "page" : undefined}
                className={cn(
                  MICRO,
                  "inline-flex items-center gap-1.5 rounded-md px-2.5 py-1.5 transition-colors duration-150",
                  v.key === view ? "bg-white/[0.07] text-ink" : "text-ink-tertiary hover:text-ink-secondary",
                )}
              >
                {v.label}
                {v.key === "open" && waiting > 0 ? (
                  <span className={cn(NUM, "rounded bg-warn/15 px-1 text-[10.5px] text-warn")}>{num(waiting)}</span>
                ) : null}
                {v.key === "declined" && Number(counts.declined_30d) > 0 ? (
                  <span className={cn(NUM, "text-[10.5px] text-ink-faint")}>{num(Number(counts.declined_30d))}</span>
                ) : null}
              </Link>
            ))}
          </nav>
        </DeckHeader>
        {queue.rows.length === 0 ? (
          <Blank icon={Inbox} title={before ? "No older requests" : view === "open" ? "Nothing to decide" : "None yet"}>
            {view === "open" ? "Refunds you start from a search wait here if Stripe needs a retry." : "Decided requests appear here."}
          </Blank>
        ) : (
          <ul className="divide-y divide-hairline-subtle">
            {queue.rows.map((row) => (
              <RequestCard key={row.id} row={row} canEdit={canEdit} />
            ))}
          </ul>
        )}
        {(before || queue.rows.length === 25) && (
          <div className="flex items-center justify-between gap-3 border-t border-hairline-subtle px-4 py-2.5">
            {before ? (
              <Link href={view === "open" ? "/admin/refunds" : `/admin/refunds?view=${view}`} className={cn(MICRO, "text-ink-secondary hover:text-ink")}>
                ‹ Newest
              </Link>
            ) : <span />}
            {queue.rows.length === 25 && last ? (
              <Link href={`/admin/refunds?view=${view}&before=${encodeURIComponent(last.created_at)}`} className={cn(MICRO, "text-ink-secondary hover:text-ink")}>
                Older ›
              </Link>
            ) : null}
          </div>
        )}
      </Deck>
    </div>
  );
}
