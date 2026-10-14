// The worker runs every minute. Writing an "ok" row on every run produced
// ~1,400 rows a day (80% of provider_health_events) that drowned the real
// signals, while the two early-return failure paths wrote nothing at all.
// Failures are always recorded; a healthy run is recorded when it did work, and
// otherwise as a heartbeat at most once an hour.
export const HEARTBEAT_MS = 60 * 60 * 1000;

export function shouldRecordHealth(
  status: "ok" | "error",
  didWork: boolean,
  lastOkAt: string | null,
  now: number,
): boolean {
  if (status === "error" || didWork) return true;
  const last = lastOkAt ? Date.parse(lastOkAt) : NaN;
  return !Number.isFinite(last) || now - last >= HEARTBEAT_MS;
}

// deno-lint-ignore no-explicit-any
export async function recordWorkerHealth(
  db: any,
  status: "ok" | "error",
  errorCode: string | null,
  didWork: boolean,
): Promise<void> {
  try {
    let lastOkAt: string | null = null;
    if (status === "ok" && !didWork) {
      const { data } = await db.from("provider_health_events")
        .select("created_at").eq("component", "lifecycle-email-worker")
        .eq("status", "ok").order("created_at", { ascending: false })
        .limit(1).maybeSingle();
      lastOkAt = data?.created_at ?? null;
    }
    if (!shouldRecordHealth(status, didWork, lastOkAt, Date.now())) return;
    await db.from("provider_health_events").insert({
      component: "lifecycle-email-worker",
      provider: "Resend",
      status,
      error_code: errorCode,
    });
  } catch { /* telemetry must never fail the worker */ }
}
