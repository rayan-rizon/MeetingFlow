"use client";

import { useActionState } from "react";
import { useFormStatus } from "react-dom";
import { Button, Notice } from "@/components/console/kit";
import { clearFreeRefusal } from "../actions";
import { IDLE } from "../action-state";

function Submit() {
  const { pending } = useFormStatus();
  return (
    <Button type="submit" tone="brand" disabled={pending} loading={pending} className="h-7 px-2.5 text-[11px]">
      Lift
    </Button>
  );
}

/** Admits a refused Free account for the rest of the month. */
export function ClearRefusal({ userId }: { userId: string }) {
  const [state, action] = useActionState(clearFreeRefusal, IDLE);
  if (state.status === "success") {
    return <Notice status="success">{state.message}</Notice>;
  }
  return (
    <form action={action} className="flex items-center justify-end gap-2">
      <input type="hidden" name="user_id" value={userId} />
      {state.status === "error" ? <Notice status="error">{state.message}</Notice> : null}
      <Submit />
    </form>
  );
}
