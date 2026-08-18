"use client";

import { useActionState } from "react";
import { useFormStatus } from "react-dom";
import { AlertCircle, Check, Loader2, Plus } from "lucide-react";
import { Field, Panel, SectionHeader, fieldClass } from "@/components/ui/primitives";
import { createPromoCode, togglePromoCode } from "../actions";
import { IDLE } from "../action-state";

export function CreatePromoForm({ readOnly }: { readOnly: boolean }) {
  const [state, action] = useActionState(createPromoCode, IDLE);

  return (
    <Panel className="p-5">
      <SectionHeader
        eyebrow="New code"
        title="Create a promo code"
        description="Percentage off the first subscription payment. Validation and redemption are enforced server-side."
      />

      <form action={action} className="mt-5 space-y-5">
        <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
          <Field label="Code" htmlFor="code" hint="A–Z, 0–9, dash, underscore">
            <input
              id="code"
              name="code"
              required
              placeholder="LAUNCH20"
              autoComplete="off"
              disabled={readOnly}
              className={`${fieldClass} font-mono uppercase`}
            />
          </Field>

          <Field label="Discount %" htmlFor="discount_percent">
            <input
              id="discount_percent"
              name="discount_percent"
              type="number"
              min={1}
              max={100}
              defaultValue={20}
              required
              disabled={readOnly}
              className={`${fieldClass} tabular`}
            />
          </Field>

          <Field
            label="Max redemptions"
            htmlFor="max_redemptions"
            hint="0 for unlimited"
          >
            <input
              id="max_redemptions"
              name="max_redemptions"
              type="number"
              min={0}
              defaultValue={0}
              disabled={readOnly}
              className={`${fieldClass} tabular`}
            />
          </Field>

          <Field label="Expires" htmlFor="valid_until" hint="Optional">
            <input
              id="valid_until"
              name="valid_until"
              type="date"
              disabled={readOnly}
              className={fieldClass}
            />
          </Field>
        </div>

        <div className="flex flex-wrap items-center gap-4">
          {readOnly ? (
            <p className="text-[13px] text-ink-tertiary">
              Support accounts have read-only access.
            </p>
          ) : (
            <CreateButton />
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

function CreateButton() {
  const { pending } = useFormStatus();

  return (
    <button
      type="submit"
      disabled={pending}
      className="inline-flex h-10 items-center gap-2 rounded-xl bg-brand-400 px-5 text-[13px] font-bold text-brand-fg transition-colors hover:bg-brand-300 disabled:opacity-60"
    >
      {pending ? (
        <Loader2 className="size-4 animate-spin" />
      ) : (
        <Plus className="size-4" />
      )}
      Create code
    </button>
  );
}

/**
 * Codes are disabled rather than deleted: `promo_redemptions` references them,
 * so the history of who redeemed what stays intact.
 */
export function TogglePromoButton({
  id,
  isActive,
  disabled,
}: {
  id: string;
  isActive: boolean;
  disabled: boolean;
}) {
  const [, action] = useActionState(togglePromoCode, IDLE);

  return (
    <form action={action}>
      <input type="hidden" name="id" value={id} />
      <input type="hidden" name="next_active" value={String(!isActive)} />
      <ToggleButton isActive={isActive} disabled={disabled} />
    </form>
  );
}

function ToggleButton({
  isActive,
  disabled,
}: {
  isActive: boolean;
  disabled: boolean;
}) {
  const { pending } = useFormStatus();

  return (
    <button
      type="submit"
      disabled={pending || disabled}
      className={`inline-flex h-8 items-center gap-1.5 rounded-lg border px-3 text-[12px] font-semibold transition-colors disabled:opacity-40 ${
        isActive
          ? "border-hairline bg-white/[0.04] text-ink-secondary hover:bg-white/[0.08]"
          : "border-ok/25 bg-ok-dim text-ok hover:bg-ok/20"
      }`}
    >
      {pending ? <Loader2 className="size-3 animate-spin" /> : null}
      {isActive ? "Disable" : "Enable"}
    </button>
  );
}
