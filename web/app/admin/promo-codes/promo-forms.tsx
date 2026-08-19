"use client";

import { useActionState } from "react";
import { useFormStatus } from "react-dom";
import { Plus } from "lucide-react";
import {
  Button,
  Deck,
  DeckHeader,
  FIELD,
  Field,
  NUM,
  Notice,
  ReadOnlyNote,
} from "@/components/console/kit";
import { cn } from "@/lib/utils";
import { createPromoCode, togglePromoCode } from "../actions";
import { IDLE } from "../action-state";

export function CreatePromoForm({ readOnly }: { readOnly: boolean }) {
  const [state, action] = useActionState(createPromoCode, IDLE);

  return (
    <Deck>
      <DeckHeader
        label="New code"
        tone="brand"
        title="Create a promo code"
        note="Percentage off the first subscription payment. Validation and redemption are enforced server-side."
      />

      <form action={action} className="space-y-3 p-4">
        <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
          <Field label="Code" htmlFor="code" hint="A–Z, 0–9, dash, underscore">
            <input
              id="code"
              name="code"
              required
              placeholder="LAUNCH20"
              autoComplete="off"
              disabled={readOnly}
              className={cn(FIELD, NUM, "uppercase")}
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
              className={cn(FIELD, NUM)}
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
              className={cn(FIELD, NUM)}
            />
          </Field>

          <Field label="Expires" htmlFor="valid_until" hint="Optional">
            <input
              id="valid_until"
              name="valid_until"
              type="date"
              disabled={readOnly}
              className={cn(FIELD, NUM)}
            />
          </Field>
        </div>

        <div className="flex flex-wrap items-center gap-3">
          {readOnly ? <ReadOnlyNote /> : <CreateButton />}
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

function CreateButton() {
  const { pending } = useFormStatus();
  return (
    <Button type="submit" disabled={pending} loading={pending}>
      {pending ? null : <Plus aria-hidden="true" className="size-3.5" />}
      Create code
    </Button>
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
    <Button
      type="submit"
      tone="outline"
      disabled={pending || disabled}
      loading={pending}
      className={cn(
        "h-7 px-2.5 text-[11.5px]",
        !isActive && "border-ok/25 bg-ok-dim text-ok hover:bg-ok/20",
      )}
    >
      {isActive ? "Disable" : "Enable"}
    </Button>
  );
}
