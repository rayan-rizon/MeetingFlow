import { ACQUISITION_COOKIE, channelFromCookie, classifySignupChannel } from "./signup-acquisition";
import { CONSENT_KEY, initialConsent } from "./marketing-tracking";

// Store only the channel, never raw URLs, click IDs, email addresses or IPs.
export function captureSignupChannel(analytics?: boolean) {
  try {
    const allowed = analytics ?? initialConsent(localStorage.getItem(CONSENT_KEY)).analytics;
    const suffix = `; Path=/; SameSite=Lax${location.protocol === "https:" ? "; Secure" : ""}`;
    if (!allowed) {
      document.cookie = `${ACQUISITION_COOKIE}=; Max-Age=0${suffix}`;
      return;
    }
    if (channelFromCookie(document.cookie) !== "unknown") return;
    const channel = classifySignupChannel(location.href, document.referrer);
    if (channel !== "unknown") document.cookie = `${ACQUISITION_COOKIE}=${channel}; Max-Age=2592000${suffix}`;
  } catch { /* Blocked browser storage must never prevent authentication. */ }
}
