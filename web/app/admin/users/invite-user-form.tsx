"use client";

import { useActionState } from "react";
import { useFormStatus } from "react-dom";
import { AlertCircle, Check, Loader2, MailPlus } from "lucide-react";
import { Field, Panel, SectionHeader, fieldClass } from "@/components/ui/primitives";
import { inviteUser } from "../actions";
import { IDLE } from "../action-state";

function InviteButton() {
  const { pending } = useFormStatus();
  return (
    <button
      type="submit"
      disabled={pending}
      className="inline-flex h-10 shrink-0 items-center justify-center gap-2 rounded-xl bg-brand-400 px-5 text-[13px] font-bold text-brand-fg transition-colors hover:bg-brand-300 disabled:opacity-60"
    >
      {pending ? <Loader2 className="size-4 animate-spin" /> : <MailPlus className="size-4" />}
      Send invitation
    </button>
  );
}

export function InviteUserForm({ readOnly }: { readOnly: boolean }) {
  const [state, action] = useActionState(inviteUser, IDLE);
  if (readOnly) return null;

  return (
    <Panel className="p-5">
      <SectionHeader
        eyebrow="Account provisioning"
        title="Invite a user"
        description="Sends a secure Supabase invitation. The user creates their own password from the email."
      />
      <form action={action} className="mt-4 flex flex-col gap-3 sm:flex-row sm:items-end">
        <Field label="Email address" htmlFor="invite-email" className="flex-1">
          <input
            id="invite-email"
            name="email"
            type="email"
            autoComplete="email"
            required
            placeholder="candidate@company.com"
            className={fieldClass}
          />
        </Field>
        <InviteButton />
      </form>
      {state.status !== "idle" ? (
        <p
          role="status"
          className={`mt-3 flex items-center gap-2 text-[13px] ${
            state.status === "success" ? "text-ok" : "text-danger"
          }`}
        >
          {state.status === "success" ? <Check className="size-3.5" /> : <AlertCircle className="size-3.5" />}
          {state.message}
        </p>
      ) : null}
    </Panel>
  );
}
