"use client";

import { useAdminAction } from "@/components/console/use-admin-action";
import { ActionResult } from "@/components/console/action-result";

import { useState } from "react";
import { useFormStatus } from "react-dom";
import { Plus, Trash2 } from "lucide-react";
import {
  Button,
  Deck,
  DeckHeader,
  FIELD,
  Field,
  NUM,
  ReadOnlyNote,
} from "@/components/console/kit";
import { cn } from "@/lib/utils";
import { createPromoCode, deletePromoCode, togglePromoCode } from "../actions";

export function CreatePromoForm({ readOnly }: { readOnly: boolean }) {
  const { state, action, formProps } = useAdminAction(createPromoCode);

  return (
    <Deck>
      <DeckHeader
        label="New code"
        tone="brand"
        title="Create a promo code"
        note="Percentage off the first payment of a new subscription, monthly or annual. Excludes existing subscriptions and credit packs."
      />

      <form {...formProps} action={action} className="space-y-3 p-4">
        <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
          <Field label="Code" htmlFor="code" hint="A–Z, 0–9, dash, underscore" error={state.fieldErrors?.code}>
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

          <Field label="Discount %" htmlFor="discount_percent" error={state.fieldErrors?.discount_percent}>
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
           error={state.fieldErrors?.max_redemptions}>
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

          <Field label="Expires" htmlFor="valid_until" hint="Through end of day, UTC" error={state.fieldErrors?.valid_until}>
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
            <ActionResult state={state} />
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
 * Redeemed codes are disabled rather than deleted: reservations reference
 * them, so the history of who redeemed what stays intact. See DeletePromoButton
 * for codes nobody used.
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
  const { state, action, formProps } = useAdminAction(togglePromoCode);

  return (
    <form {...formProps} action={action} className="space-y-2 max-w-xs">
      <input type="hidden" name="id" value={id} />
      <input type="hidden" name="next_active" value={String(!isActive)} />
      <ToggleButton isActive={isActive} disabled={disabled} />
      <ActionResult state={state} />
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

/**
 * Two steps, because a delete cannot be undone: the first click asks, the
 * second deletes. Offered only for codes that were never redeemed.
 */
export function DeletePromoButton({ id, code }: { id: string; code: string }) {
  const [confirming, setConfirming] = useState(false);
  const { state, action, formProps } = useAdminAction(deletePromoCode);

  if (!confirming) {
    return (
      <Button
        type="button"
        tone="outline"
        onClick={() => setConfirming(true)}
        aria-label={`Delete ${code}`}
        title="Delete code"
        className="h-7 w-7 px-0 text-ink-tertiary hover:text-danger"
      >
        <Trash2 aria-hidden="true" className="size-3.5" />
      </Button>
    );
  }

  return (
    <form {...formProps} action={action} className="flex items-center gap-1.5">
      <input type="hidden" name="id" value={id} />
      <ConfirmDeleteButton />
      <Button
        type="button"
        tone="outline"
        onClick={() => setConfirming(false)}
        className="h-7 px-2.5 text-[11.5px]"
      >
        Keep
      </Button>
      <ActionResult state={state} />
    </form>
  );
}

function ConfirmDeleteButton() {
  const { pending } = useFormStatus();
  return (
    <Button
      type="submit"
      tone="danger"
      disabled={pending}
      loading={pending}
      className="h-7 px-2.5 text-[11.5px]"
    >
      Delete
    </Button>
  );
}
