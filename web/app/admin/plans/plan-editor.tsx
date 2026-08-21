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
  burst_capacity: number | null;
  burst_refill_per_min: number | null;
  hourly_capacity: number | null;
  vision_tier: string | null;
  sort_order: number | null;
  is_active: boolean | null;
};

/** Keep the console's estimate on the same constant the product ships with. */
const CREDITS_PER_ASSISTED_MINUTE = 17;

function estimateMinutes(credits: number | null | undefined): string {
  if (credits == null) return "—";
  if (credits < 0) return "unmetered";
  return `~${Math.max(1, Math.floor(credits / CREDITS_PER_ASSISTED_MINUTE))} min`;
}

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
            label="Global credits (USD)"
            htmlFor={`${plan.id}-credits`}
            hint={`−1 unlimited · ${estimateMinutes(plan.credit_limit)}`}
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
            label="Bangladesh credits (BDT)"
            htmlFor={`${plan.id}-credits-bdt`}
            hint={`Charged to ৳ accounts · ${estimateMinutes(plan.credit_limit_bdt ?? plan.credit_limit)}`}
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

          {/*
            Runtime minutes are derived from the credit allowance on save, so
            there is nothing to type. It used to be a free-text field and had
            drifted to numbers unrelated to the credits it claims to describe.
          */}
          <Field label="Runtime shown to users" hint="Derived from global credits on save">
            <div className={cn(FIELD, NUM, "flex items-center text-ink-secondary")}>
              {estimateMinutes(plan.credit_limit)}
            </div>
          </Field>

          <Field
            label="Multimodal access"
            htmlFor={`${plan.id}-vision`}
            hint="Screen capture and code analysis"
          >
            <select
              id={`${plan.id}-vision`}
              name="vision_tier"
              defaultValue={plan.vision_tier ?? "none"}
              disabled={readOnly}
              className={FIELD}
            >
              <option value="none">None — blocked</option>
              <option value="basic">Basic — Gemini vision</option>
              <option value="advanced">Advanced — adds GPT vision</option>
            </select>
          </Field>

          <Field
            label="Burst capacity"
            htmlFor={`${plan.id}-burst`}
            hint="Requests allowed back-to-back"
          >
            <input
              id={`${plan.id}-burst`}
              name="burst_capacity"
              type="number"
              min={1}
              defaultValue={plan.burst_capacity ?? 12}
              disabled={readOnly}
              className={cn(FIELD, NUM)}
            />
          </Field>

          <Field
            label="Refill per minute"
            htmlFor={`${plan.id}-refill`}
            hint="Sustained rate; cannot exceed capacity"
          >
            <input
              id={`${plan.id}-refill`}
              name="burst_refill_per_min"
              type="number"
              min={1}
              defaultValue={plan.burst_refill_per_min ?? 10}
              disabled={readOnly}
              className={cn(FIELD, NUM)}
            />
          </Field>

          <Field
            label="Hourly ceiling"
            htmlFor={`${plan.id}-hourly`}
            hint="Catches sustained abuse"
          >
            <input
              id={`${plan.id}-hourly`}
              name="hourly_capacity"
              type="number"
              min={1}
              defaultValue={plan.hourly_capacity ?? 120}
              disabled={readOnly}
              className={cn(FIELD, NUM)}
            />
          </Field>

          <Field
            label="Legacy max RPM"
            htmlFor={`${plan.id}-rpm`}
            hint="Reported to clients; bucket above enforces"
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
