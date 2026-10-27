import { userIdFromClaims } from "../_shared/user-claims.ts";

/**
 * The signed-in user behind a relay connection, verified without a database
 * round trip.
 *
 * flux-relay must run with `verify_jwt = false` (the gateway would refuse the
 * WebSocket upgrade), so it checks the token itself. It used to ask the Auth
 * server (`auth.getUser`), which reads the session from Postgres: on Free
 * compute that took up to 9.2 s during DB stalls (prod `timing flux-relay`
 * `auth;dur=`, 2026-10-27), and every idle-lane resume paid it.
 *
 * `auth.getClaims` verifies the ES256 signature against the project's JWKS,
 * which supabase-js caches per project for 10 minutes across clients, so a
 * warm isolate verifies with no network at all. Tokens without a `kid` or
 * signed with HS256 (legacy keys) still fall back to `getUser` inside
 * `getClaims`, which is slower but equally strict.
 *
 * Security tradeoff (same as ai-proxy v81, gateway-auth.ts): local
 * verification does not see revocation. A user who signs out, or whose session
 * is deleted or banned, keeps a relay-usable access token until its `exp`
 * (the project's JWT expiry, 1 hour by default). The lease RPC still bills and
 * plan-gates that user, so the exposure is that user's own credits for at most
 * one token lifetime, not anyone else's.
 */
export interface ClaimsVerifier {
  getClaims(jwt: string): Promise<{
    data: { claims: Record<string, unknown> } | null;
    error: { message: string } | null;
  }>;
}

export async function verifiedSessionUserId(
  auth: ClaimsVerifier,
  token: string,
  nowMs = Date.now(),
): Promise<{ userId: string } | { refusal: string }> {
  let result: Awaited<ReturnType<ClaimsVerifier["getClaims"]>>;
  try {
    result = await auth.getClaims(token);
  } catch (error) {
    return { refusal: error instanceof Error ? error.message : "verification failed" };
  }
  if (result.error) return { refusal: result.error.message };
  const userId = userIdFromClaims(result.data?.claims, nowMs);
  return userId ? { userId } : { refusal: "not a signed-in user" };
}
