"use client";

import { useState } from "react";
import { useFormStatus } from "react-dom";
import { Sparkles } from "lucide-react";
import { useAdminAction } from "@/components/console/use-admin-action";
import { ActionResult } from "@/components/console/action-result";
import { Button, FIELD } from "@/components/console/kit";
import { cn } from "@/lib/utils";
import { decideRefund, draftRefundReply, sendRefundEmail, sendTestRefundEmail } from "../actions";

function Submit({ intent, tone, children }: { intent: "refund" | "decline"; tone: "brand" | "outline"; children: string }) {
  const { pending, data } = useFormStatus();
  const mine = pending && (data?.get("intent") ?? "refund") === intent;
  return (
    <Button
      type="submit"
      name="intent"
      value={intent}
      tone={tone}
      disabled={pending}
      loading={mine}
      className="h-8 shrink-0 px-3.5 active:scale-[0.97]"
    >
      {children}
    </Button>
  );
}

/**
 * The whole decision on one line: amount, optional note, Decline, Refund.
 *
 * Inside the policy Refund is the primary button. Under review the amount is
 * pre-filled but both buttons weigh the same. Outside the policy the box starts
 * empty, so refunding anyway has to be typed on purpose.
 */
export function DecisionForm({
  requestId,
  transactionId,
  suggestedCents,
  maxCents,
  currency,
  cancelsSubscription,
  primary,
}: {
  /** Only a request that meets the policy gets the one-click primary button. */
  primary: boolean;
  requestId?: string;
  transactionId?: string;
  suggestedCents: number;
  maxCents: number;
  currency: string;
  cancelsSubscription: boolean;
}) {
  const { state, action, formProps } = useAdminAction(decideRefund);
  if (state.status === "success") return <ActionResult state={state} />;
  const id = requestId ?? transactionId ?? "payment";
  const recommended = suggestedCents > 0;
  const symbol = currency === "USD" ? "$" : `${currency} `;

  return (
    <form {...formProps} action={action} className="space-y-1.5">
      {requestId ? <input type="hidden" name="request_id" value={requestId} /> : null}
      {transactionId ? <input type="hidden" name="transaction_id" value={transactionId} /> : null}
      <input type="hidden" name="max_cents" value={maxCents} />
      <input type="hidden" name="currency" value={currency} />
      <div className="flex flex-wrap items-center gap-2">
        <label className="relative w-28 shrink-0">
          <span className="sr-only">Refund amount</span>
          <span aria-hidden="true" className="pointer-events-none absolute inset-y-0 left-2.5 flex items-center text-[12px] text-ink-faint">
            {symbol}
          </span>
          <input
            id={`amount-${id}`}
            name="amount"
            inputMode="decimal"
            defaultValue={recommended ? (suggestedCents / 100).toFixed(2) : ""}
            placeholder={(maxCents / 100).toFixed(2)}
            aria-invalid={state.fieldErrors?.amount ? true : undefined}
            className={cn(FIELD, "h-8 tabular-nums", currency === "USD" ? "pl-5.5" : "pl-11")}
          />
        </label>
        <label className="min-w-40 flex-1">
          <span className="sr-only">Internal note</span>
          <input name="note" maxLength={1000} placeholder="Note (optional)" className={cn(FIELD, "h-8")} />
        </label>
        {requestId ? <Submit intent="decline" tone="outline">Decline</Submit> : null}
        <Submit intent="refund" tone={primary ? "brand" : "outline"}>Refund</Submit>
      </div>
      {state.status === "error" ? (
        <ActionResult state={state.fieldErrors?.amount ? { ...state, message: state.fieldErrors.amount } : state} />
      ) : cancelsSubscription ? (
        <p className="text-[11px] text-ink-faint">Full refund also cancels the subscription.</p>
      ) : (
        <p className="text-[11px] text-ink-faint">Pack credits are removed automatically.</p>
      )}
    </form>
  );
}

function Pending({ children, tone = "outline", className }: { children: string; tone?: "brand" | "outline"; className?: string }) {
  const { pending } = useFormStatus();
  return (
    <Button type="submit" tone={tone} disabled={pending} loading={pending} className={cn("h-8 shrink-0 px-3.5 active:scale-[0.97]", className)}>
      {children}
    </Button>
  );
}

/** Paste the customer's email; the AI reads it beside the policy check and drafts both replies. */
export function DraftForm({
  requestId,
  transactionId,
  message,
}: {
  requestId?: string;
  transactionId?: string;
  message?: string | null;
}) {
  const { state, action, formProps } = useAdminAction(draftRefundReply);
  return (
    <form {...formProps} action={action} className="space-y-1.5">
      {requestId ? <input type="hidden" name="request_id" value={requestId} /> : null}
      {transactionId ? <input type="hidden" name="transaction_id" value={transactionId} /> : null}
      <label className="sr-only" htmlFor={`message-${requestId ?? transactionId}`}>Customer&apos;s email</label>
      <textarea
        id={`message-${requestId ?? transactionId}`}
        name="message"
        rows={3}
        maxLength={5000}
        defaultValue={message ?? ""}
        placeholder="Paste the customer’s email here"
        className={cn(FIELD, "h-auto py-2 leading-relaxed")}
      />
      <div className="flex items-center justify-between gap-2">
        {state.status !== "idle" ? <ActionResult state={state} /> : <span className="text-[11px] text-ink-faint">AI reads it with the policy check and drafts the reply.</span>}
        <DraftButton />
      </div>
    </form>
  );
}

function DraftButton() {
  const { pending } = useFormStatus();
  return (
    <Button type="submit" tone="outline" disabled={pending} loading={pending} className="h-8 shrink-0 px-3.5 active:scale-[0.97]">
      {pending ? null : <Sparkles aria-hidden="true" className="size-3.5" />}
      {pending ? "Reading…" : "Draft reply"}
    </Button>
  );
}

type Drafts = { approve?: { subject: string; body: string }; decline?: { subject: string; body: string } };

/**
 * The decision and the reply together. Approve refunds then emails; Decline
 * declines then emails. Starts on what the AI recommended (inside the policy
 * guard), and every word of the email is editable before it goes.
 */
export function ReplyForm({
  requestId,
  drafts,
  initial,
  suggestedCents,
  maxCents,
  currency,
  cancelsSubscription,
}: {
  requestId: string;
  drafts: Drafts;
  initial: "approve" | "decline";
  suggestedCents: number;
  maxCents: number;
  currency: string;
  cancelsSubscription: boolean;
}) {
  const [kind, setKind] = useState<"approve" | "decline">(maxCents > 0 ? initial : "decline");
  const { state, action, formProps } = useAdminAction(decideRefund);
  if (state.status === "success") return <ActionResult state={state} />;
  const draft = drafts[kind];
  const symbol = currency === "USD" ? "$" : `${currency} `;

  return (
    <form {...formProps} action={action} className="space-y-2">
      <input type="hidden" name="request_id" value={requestId} />
      <input type="hidden" name="intent" value={kind === "approve" ? "refund" : "decline"} />
      <input type="hidden" name="max_cents" value={maxCents} />
      <input type="hidden" name="currency" value={currency} />

      <div role="radiogroup" aria-label="Outcome" className="inline-flex rounded-lg border border-hairline-subtle bg-surface-sunken p-0.5">
        {(["approve", "decline"] as const).map((k) => (
          <button
            key={k}
            type="button"
            role="radio"
            aria-checked={kind === k}
            disabled={k === "approve" && maxCents <= 0}
            onClick={() => setKind(k)}
            className={cn(
              "rounded-md px-3 py-1 text-[12px] font-medium transition-colors duration-150 disabled:opacity-40",
              kind === k ? (k === "approve" ? "bg-ok/15 text-ok" : "bg-danger/15 text-danger") : "text-ink-tertiary hover:text-ink-secondary",
            )}
          >
            {k === "approve" ? "Approve" : "Decline"}
          </button>
        ))}
      </div>

      <div key={kind} className="space-y-1.5">
        <input
          name="email_subject"
          aria-label="Email subject"
          defaultValue={draft?.subject ?? ""}
          maxLength={200}
          placeholder="Subject"
          className={cn(FIELD, "h-8 font-medium")}
        />
        <textarea
          name="email_body"
          aria-label="Email message"
          defaultValue={draft?.body ?? ""}
          rows={6}
          maxLength={5000}
          className={cn(FIELD, "h-auto py-2 leading-relaxed")}
        />
      </div>

      <div className="flex flex-wrap items-center gap-2">
        {kind === "approve" ? (
          <label className="relative w-28 shrink-0">
            <span className="sr-only">Refund amount</span>
            <span aria-hidden="true" className="pointer-events-none absolute inset-y-0 left-2.5 flex items-center text-[12px] text-ink-faint">{symbol}</span>
            <input
              name="amount"
              inputMode="decimal"
              defaultValue={suggestedCents > 0 ? (suggestedCents / 100).toFixed(2) : ""}
              placeholder={(maxCents / 100).toFixed(2)}
              className={cn(FIELD, "h-8 tabular-nums", currency === "USD" ? "pl-5.5" : "pl-11")}
            />
          </label>
        ) : null}
        <input name="note" maxLength={1000} placeholder="Internal note (optional)" aria-label="Internal note" className={cn(FIELD, "h-8 min-w-40 flex-1")} />
        <label className="flex shrink-0 items-center gap-1.5 text-[11.5px] text-ink-secondary">
          <input type="checkbox" name="send_email" defaultChecked className="size-3.5 accent-brand-400" />
          Email customer
        </label>
        <Pending tone={kind === "approve" ? "brand" : "outline"}>{kind === "approve" ? "Refund & send" : "Decline & send"}</Pending>
      </div>
      {state.status === "error" ? (
        <ActionResult state={state.fieldErrors?.amount ? { ...state, message: state.fieldErrors.amount } : state} />
      ) : kind === "approve" ? (
        <p className="text-[11px] text-ink-faint">
          {cancelsSubscription ? "A full refund also cancels the subscription. " : ""}The email goes out only after Stripe confirms.
        </p>
      ) : null}
    </form>
  );
}

/** For a decided request whose reply has not gone out yet. */
export function SendEmailForm({
  requestId,
  kind,
  subject,
  body,
}: {
  requestId: string;
  kind: "approve" | "decline";
  subject: string;
  body: string;
}) {
  const { state, action, formProps } = useAdminAction((prev, form) => sendRefundEmail(prev, form));
  if (state.status === "success") return <ActionResult state={state} />;
  return (
    <details className="group/send">
      <summary className="inline-flex cursor-pointer list-none items-center gap-1 text-[11.5px] font-medium text-warn [&::-webkit-details-marker]:hidden">
        Reply not sent · open to send
      </summary>
      <form {...formProps} action={action} className="mt-2 space-y-1.5">
        <input type="hidden" name="request_id" value={requestId} />
        <input type="hidden" name="kind" value={kind} />
        <input name="email_subject" aria-label="Email subject" defaultValue={subject} maxLength={200} className={cn(FIELD, "h-8 font-medium")} />
        <textarea name="email_body" aria-label="Email message" defaultValue={body} rows={5} maxLength={5000} className={cn(FIELD, "h-auto py-2 leading-relaxed")} />
        <div className="flex items-center justify-between gap-2">
          {state.status === "error" ? <ActionResult state={state} /> : <span />}
          <Pending tone="brand">Send email</Pending>
        </div>
      </form>
    </details>
  );
}

/** Sends the saved draft, marked [Test], to any inbox: a preview before the real reply. */
export function TestSendForm({ requestId, kind }: { requestId: string; kind: "approve" | "decline" }) {
  const { state, action, formProps } = useAdminAction(sendTestRefundEmail);
  return (
    <form {...formProps} action={action} className="space-y-1.5">
      <input type="hidden" name="request_id" value={requestId} />
      <div className="flex flex-wrap items-center gap-2">
        <select name="kind" defaultValue={kind} aria-label="Which draft" className={cn(FIELD, "h-8 w-32")}>
          <option value="approve">Approve draft</option>
          <option value="decline">Decline draft</option>
        </select>
        <input name="to" type="email" required placeholder="you@example.com" aria-label="Send test to" className={cn(FIELD, "h-8 min-w-48 flex-1")} />
        <Pending>Send test</Pending>
      </div>
      {state.status !== "idle" ? <ActionResult state={state} /> : null}
    </form>
  );
}
