"use client";

import { useActionState, useLayoutEffect, useRef, type FormEvent } from "react";
import { unstable_rethrow } from "next/navigation";
import { IDLE, type ActionState } from "@/app/admin/action-state";

export function useAdminAction(serverAction: (state: ActionState, form: FormData) => Promise<ActionState>) {
  const formRef = useRef<HTMLFormElement>(null);
  const draft = useRef<FormData | null>(null);
  const [state, action] = useActionState(async (previous: ActionState, form: FormData): Promise<ActionState> => {
    draft.current = form;
    try {
      const result = await serverAction(previous, form);
      return result;
    } catch (error) {
      unstable_rethrow(error);
      const digest = error && typeof error === "object" && "digest" in error && typeof error.digest === "string" && /^[A-Za-z0-9_-]{1,80}$/.test(error.digest) ? error.digest : undefined;
      const result: ActionState = { status: "error", message: "We couldn’t confirm this change. Refresh the record before retrying." + (digest ? " If it continues, contact support with the reference." : ""), reference: digest, support: Boolean(digest) };
      return result;
    }
  }, IDLE);

  useLayoutEffect(() => {
    if (state.status !== "error") return;
    // React can reset uncontrolled fields even when the action returns an
    // error. Restore the latest draft after that commit, before painting.
    if (draft.current && formRef.current) {
      for (const control of Array.from(formRef.current.elements)) {
        if (!(control instanceof HTMLInputElement || control instanceof HTMLSelectElement || control instanceof HTMLTextAreaElement) || !control.name) continue;
        const values = draft.current.getAll(control.name).map(String);
        if (control instanceof HTMLInputElement && ["checkbox", "radio"].includes(control.type)) control.checked = values.includes(control.value);
        else if (control instanceof HTMLSelectElement && control.multiple) {
          for (const option of Array.from(control.options)) option.selected = values.includes(option.value);
        } else if (!(control instanceof HTMLInputElement && control.type === "file")) control.value = values[0] ?? "";
      }
    }
    const firstField = Object.keys(state.fieldErrors ?? {})[0];
    const control = firstField ? formRef.current?.elements.namedItem(firstField) : null;
    if (control instanceof HTMLElement) control.focus();
  }, [state]);

  return { state, action, formProps: {
    ref: formRef,
    onInput: (event: FormEvent<HTMLFormElement>) => {
      draft.current = new FormData(event.currentTarget);
    },
  } };
}
