/**
 * The signed-in user's id from access-token claims whose signature has already
 * been checked (by the platform gateway, or locally against the project JWKS).
 *
 * A valid signature alone does not make a user: the anon and service-role keys
 * are signed by the same project. Only `role: authenticated` with a user UUID
 * and an unexpired `exp` is accepted.
 */
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function userIdFromClaims(claims: Record<string, unknown> | null | undefined, nowMs = Date.now()): string | null {
  if (!claims) return null;
  const { sub, role, exp } = claims;
  if (role !== "authenticated" || typeof sub !== "string" || !UUID.test(sub)) return null;
  // The verifier checks expiry too; this keeps a stale token out if it ever does not.
  if (typeof exp !== "number" || exp * 1000 <= nowMs) return null;
  return sub;
}
