/**
 * The caller's user id, read from the access token the platform gateway has
 * already verified.
 *
 * ai-proxy runs with `verify_jwt = true` (supabase/config.toml), so the gateway
 * rejects a forged, malformed or expired token before this function runs.
 * Asking the Auth server about the same token again (`auth.getUser`) cost
 * 0.2–0.7 s before every live answer (production timing logs, 2026-10-27).
 *
 * The checks here only reject tokens the gateway would also pass that are not
 * a signed-in user: the anon and service-role keys (no user, other role).
 */
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function userIdFromVerifiedJwt(authorization: string | null, nowMs = Date.now()): string | null {
  const token = authorization?.match(/^Bearer\s+(\S+)$/i)?.[1];
  const payload = token?.split(".")[1];
  if (!payload) return null;
  let claims: Record<string, unknown>;
  try {
    const base64 = payload.replace(/-/g, "+").replace(/_/g, "/");
    claims = JSON.parse(atob(base64.padEnd(Math.ceil(base64.length / 4) * 4, "=")));
  } catch {
    return null;
  }
  const { sub, role, exp } = claims;
  if (role !== "authenticated" || typeof sub !== "string" || !UUID.test(sub)) return null;
  // The gateway checks expiry too; this keeps a stale token out if it ever does not.
  if (typeof exp !== "number" || exp * 1000 <= nowMs) return null;
  return sub;
}
