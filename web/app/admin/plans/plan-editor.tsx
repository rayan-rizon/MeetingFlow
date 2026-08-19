"use client";

import { useActionState } from "react";
import { useFormStatus } from "react-dom";
import { Save } from "lucide-react";
import {
  Button,
  Chip,
  Deck,
  FIELD,
  Field,
  NUM,
  Notice,
  ReadOnlyNote,
} from "@/components/console/kit";
import { cn } from "@/lib/utils";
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
    <Button type="submit" disabled={pending || disabled} loading={pending}>
      {pending ? null : <Save aria-hidden="true" className="size-3.5" />}
      Save
    </Button>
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
    <Deck>
      <form action={action}>
        <input type="hidden" name="id" value={plan.id} />

        <div className="flex flex-wrap items-center justify-between gap-3 border-b border-hairline-subtle px-4 py-3">
          <div className="flex items-center gap-2">
            <h3 className="font-display text-[15px] font-bold tracking-tight text-ink">
              {plan.name}
            </h3>
            <span className={cn(NUM, "text-[10px] text-ink-faint")}>
              {plan.id}
            </span>
          </div>
          <Chip tone={plan.is_active ? "ok" : "idle"}>
            {plan.is_active ? "Active" : "Hidden"}
          </Chip>
        </div>

        <div className="grid gap-3 p-4 sm:grid-cols-2 lg:grid-cols-4">
          <Field label="Display name" htmlFor={`${plan.id}-name`}>
            <input
              id={`${plan.id}-name`}
              name="name"
              defaultValue={plan.name}
              disabled={readOnly}
              className={FIELD}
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
              className={cn(FIELD, NUM)}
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
              className={cn(FIELD, NUM)}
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
              className={cn(FIELD, NUM)}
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
              className={cn(FIELD, NUM)}
            />
          </Field>

          <Field
            label="Bangladesh credits"
            htmlFor={`${plan.id}-credits-bdt`}
            hint={`Estimated time: ~${Math.max(1, Math.floor((plan.credit_limit_bdt ?? plan.credit_limit) / 17))} min`}
          >
            <input
              id={`${plan.id}-credits-bdt`}
              name="credit_limit_bdt"
              type="number"
              min={-1}
              defaultValue={plan.credit_limit_bdt ?? plan.credit_limit}
              disabled={readOnly}
              className={cn(FIELD, NUM)}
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
              className={cn(FIELD, NUM)}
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
              className={cn(FIELD, NUM)}
            />
          </Field>

          <Field label="Visibility" htmlFor={`${plan.id}-active`}>
            <label className="flex h-9 items-center gap-2.5 rounded-lg border border-hairline bg-white/[0.03] px-2.5">
              <input
                id={`${plan.id}-active`}
                name="is_active"
                type="checkbox"
                defaultChecked={plan.is_active ?? false}
                disabled={readOnly}
                className="size-3.5 accent-[var(--color-brand-400)]"
              />
              <span className="text-[12.5px] text-ink-secondary">
                Show on pricing
              </span>
            </label>
          </Field>
        </div>

        <div className="flex flex-wrap items-center gap-3 border-t border-hairline-subtle px-4 py-3">
          {readOnly ? <ReadOnlyNote /> : <SaveButton disabled={readOnly} />}
          {state.status !== "idle" ? (
            <Notice status={state.status === "success" ? "success" : "error"}>
              {state.message}
            </Notice>
          ) : null}
        </div>
      </form>
    </Deck>
  );
}
