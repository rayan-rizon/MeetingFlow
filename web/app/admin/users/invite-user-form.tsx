"use client";

import { useAdminAction } from "@/components/console/use-admin-action";
import { ActionResult } from "@/components/console/action-result";

import { useFormStatus } from "react-dom";
import { MailPlus } from "lucide-react";
import {
  Button,
  Deck,
  DeckHeader,
  FIELD,
  Field,
} from "@/components/console/kit";
import { inviteUser } from "../actions";

function InviteButton() {
  const { pending } = useFormStatus();
  return (
    <Button type="submit" disabled={pending} loading={pending} className="shrink-0">
      {pending ? null : <MailPlus aria-hidden="true" className="size-3.5" />}
      Send invitation
    </Button>
  );
}

export function InviteUserForm({ readOnly }: { readOnly: boolean }) {
  const { state, action, formProps } = useAdminAction(inviteUser);
  if (readOnly) return null;

  return (
    <Deck>
      <DeckHeader
        label="Account provisioning"
        title="Invite a user"
        note="Sends a Supabase invitation. The user sets their own password from the email."
      />
      <div className="space-y-2 p-4">
        <form {...formProps} action={action} className="flex flex-col gap-3 sm:flex-row sm:items-end">
          <Field label="Email address" htmlFor="invite-email" className="flex-1" error={state.fieldErrors?.email}>
            <input
              id="invite-email"
              name="email"
              type="email"
              autoComplete="email"
              required
              placeholder="candidate@company.com"
              className={FIELD}
            />
          </Field>
          <InviteButton />
        </form>
        {state.status !== "idle" ? (
          <ActionResult state={state} />
        ) : null}
      </div>
    </Deck>
  );
}
