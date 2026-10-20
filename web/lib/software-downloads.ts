import type { PlatformRelease } from "@/lib/downloads";

export const DOWNLOAD_CONSENT_COOKIE = "mf-download-analytics";
export function requestCookie(raw: string | null, name: string) {
  const value = raw?.split(";").map(p => p.trim()).find(p => p.startsWith(`${name}=`))?.slice(name.length + 1);
  try { return value ? decodeURIComponent(value) : undefined; } catch { return undefined; }
}

/** Repeated clicks/auto-starts share an event for 30 minutes, per release.
 * This is request deduplication, not a person/device fingerprint.
 */
export function downloadEvent(request: Request, release: PlatformRelease) {
  const cookies = request.headers.get("cookie");
  if (request.method !== "GET" || requestCookie(cookies, DOWNLOAD_CONSENT_COOKIE) === "0" ||
      /prefetch|prerender/i.test(`${request.headers.get("purpose")} ${request.headers.get("sec-purpose")}`) ||
      /bot|crawler|spider|preview/i.test(request.headers.get("user-agent") ?? "")) return null;
  const name = `mf-download-${release.id}`;
  const tag = release.version ?? "unreported";
  const previous = requestCookie(cookies, name);
  const previousId = previous?.startsWith(`${tag}:`) ? previous.slice(tag.length + 1) : "";
  const eventId = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(previousId) ? previousId : crypto.randomUUID();
  return { name, value: `${tag}:${eventId}`, row: {
    event_id: eventId, platform: release.id,
    architecture: release.id === "mac" ? "arm64" : "x64",
    version: release.version ?? null, channel: release.beta ? "beta" : "stable",
    artifact_path: new URL(release.href).pathname,
  } };
}
