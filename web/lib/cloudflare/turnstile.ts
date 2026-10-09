import { securityResponse } from "./edge-policy";

export async function verifyTurnstile(
  secret: string,
  token: unknown,
  action: string,
  hostname: string,
  ip: string | null,
  fetcher: typeof fetch = fetch,
) {
  if (!secret) return securityResponse("Verification is temporarily unavailable. Please try again.", 503);
  if (typeof token !== "string" || !token || token.length > 2048) {
    return securityResponse("Complete the security check and try again.", 400);
  }
  try {
    const response = await fetcher("https://challenges.cloudflare.com/turnstile/v0/siteverify", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ secret, response: token, ...(ip ? { remoteip: ip } : {}) }),
      signal: AbortSignal.timeout(8_000),
      cache: "no-store",
    });
    if (!response.ok) throw new Error("Siteverify unavailable");
    const result = await response.json() as { success?: boolean; action?: string; hostname?: string };
    if (result.success !== true || result.action !== action || result.hostname !== hostname) {
      return securityResponse("Security check expired or failed. Please try again.", 400);
    }
    return null;
  } catch {
    console.error("Turnstile verification unavailable");
    return securityResponse("Verification is temporarily unavailable. Please try again.", 503);
  }
}
