"use client";

import { useAdminAction } from "@/components/console/use-admin-action";
import { ActionResult } from "@/components/console/action-result";

import { useFormStatus } from "react-dom";
import { ChevronDown, KeyRound, ShieldHalf } from "lucide-react";
import {
  Button,
  Deck,
  DeckHeader,
  FIELD,
  Field,
  ReadOnlyNote,
} from "@/components/console/kit";
import { setUserPlan, setUserRole, setUserSuspension } from "../../actions";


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
  const { state, action, formProps } = useAdminAction(setUserPlan);

  return (
    <Deck>
      <DeckHeader
        label="Subscription"
        tone="brand"
        title="Override plan"
        note="Writes the subscription record directly. Stripe is not notified — cancel or refund there separately."
      />

      <form {...formProps} action={action} className="space-y-2.5 p-3.5">
        <input type="hidden" name="user_id" value={userId} />

        <div className="grid gap-2.5 sm:grid-cols-2">
          <Field label="Plan" htmlFor="plan_id" error={state.fieldErrors?.plan_id}>
            <SelectBox>
              <select
              id="plan_id"
              name="plan_id"
              defaultValue={currentPlanId}
              disabled={readOnly}
              className={`${FIELD} cursor-pointer appearance-none pr-9`}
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
            </SelectBox>
          </Field>

          <Field label="Status" htmlFor="status" error={state.fieldErrors?.status}>
            <SelectBox>
              <select
              id="status"
              name="status"
              defaultValue={currentStatus}
              disabled={readOnly}
              className={`${FIELD} cursor-pointer appearance-none pr-9`}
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
            </SelectBox>
          </Field>
        </div>

        {readOnly ? <ReadOnlyNote /> : <Submit label="Apply override" />}
        <ActionResult state={state} />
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
  const { state, action, formProps } = useAdminAction(setUserRole);

  return (
    <Deck>
      <DeckHeader
        label="Access"
        title="Staff role"
        note="Admins can change data. Support can read the panel but not modify anything."
      />

      <form {...formProps} action={action} className="space-y-2.5 p-3.5">
        <input type="hidden" name="user_id" value={userId} />

        <Field label="Role" htmlFor="role" error={state.fieldErrors?.role}>
          <SelectBox>
            <select
            id="role"
            name="role"
            defaultValue={currentRole ?? "none"}
            disabled={readOnly || isSelf}
            className={`${FIELD} cursor-pointer appearance-none pr-9`}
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
          </SelectBox>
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
        <ActionResult state={state} />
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
  const { state, action, formProps } = useAdminAction(setUserSuspension);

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

      <form {...formProps} action={action} className="space-y-2.5 p-3.5">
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
        <ActionResult state={state} />
      </form>
    </Deck>
  );
}

/**
 * Native selects draw their arrow flush against the right edge. Hiding it and
 * drawing our own keeps the arrow inset, the same distance from the border as
 * the text is on the left.
 */
function SelectBox({ children }: { children: React.ReactNode }) {
  return (
    <div className="relative">
      {children}
      <ChevronDown
        aria-hidden="true"
        className="pointer-events-none absolute right-3 top-1/2 size-3.5 -translate-y-1/2 text-ink-tertiary"
      />
    </div>
  );
}
