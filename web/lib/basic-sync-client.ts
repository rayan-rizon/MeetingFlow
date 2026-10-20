"use client";
import { createClient } from "@/lib/supabase/client";
import { appConfig } from "@/lib/config";
import type { SyncRecord } from "@/lib/basic-sync";

/** Freeze the account's token before sending private profile text. A later account switch cannot retarget the request. */
export async function basicSyncRpc(name: "read_basic_sync" | "write_basic_sync", userId: string, body: Record<string, unknown> = {}) {
  const { data, error } = await createClient().auth.getSession();
  if (error || !data.session || data.session.user.id !== userId) throw new Error("Your account changed. Reload this page before syncing.");
  const response = await fetch(`${appConfig.supabaseUrl}/rest/v1/rpc/${name}`, {
    method: "POST", cache: "no-store",
    headers: { "Content-Type": "application/json", apikey: appConfig.supabaseAnonKey, Authorization: `Bearer ${data.session.access_token}` },
    body: JSON.stringify(body),
  });
  const result = await response.json();
  if (!response.ok) return { data: null, error: { code: String(result.code ?? response.status), message: String(result.message ?? "Sync is unavailable. Retry.") } };
  return { data: result as SyncRecord | SyncRecord[], error: null };
}
