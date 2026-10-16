"use client";

import Link from "next/link";
import { AlertCircle } from "lucide-react";
import type { UserFailure } from "@/lib/user-errors";

export function RecoveryNotice({ failure, onRetry, onEdit, returnTo = "/dashboard", id }: {
  id?: string;
  failure: UserFailure;
  onRetry?: () => void;
  onEdit?: () => void;
  returnTo?: string;
}) {
  const linkClass = "font-semibold underline underline-offset-2 focus-visible:outline-2 focus-visible:outline-offset-4";
  return (
    <div id={id} role="alert" className="flex min-w-0 items-start gap-2 rounded-xl border border-danger/25 bg-danger-dim px-4 py-3 text-[13px] text-danger">
      <AlertCircle aria-hidden="true" className="mt-0.5 size-4 shrink-0" />
      <div className="min-w-0 space-y-2">
        <p>{failure.message}</p>
        {failure.reference ? <p className="break-all font-mono text-[11px]">Reference: {failure.reference}</p> : null}
        <div className="flex flex-wrap gap-x-4 gap-y-2">
          {failure.recovery === "retry" && onRetry ? <button type="button" onClick={onRetry} className={linkClass}>Try again</button> : null}
          {failure.recovery === "reload" ? <button type="button" onClick={() => window.location.reload()} className={linkClass}>Reload page</button> : null}
          {failure.recovery === "edit" && onEdit ? <button type="button" onClick={onEdit} className={linkClass}>Edit promo code</button> : null}
          {failure.recovery === "signin" ? <Link href={`/sign-in?next=${encodeURIComponent(returnTo)}`} className={linkClass}>Sign in again</Link> : null}
          {failure.recovery === "reset" ? <Link href="/sign-in?mode=reset" className={linkClass}>Request a new reset link</Link> : null}
          {failure.recovery === "billing" ? <Link href="/dashboard/billing" className={linkClass}>Open Billing</Link> : null}
          {failure.support === true || failure.recovery === "support" ? <Link href="/contact" className={linkClass}>Contact support</Link> : null}
        </div>
      </div>
    </div>
  );
}
