"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import type { ActionState } from "@/app/admin/action-state";
import { Notice } from "./kit";

export function ActionResult({ state }: { state: ActionState }) {
  const router = useRouter();
  if (state.status === "idle") return null;
  return <Notice status={state.status}>
    <span className="min-w-0 break-words">
      {state.message}
      {state.reference ? <span className="mt-1 block font-mono text-[11px]">Reference: {state.reference}{state.code ? ` · Code: ${state.code}` : ""}</span> : null}
      {state.status === "error" && !state.fieldErrors ? <span className="mt-2 flex flex-wrap gap-x-4 gap-y-2">
        <button type="button" onClick={() => router.refresh()} className="font-semibold underline underline-offset-2">Refresh record</button>
        {state.support === true ? <Link href="/contact" className="font-semibold underline underline-offset-2">Contact support</Link> : null}
      </span> : null}
    </span>
  </Notice>;
}
