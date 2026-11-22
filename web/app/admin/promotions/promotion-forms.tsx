"use client";

import { useState } from "react";
import { useFormStatus } from "react-dom";
import { Plus, Trash2 } from "lucide-react";
import { useAdminAction } from "@/components/console/use-admin-action";
import { ActionResult } from "@/components/console/action-result";
import { Button, Deck, DeckHeader, FIELD, Field, ReadOnlyNote } from "@/components/console/kit";
import { cn } from "@/lib/utils";
import { MAX_BODY, MAX_CTA_LABEL, MAX_TITLE } from "@/lib/app-promotions";
import { createPromotion, deletePromotion, togglePromotion } from "./actions";

export function CreatePromotionForm({ readOnly }: { readOnly: boolean }) {
  const { state, action, formProps } = useAdminAction(createPromotion);
  const errors = state.fieldErrors;

  return (
    <Deck>
      <DeckHeader
        label="New offer"
        tone="brand"
        title="Show an offer in the app"
        note="Shown to signed-in people in the main window, never during a meeting. Times are UTC. It disappears by itself when it ends."
      />
      <form {...formProps} action={action} className="space-y-3 p-4">
        <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
          <Field label="Where" htmlFor="style" error={errors?.style}>
            <select id="style" name="style" defaultValue="strip" disabled={readOnly} className={FIELD}>
              <option value="strip">Top strip (slim)</option>
              <option value="toast">Corner card (bigger)</option>
            </select>
          </Field>
          <Field label="Platform" htmlFor="platform" error={errors?.platform}>
            <select id="platform" name="platform" defaultValue="all" disabled={readOnly} className={FIELD}>
              <option value="all">Mac and Windows</option>
              <option value="mac">Mac only</option>
              <option value="windows">Windows only</option>
            </select>
          </Field>
          <Field label="Who sees it" htmlFor="audience" error={errors?.audience}>
            <select id="audience" name="audience" defaultValue="all" disabled={readOnly} className={FIELD}>
              <option value="all">Everyone</option>
              <option value="free">Free plan only</option>
              <option value="paid">Paid plans only</option>
            </select>
          </Field>
          <Field label="Priority" htmlFor="priority" hint="Higher shows first" error={errors?.priority}>
            <input id="priority" name="priority" type="number" min={-100} max={100} defaultValue={0} disabled={readOnly} className={FIELD} />
          </Field>
        </div>

        <div className="grid gap-3 sm:grid-cols-2">
          <Field label="Title" htmlFor="title" hint={`Up to ${MAX_TITLE} characters`} error={errors?.title}>
            <input id="title" name="title" required maxLength={MAX_TITLE} placeholder="30% off Pro until Sunday" autoComplete="off" disabled={readOnly} className={FIELD} />
          </Field>
          <Field label="Details (corner card only)" htmlFor="body" hint={`Up to ${MAX_BODY} characters`} error={errors?.body}>
            <input id="body" name="body" maxLength={MAX_BODY} placeholder="Applies to your first payment." autoComplete="off" disabled={readOnly} className={FIELD} />
          </Field>
          <Field label="Button text" htmlFor="cta_label" hint={`Up to ${MAX_CTA_LABEL}. Leave empty for no button`} error={errors?.cta_label}>
            <input id="cta_label" name="cta_label" maxLength={MAX_CTA_LABEL} placeholder="Claim offer" autoComplete="off" disabled={readOnly} className={FIELD} />
          </Field>
          <Field label="Button link" htmlFor="cta_url" hint="Must start with https://meetingflowapp.com" error={errors?.cta_url}>
            <input id="cta_url" name="cta_url" type="url" placeholder="https://meetingflowapp.com/pricing" autoComplete="off" disabled={readOnly} className={FIELD} />
          </Field>
        </div>

        <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
          <Field label="Starts (UTC)" htmlFor="starts_at" hint="Empty = now" error={errors?.starts_at}>
            <input id="starts_at" name="starts_at" type="datetime-local" disabled={readOnly} className={FIELD} />
          </Field>
          <Field label="Ends (UTC)" htmlFor="ends_at" hint="At most 120 days" error={errors?.ends_at}>
            <input id="ends_at" name="ends_at" type="datetime-local" required disabled={readOnly} className={FIELD} />
          </Field>
          <Field label="Needs app version" htmlFor="min_app_version" hint="Empty = every version" error={errors?.min_app_version}>
            <input id="min_app_version" name="min_app_version" placeholder="1.2.0" autoComplete="off" disabled={readOnly} className={FIELD} />
          </Field>
          <label className="flex items-center gap-2 pt-6 text-[12.5px] text-ink-secondary">
            <input type="checkbox" name="dismissible" defaultChecked disabled={readOnly} />
            Can be closed with ×
          </label>
        </div>

        <div className="flex flex-wrap items-center gap-3">
          {readOnly ? <ReadOnlyNote /> : <CreateButton />}
          {state.status !== "idle" ? <ActionResult state={state} /> : null}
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
      Save offer
    </Button>
  );
}

export function TogglePromotionButton({ id, isActive, disabled }: { id: string; isActive: boolean; disabled: boolean }) {
  const { state, action, formProps } = useAdminAction(togglePromotion);
  return (
    <form {...formProps} action={action} className="space-y-2 max-w-xs">
      <input type="hidden" name="id" value={id} />
      <input type="hidden" name="next_active" value={String(!isActive)} />
      <ToggleButton isActive={isActive} disabled={disabled} />
      <ActionResult state={state} />
    </form>
  );
}

function ToggleButton({ isActive, disabled }: { isActive: boolean; disabled: boolean }) {
  const { pending } = useFormStatus();
  return (
    <Button
      type="submit"
      tone="outline"
      disabled={pending || disabled}
      loading={pending}
      className={cn("h-7 px-2.5 text-[11.5px]", !isActive && "border-ok/25 bg-ok-dim text-ok hover:bg-ok/20")}
    >
      {isActive ? "Switch off" : "Switch on"}
    </Button>
  );
}

/** Two steps, because a delete cannot be undone. */
export function DeletePromotionButton({ id, title }: { id: string; title: string }) {
  const [confirming, setConfirming] = useState(false);
  const { state, action, formProps } = useAdminAction(deletePromotion);

  if (!confirming) {
    return (
      <Button
        type="button"
        tone="outline"
        onClick={() => setConfirming(true)}
        aria-label={`Delete ${title}`}
        title="Delete offer"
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
      <Button type="button" tone="outline" onClick={() => setConfirming(false)} className="h-7 px-2.5 text-[11.5px]">
        Keep
      </Button>
      <ActionResult state={state} />
    </form>
  );
}

function ConfirmDeleteButton() {
  const { pending } = useFormStatus();
  return (
    <Button type="submit" tone="danger" disabled={pending} loading={pending} className="h-7 px-2.5 text-[11.5px]">
      Delete
    </Button>
  );
}
