"use client";

import { useActionState } from "react";
import { useFormStatus } from "react-dom";
import { AlertCircle, Check, KeyRound, Loader2, ShieldHalf } from "lucide-react";
import { Field, Panel, SectionHeader, fieldClass } from "@/components/ui/primitives";
import { setUserPlan, setUserRole, setUserSuspension } from "../../actions";
import { IDLE, type ActionState } from "../../action-state";

function Notice({ state }: { state: ActionState }) {
  if (state.status === "idle") return null;

  const ok = state.status === "success";
  return (
    <p
      role="status"
      className={`mt-3 flex items-center gap-2 text-[13px] ${
        ok ? "text-ok" : "text-danger"
      }`}
    >
      {ok ? (
        <Check className="size-3.5 shrink-0" />
      ) : (
        <AlertCircle className="size-3.5 shrink-0" />
      )}
      {state.message}
    </p>
  );
}

function Submit({ label, tone = "brand" }: { label: string; tone?: "brand" | "danger" }) {
  const { pending } = useFormStatus();

  return (
    <button
      type="submit"
      disabled={pending}
      className={`inline-flex h-10 items-center gap-2 rounded-xl px-5 text-[13px] font-bold transition-colors disabled:opacity-60 ${
        tone === "danger"
          ? "border border-danger/30 bg-danger-dim text-danger hover:bg-danger/20"
          : "bg-brand-400 text-brand-fg hover:bg-brand-300"
      }`}
    >
      {pending ? <Loader2 className="size-4 animate-spin" /> : null}
      {label}
    </button>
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
    <Panel className="p-5">
      <SectionHeader
        eyebrow="Subscription"
        title="Override plan"
        description="Writes the subscription record directly. Stripe is not notified — cancel or refund there separately."
      />

      <form action={action} className="mt-5 space-y-4">
        <input type="hidden" name="user_id" value={userId} />

        <div className="grid gap-4 sm:grid-cols-2">
          <Field label="Plan" htmlFor="plan_id">
            <select
              id="plan_id"
              name="plan_id"
              defaultValue={currentPlanId}
              disabled={readOnly}
              className={fieldClass}
            >
              {plans.map((plan) => (
                <option key={plan.id} value={plan.id} className="bg-surface-overlay">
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
              className={fieldClass}
            >
              {["active", "trialing", "past_due", "canceled", "incomplete"].map(
                (status) => (
                  <option key={status} value={status} className="bg-surface-overlay">
                    {status}
                  </option>
                ),
              )}
            </select>
          </Field>
        </div>

        {readOnly ? (
          <p className="text-[13px] text-ink-tertiary">
            Support accounts have read-only access.
          </p>
        ) : (
          <Submit label="Apply override" />
        )}
        <Notice state={state} />
      </form>
    </Panel>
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
    <Panel className="p-5">
      <SectionHeader
        eyebrow="Access"
        title="Staff role"
        description="Admins can change data. Support can read the panel but not modify anything."
      />

      <form action={action} className="mt-5 space-y-4">
        <input type="hidden" name="user_id" value={userId} />

        <Field label="Role" htmlFor="role">
          <select
            id="role"
            name="role"
            defaultValue={currentRole ?? "none"}
            disabled={readOnly || isSelf}
            className={fieldClass}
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
          <p className="flex items-center gap-2 text-[13px] text-ink-tertiary">
            <ShieldHalf className="size-3.5" />
            You cannot change your own role — that is how an organisation locks
            itself out.
          </p>
        ) : readOnly ? (
          <p className="text-[13px] text-ink-tertiary">
            Support accounts have read-only access.
          </p>
        ) : (
          <Submit label="Update role" />
        )}
        <Notice state={state} />
      </form>
    </Panel>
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
    <Panel className="p-5">
      <SectionHeader
        eyebrow="Account access"
        title={isSuspended ? "Access suspended" : "Sign-in enabled"}
        description={
          isSuspended
            ? "Restore this account when it is safe for the user to sign in again."
            : "Suspending blocks future sign-ins and revokes the user's active refreshable sessions."
        }
      />

      <form action={action} className="mt-5 space-y-4">
        <input type="hidden" name="user_id" value={userId} />
        <input type="hidden" name="suspended" value={String(!isSuspended)} />

        {isSelf ? (
          <p className="flex items-center gap-2 text-[13px] text-ink-tertiary">
            <KeyRound className="size-3.5" />
            You cannot suspend your own admin account.
          </p>
        ) : readOnly ? (
          <p className="text-[13px] text-ink-tertiary">
            Support accounts have read-only access.
          </p>
        ) : (
          <Submit
            label={isSuspended ? "Restore access" : "Suspend access"}
            tone={isSuspended ? "brand" : "danger"}
          />
        )}
        <Notice state={state} />
      </form>
    </Panel>
  );
}
