const SAFE_REDIRECT_BASE = "https://meetingflow.local";

export function normalizeNextPath(value: string | null | undefined, fallback = "/dashboard") {
  if (!value || /[\u0000-\u001f\u007f]/.test(value)) return fallback;

  try {
    const parsed = new URL(value, SAFE_REDIRECT_BASE);
    if (parsed.origin !== SAFE_REDIRECT_BASE) return fallback;
    if (!parsed.pathname.startsWith("/")) return fallback;
    return `${parsed.pathname}${parsed.search}${parsed.hash}`;
  } catch {
    return fallback;
  }
}

export function withRequestedPlan(
  value: string | null | undefined,
  requestedPlan: string | null | undefined,
) {
  const next = normalizeNextPath(value);
  if (!requestedPlan || !/^[a-z0-9_-]{1,64}$/i.test(requestedPlan)) return next;

  const parsed = new URL(next, SAFE_REDIRECT_BASE);
  if (parsed.pathname !== "/dashboard/billing") return next;

  parsed.searchParams.set("plan", requestedPlan);
  parsed.hash = "plans";
  return `${parsed.pathname}${parsed.search}${parsed.hash}`;
}
