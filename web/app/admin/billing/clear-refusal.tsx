"use client";

import { useAdminAction } from "@/components/console/use-admin-action";
import { ActionResult } from "@/components/console/action-result";

import { useFormStatus } from "react-dom";
import { Button } from "@/components/console/kit";
import { clearFreeRefusal } from "../actions";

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
  const { state, action, formProps } = useAdminAction(clearFreeRefusal);
  if (state.status === "success") {
    return <ActionResult state={state} />;
  }
  return (
    <form {...formProps} action={action} className="flex max-w-sm flex-col items-end gap-2">
      <input type="hidden" name="user_id" value={userId} />
      {state.status === "error" ? <ActionResult state={state} /> : null}
      <Submit />
    </form>
  );
}
