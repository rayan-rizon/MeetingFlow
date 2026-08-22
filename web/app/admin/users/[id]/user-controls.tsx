"use client";

import { useActionState } from "react";
import { useFormStatus } from "react-dom";
import { KeyRound, ShieldHalf } from "lucide-react";
import {
  Button,
  Deck,
  DeckHeader,
  FIELD,
  Field,
  Notice,
  ReadOnlyNote,
} from "@/components/console/kit";
import { setUserPlan, setUserRole, setUserSuspension } from "../../actions";
import { IDLE, type ActionState } from "../../action-state";

function Result({ state }: { state: ActionState }) {
  if (state.status === "idle") return null;
  return (
    <Notice status={state.status === "success" ? "success" : "error"}>
      {state.message}
    </Notice>
  );
}

function Submit({
  label,
  tone = "brand",
}: {
  label: string;
  tone?: "brand" | "danger";
}) {
  const { pending } = useFormStatus();
  return (
    <Button type="submit" tone={tone} disabled={pending} loading={pending}>
      {label}
    </Button>
  );
}

/**
 * Manual plan override. Used for comped accounts and support fixes — it writes
 * the subscription row directly and does **not** touch Stripe, so a paying
 * customer moved here will still be invoiced for whatever Stripe holds.
 */
export function PlanOverrideForm({
  userId,
  currentPlanId,
  currentStatus,
  plans,
  readOnly,
}: {
  userId: string;
  currentPlanId: string;
  currentStatus: string;
  plans: { id: string; name: string }[];
  readOnly: boolean;
}) {
  const [state, action] = useActionState(setUserPlan, IDLE);

  return (
    <Deck>
      <DeckHeader
        label="Subscription"
        tone="brand"
        title="Override plan"
        note="Writes the subscription record directly. Stripe is not notified — cancel or refund there separately."
      />

      <form action={action} className="space-y-2.5 p-3.5">
        <input type="hidden" name="user_id" value={userId} />

        <div className="grid gap-2.5 sm:grid-cols-2">
          <Field label="Plan" htmlFor="plan_id">
            <select
              id="plan_id"
              name="plan_id"
              defaultValue={currentPlanId}
              disabled={readOnly}
              className={FIELD}
            >
              {plans.map((plan) => (
                <option
                  key={plan.id}
                  value={plan.id}
                  className="bg-surface-overlay"
                >
                  {plan.name}
                </option>
              ))}
            </select>
          </Field>

          <Field label="Status" htmlFor="status">
            <select
              id="status"
              name="status"
              defaultValue={currentStatus}
              disabled={readOnly}
              className={FIELD}
            >
              {["active", "trialing", "past_due", "canceled", "incomplete"].map(
                (status) => (
                  <option
                    key={status}
                    value={status}
                    className="bg-surface-overlay"
                  >
                    {status}
                  </option>
                ),
              )}
            </select>
          </Field>
        </div>

        {readOnly ? <ReadOnlyNote /> : <Submit label="Apply override" />}
        <Result state={state} />
      </form>
    </Deck>
  );
}

export function RoleForm({
  userId,
  currentRole,
  isSelf,
  readOnly,
}: {
  userId: string;
  currentRole: string | null;
  isSelf: boolean;
  readOnly: boolean;
}) {
  const [state, action] = useActionState(setUserRole, IDLE);

  return (
    <Deck>
      <DeckHeader
        label="Access"
        title="Staff role"
        note="Admins can change data. Support can read the panel but not modify anything."
      />

      <form action={action} className="space-y-2.5 p-3.5">
        <input type="hidden" name="user_id" value={userId} />

        <Field label="Role" htmlFor="role">
          <select
            id="role"
            name="role"
            defaultValue={currentRole ?? "none"}
            disabled={readOnly || isSelf}
            className={FIELD}
          >
            <option value="none" className="bg-surface-overlay">
              No staff access
            </option>
            <option value="support" className="bg-surface-overlay">
              Support (read only)
            </option>
            <option value="admin" className="bg-surface-overlay">
              Admin (full access)
            </option>
          </select>
        </Field>

        {isSelf ? (
          <ReadOnlyNote>
            <ShieldHalf
              aria-hidden="true"
              className="mr-1 inline size-3 align-[-2px]"
            />
            You cannot change your own role — that is how an organisation locks
            itself out.
          </ReadOnlyNote>
        ) : readOnly ? (
          <ReadOnlyNote />
        ) : (
          <Submit label="Update role" />
        )}
        <Result state={state} />
      </form>
    </Deck>
  );
}

export function AccessControlForm({
  userId,
  isSuspended,
  isSelf,
  readOnly,
}: {
  userId: string;
  isSuspended: boolean;
  isSelf: boolean;
  readOnly: boolean;
}) {
  const [state, action] = useActionState(setUserSuspension, IDLE);

  return (
    <Deck>
      <DeckHeader
        label="Account access"
        tone={isSuspended ? "danger" : "ok"}
        title={isSuspended ? "Access suspended" : "Sign-in enabled"}
        note={
          isSuspended
            ? "Restore this account when it is safe for the user to sign in again."
            : "Suspending blocks future sign-ins and revokes active refreshable sessions."
        }
      />

      <form action={action} className="space-y-2.5 p-3.5">
        <input type="hidden" name="user_id" value={userId} />
        <input type="hidden" name="suspended" value={String(!isSuspended)} />

        {isSelf ? (
          <ReadOnlyNote>
            <KeyRound
              aria-hidden="true"
              className="mr-1 inline size-3 align-[-2px]"
            />
            You cannot suspend your own admin account.
          </ReadOnlyNote>
        ) : readOnly ? (
          <ReadOnlyNote />
        ) : (
          <Submit
            label={isSuspended ? "Restore access" : "Suspend access"}
            tone={isSuspended ? "brand" : "danger"}
          />
        )}
        <Result state={state} />
      </form>
    </Deck>
  );
}
