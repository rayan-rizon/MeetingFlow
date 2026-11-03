/**
 * How recently the caller must have actually authenticated (password, Google,
 * email link) for an irreversible action. A long-lived refreshed session — a
 * laptop left signed in, a stolen cookie — is not enough.
 */
export const RECENT_AUTH_SECONDS = 15 * 60;

/**
 * The most recent authentication time in a verified session's `amr` claim.
 * Token refreshes keep the original entries, so this is the last real sign-in.
 */
export function lastAuthenticatedAt(claims: unknown): number | null {
  const amr = (claims as { amr?: unknown } | null)?.amr;
  if (!Array.isArray(amr)) return null;
  const methods = new Set(['password', 'oauth', 'otp', 'totp', 'sso/saml', 'webauthn', 'passkey']);
  const times = amr
    .filter((entry) => methods.has((entry as { method?: string })?.method ?? ''))
    .map((entry) => (entry as { timestamp?: unknown })?.timestamp)
    .filter((value): value is number => typeof value === "number" && Number.isFinite(value));
  return times.length > 0 ? Math.max(...times) : null;
}

export function isRecentlyAuthenticated(claims: unknown, nowSeconds = Date.now() / 1000): boolean {
  const at = lastAuthenticatedAt(claims);
  return at !== null && at <= nowSeconds && nowSeconds - at <= RECENT_AUTH_SECONDS;
}
