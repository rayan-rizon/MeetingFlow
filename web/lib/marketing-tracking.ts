import { getReleases } from "@/lib/downloads";
export const GTM_ID = "GTM-PC2534CM";
export const CONSENT_KEY = "mf-cookie-consent-v1";
export type TrackingConsent = { analytics: boolean; marketing: boolean };
export const DEFAULT_CONSENT: TrackingConsent = { analytics: true, marketing: true };
export function initialConsent(raw: string | null): TrackingConsent {
  return parseConsent(raw) ?? { ...DEFAULT_CONSENT };
}

const publicPaths = new Set(["/", "/download", "/pricing", "/help", "/contact", "/privacy", "/terms", "/refunds", "/security", "/changelog"]);
export function isMarketingPath(path: string) {
  return publicPaths.has(path.replace(/\/$/, "") || "/");
}

// Meta's SDK reads the document URL itself. Do not load vendors on URLs that
// could carry login codes, tokens, email addresses or arbitrary private data.
export function isTrackingUrlAllowed(href: string) {
  try {
    const url = new URL(href);
    if (!isMarketingPath(url.pathname)) return false;
    if (url.hash && !/^#[a-zA-Z0-9_-]{1,60}$/.test(url.hash)) return false;
    for (const [name, value] of url.searchParams) {
      if (name === 'os' && url.pathname === '/download' && /^(mac-arm64|windows-x64)$/.test(value)) continue;
      if (!['utm_source', 'utm_medium', 'utm_campaign', 'utm_term', 'utm_content', 'fbclid', 'gclid'].includes(name)) return false;
      if (!/^[a-zA-Z0-9 _.-]{1,300}$/.test(value)) return false;
    }
    return true;
  } catch { return false; }
}

export function parseConsent(raw: string | null): TrackingConsent | null {
  try {
    const value = JSON.parse(raw ?? "null");
    return value && typeof value.analytics === "boolean" && typeof value.marketing === "boolean"
      ? { analytics: value.analytics, marketing: value.marketing } : null;
  } catch { return null; }
}

// Only shipped installers count. Links to /download or Windows coming soon do not.
export function installerDetails(href: string) {
  try {
    const url = new URL(href);
    if (url.protocol === "https:" && ["www.meetingflowapp.com", "meetingflowapp.com"].includes(url.hostname)) {
      const release = getReleases().find(r => url.pathname === `/api/download/${r.id}` && r.status === "live");
      if (!release || new URL(release.href).hostname !== "downloads.meetingflowapp.com") return null;
      return installerDetails(release.href);
    }
    if (url.protocol !== "https:" || url.hostname !== "downloads.meetingflowapp.com") return null;
    const file = url.pathname.split("/").pop() ?? "";
    if (/\.dmg$/i.test(file) && url.pathname.startsWith("/mac/")) {
      return { platform: "macos", file_name: file, file_extension: "dmg", link_url: url.origin + url.pathname };
    }
    if (/\.(exe|msi|msix|zip)$/i.test(file) && url.pathname.startsWith("/windows/")) {
      return { platform: "windows", file_name: file, file_extension: file.split(".").pop()!, link_url: url.origin + url.pathname };
    }
    return null;
  } catch { return null; }
}

export function publicPageDetails(href: string, referrer: string) {
  const url = new URL(href);
  const result: Record<string, string> = { page_location: url.origin + url.pathname, page_path: url.pathname };
  try { result.page_referrer = referrer ? new URL(referrer).origin : ""; } catch { result.page_referrer = ""; }
  for (const [query, field] of [["utm_source", "campaign_source"], ["utm_medium", "campaign_medium"], ["utm_campaign", "campaign_name"]]) {
    const value = url.searchParams.get(query);
    if (value && /^[a-zA-Z0-9 _.-]{1,100}$/.test(value)) result[field] = value;
  }
  return result;
}
