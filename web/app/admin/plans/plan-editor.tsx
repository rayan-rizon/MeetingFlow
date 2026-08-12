"use client";

import { useActionState } from "react";
import { useFormStatus } from "react-dom";
import { AlertCircle, Check, Loader2, Save } from "lucide-react";
import {
  Field,
  Panel,
  StatusPill,
  fieldClass,
} from "@/components/ui/primitives";
import { updatePlan } from "../actions";
import { IDLE } from "../action-state";

export type EditablePlan = {
  id: string;
  name: string;
  price_usd_cents: number;
  price_bdt_cents: number;
  credit_limit: number;
  credit_limit_bdt: number | null;
  usage_limit_minutes: number;
  max_rpm: number | null;
  sort_order: number | null;
  is_active: boolean | null;
};

function SaveButton({ disabled }: { disabled: boolean }) {
  const { pending } = useFormStatus();

  return (
    <button
      type="submit"
      disabled={pending || disabled}
      className="inline-flex h-10 items-center gap-2 rounded-xl bg-brand-400 px-5 text-[13px] font-bold text-brand-fg transition-colors hover:bg-brand-300 disabled:opacity-50"
    >
      {pending ? (
        <Loader2 className="size-4 animate-spin" />
      ) : (
        <Save className="size-4" />
      )}
      Save
    </button>
  );
}

export function PlanEditor({
  plan,
  readOnly,
}: {
  plan: EditablePlan;
  readOnly: boolean;
}) {
  const [state, action] = useActionState(updatePlan, IDLE);

  return (
    <Panel className="p-5">
      <form action={action} className="space-y-5">
        <input type="hidden" name="id" value={plan.id} />

        <div className="flex flex-wrap items-center justify-between gap-3">
          <div className="flex items-center gap-2.5">
            <h3 className="font-display text-lg font-bold text-ink">
              {plan.name}
            </h3>
            <span className="font-mono text-[11px] text-ink-faint">
              {plan.id}
            </span>
          </div>
          <StatusPill tone={plan.is_active ? "ok" : "neutral"}>
            {plan.is_active ? "Active" : "Hidden"}
          </StatusPill>
        </div>

        <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
          <Field label="Display name" htmlFor={`${plan.id}-name`}>
            <input
              id={`${plan.id}-name`}
              name="name"
              defaultValue={plan.name}
              disabled={readOnly}
              className={fieldClass}
            />
          </Field>

          <Field
            label="Price USD"
            htmlFor={`${plan.id}-usd`}
            hint="In cents. 1499 = $14.99"
          >
            <input
              id={`${plan.id}-usd`}
              name="price_usd_cents"
              type="number"
              min={0}
              defaultValue={plan.price_usd_cents}
              disabled={readOnly}
              className={`${fieldClass} tabular`}
            />
          </Field>

          <Field
            label="Price BDT"
            htmlFor={`${plan.id}-bdt`}
            hint="In cents. 79900 = ৳799"
          >
            <input
              id={`${plan.id}-bdt`}
              name="price_bdt_cents"
              type="number"
              min={0}
              defaultValue={plan.price_bdt_cents}
              disabled={readOnly}
              className={`${fieldClass} tabular`}
            />
          </Field>

          <Field
            label="Sort order"
            htmlFor={`${plan.id}-sort`}
            hint="Low to high, left to right"
          >
            <input
              id={`${plan.id}-sort`}
              name="sort_order"
              type="number"
              defaultValue={plan.sort_order ?? 0}
              disabled={readOnly}
              className={`${fieldClass} tabular`}
            />
          </Field>

          <Field
            label="Global credits"
            htmlFor={`${plan.id}-credits`}
            hint="−1 means unlimited"
          >
            <input
              id={`${plan.id}-credits`}
              name="credit_limit"
              type="number"
              min={-1}
              defaultValue={plan.credit_limit}
              disabled={readOnly}
              className={`${fieldClass} tabular`}
            />
          </Field>

          <Field
            label="Bangladesh credits"
            htmlFor={`${plan.id}-credits-bdt`}
            hint={`Mixed-use estimate: ~${Math.max(1, Math.floor((plan.credit_limit_bdt ?? plan.credit_limit) / 17))} min`}
          >
            <input
              id={`${plan.id}-credits-bdt`}
              name="credit_limit_bdt"
              type="number"
              min={-1}
              defaultValue={plan.credit_limit_bdt ?? plan.credit_limit}
              disabled={readOnly}
              className={`${fieldClass} tabular`}
            />
          </Field>

          <Field label="Legacy runtime metric" htmlFor={`${plan.id}-minutes`} hint="Analytics only; credits enforce usage">
            <input
              id={`${plan.id}-minutes`}
              name="usage_limit_minutes"
              type="number"
              min={0}
              defaultValue={plan.usage_limit_minutes}
              disabled={readOnly}
              className={`${fieldClass} tabular`}
            />
          </Field>

          <Field
            label="Max RPM"
            htmlFor={`${plan.id}-rpm`}
            hint="Requests per minute ceiling"
          >
            <input
              id={`${plan.id}-rpm`}
              name="max_rpm"
              type="number"
              min={0}
              defaultValue={plan.max_rpm ?? 0}
              disabled={readOnly}
              className={`${fieldClass} tabular`}
            />
          </Field>

          <Field label="Visibility" htmlFor={`${plan.id}-active`}>
            <label className="flex h-[46px] items-center gap-2.5 rounded-xl border border-hairline bg-white/[0.03] px-4">
              <input
                id={`${plan.id}-active`}
                name="is_active"
                type="checkbox"
                defaultChecked={plan.is_active ?? false}
                disabled={readOnly}
                className="size-4 accent-[var(--color-brand-400)]"
              />
              <span className="text-[13px] text-ink-secondary">
                Show on pricing
              </span>
            </label>
          </Field>
        </div>

        <div className="flex flex-wrap items-center gap-4 border-t border-hairline-subtle pt-5">
          {readOnly ? (
            <p className="text-[13px] text-ink-tertiary">
              Support accounts have read-only access.
            </p>
          ) : (
            <SaveButton disabled={readOnly} />
          )}

          {state.status !== "idle" ? (
            <p
              role="status"
              className={`flex items-center gap-2 text-[13px] ${
                state.status === "success" ? "text-ok" : "text-danger"
              }`}
            >
              {state.status === "success" ? (
                <Check className="size-3.5" />
              ) : (
                <AlertCircle className="size-3.5" />
              )}
              {state.message}
            </p>
          ) : null}
        </div>
      </form>
    </Panel>
  );
}
