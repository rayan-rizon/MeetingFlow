import "server-only";

import { redirect } from "next/navigation";
import { getAccountSnapshot } from "@/lib/account";
import { createClient } from "@/lib/supabase/server";
import type { SyncRecord } from "@/lib/basic-sync";

export async function getBasicSyncPageData(nextPath: string) {
  const snapshot = await getAccountSnapshot();
  if (!snapshot) redirect(`/sign-in?next=${encodeURIComponent(nextPath)}`);

  const planId =
    snapshot.credit?.plan_id ?? snapshot.subscription?.plan_id ?? "free";
  const paid = ["starter", "pro", "unlimited"].includes(planId);
  if (!paid) {
    return {
      userId: snapshot.user.id,
      paid: false,
      allowedModels: [] as string[],
      rows: [] as SyncRecord[],
      error: null as string | null,
    };
  }

  const db = await createClient();
  const result = await db.rpc("read_basic_sync");
  return {
    userId: snapshot.user.id,
    paid: true,
    allowedModels: snapshot.plan?.allowed_models ?? [],
    rows: (result.data ?? []) as SyncRecord[],
    error: result.error
      ? "Device sync is unavailable. Retry loading your profiles."
      : null,
  };
}
