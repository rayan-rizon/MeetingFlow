const SAFE_REDIRECT_BASE = "https://meetingflow.local";

export function normalizeNextPath(value: string | null | undefined, fallback = "/dashboard") {
  if (!value || /[\u0000-\u001f\u007f]/.test(value)) return fallback;

  try {
    const parsed = new URL(value, SAFE_REDIRECT_BASE);
    if (parsed.origin !== SAFE_REDIRECT_BASE) return fallback;
    if (!parsed.pathname.startsWith("/")) return fallback;
    // `new URL` collapses "/a/..//host" to the path "//host", which a browser
    // reads as a protocol-relative link to another site. A local path starts
    // with exactly one slash.
    const path = `${parsed.pathname}${parsed.search}${parsed.hash}`;
    if (path.startsWith("//") || path.includes("\\")) return fallback;
    return path;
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
