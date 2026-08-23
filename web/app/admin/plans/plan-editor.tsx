"use client";

import { useActionState, useState } from "react";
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
      Save Tier
    </Button>
  );
}

function PlanForm({
  plan,
  readOnly,
}: {
  plan: EditablePlan;
  readOnly: boolean;
}) {
  const [state, action] = useActionState(updatePlan, IDLE);

  return (
    <form action={action}>
      <input type="hidden" name="id" value={plan.id} />

      {/* Plan Header Info Strip */}
      <div className="flex flex-wrap items-center justify-between gap-3 border-b border-hairline-subtle px-4 py-2.5 bg-white/[0.01]">
        <div className="flex items-center gap-2">
          <span className="text-[12px] font-semibold text-ink">
            Configuring <span className="text-brand-300 font-bold">{plan.name}</span>
          </span>
          <span className="rounded bg-white/[0.05] px-1.5 py-0.5 font-mono text-[10.5px] text-ink-tertiary">
            id: {plan.id}
          </span>
        </div>
        <div className="flex items-center gap-2">
          <Chip tone={plan.is_active ? "ok" : "idle"}>
            {plan.is_active ? "Live on pricing" : "Hidden / Inactive"}
          </Chip>
        </div>
      </div>

      {/* Compact Input Grid */}
      <div className="grid gap-2.5 p-3.5 sm:grid-cols-2 lg:grid-cols-4">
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
          hint="Order left to right"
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

        <Field label="Runtime shown to users" hint="Auto-derived on save">
          <div className={cn(FIELD, NUM, "flex items-center text-ink-secondary")}>
            {estimateMinutes(plan.credit_limit)}
          </div>
        </Field>

        <Field
          label="Multimodal access"
          htmlFor={`${plan.id}-vision`}
          hint="Vision & screen capture"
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
          hint="Allowed back-to-back"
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
          hint="Sustained rate"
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
          hint="Sustained abuse threshold"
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

        <Field label="Visibility" htmlFor={`${plan.id}-active`}>
          <label className="flex h-9 items-center gap-2.5 rounded-lg border border-hairline bg-white/[0.03] px-2.5 cursor-pointer hover:bg-white/[0.06] transition-colors">
            <input
              id={`${plan.id}-active`}
              name="is_active"
              type="checkbox"
              defaultChecked={plan.is_active ?? false}
              disabled={readOnly}
              className="size-3.5 accent-[var(--color-brand-400)]"
            />
            <span className="text-[12px] font-medium text-ink-secondary">
              Show on pricing
            </span>
          </label>
        </Field>
      </div>

      {/* Hidden input for max_rpm fallback */}
      <input type="hidden" name="max_rpm" value={plan.max_rpm ?? 0} />

      {/* Action Footer */}
      <div className="flex flex-wrap items-center justify-between gap-3 border-t border-hairline-subtle px-3.5 py-2.5 bg-white/[0.01]">
        <div className="flex items-center gap-3">
          {readOnly ? <ReadOnlyNote /> : <SaveButton disabled={readOnly} />}
          {state.status !== "idle" ? (
            <Notice status={state.status === "success" ? "success" : "error"}>
              {state.message}
            </Notice>
          ) : null}
        </div>
        <span className="text-[11px] text-ink-tertiary">
          Changes sync to pricing & billing in real-time
        </span>
      </div>
    </form>
  );
}

/**
 * Redesigned compact PlansManager with instant tab switching across tiers.
 */
export function PlansManager({
  plans,
  readOnly,
}: {
  plans: EditablePlan[];
  readOnly: boolean;
}) {
  const [selectedId, setSelectedId] = useState(plans[0]?.id ?? "");
  const activePlan = plans.find((p) => p.id === selectedId) ?? plans[0];

  if (!activePlan) return null;

  return (
    <Deck className="overflow-hidden">
      {/* Tier Selector Tab Strip */}
      <div className="flex flex-wrap items-center justify-between gap-2 border-b border-hairline-subtle bg-surface-sunken px-3 py-2">
        <div className="flex items-center gap-1.5 overflow-x-auto">
          {plans.map((p) => {
            const isSelected = p.id === activePlan.id;
            return (
              <button
                key={p.id}
                type="button"
                onClick={() => setSelectedId(p.id)}
                className={cn(
                  "inline-flex items-center gap-2 rounded-lg px-3 py-1.5 text-[12.5px] font-semibold transition-all cursor-pointer",
                  isSelected
                    ? "bg-brand-400 text-brand-fg shadow-sm font-bold"
                    : "text-ink-secondary hover:bg-white/[0.05] hover:text-ink",
                )}
              >
                <span>{p.name}</span>
                <span
                  className={cn(
                    "text-[11px] tabular",
                    isSelected ? "text-brand-fg/90" : "text-ink-tertiary",
                  )}
                >
                  {p.price_usd_cents === 0
                    ? "Free"
                    : `$${(p.price_usd_cents / 100).toFixed(2)}`}
                </span>
                <span
                  className={cn(
                    "size-1.5 shrink-0 rounded-full",
                    p.is_active ? (isSelected ? "bg-white" : "bg-ok") : "bg-ink-faint",
                  )}
                />
              </button>
            );
          })}
        </div>
        <span className="hidden text-[11px] font-medium text-ink-tertiary sm:inline-block pr-1">
          {readOnly ? "Read only" : "Click a tier tab to edit"}
        </span>
      </div>

      {/* Render active plan form */}
      <PlanForm key={activePlan.id} plan={activePlan} readOnly={readOnly} />
    </Deck>
  );
}

// Backward compatibility export
export function PlanEditor({
  plan,
  readOnly,
}: {
  plan: EditablePlan;
  readOnly: boolean;
}) {
  return <PlanForm plan={plan} readOnly={readOnly} />;
}
