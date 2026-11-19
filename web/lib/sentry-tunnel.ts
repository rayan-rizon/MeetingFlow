/**
 * Same-origin relay for browser Sentry envelopes (ad-blocker friendly).
 *
 * Why this is not Sentry's generated `tunnelRoute` rewrite: that rewrite proxies
 * every request header to Sentry (the visitor's Supabase session cookies
 * included) and accepts any org/project in the query string. This relay
 * forwards only the body, to the one project in our own DSN.
 */

export const MAX_ENVELOPE_BYTES = 5 * 1024 * 1024;

export type SentryTarget = { host: string; projectId: string };

/** `https://<key>@o123.ingest.us.sentry.io/456` -> host + project id. */
export function parseSentryDsn(dsn: string | undefined | null): SentryTarget | null {
  if (!dsn) return null;
  try {
    const url = new URL(dsn);
    const projectId = url.pathname.split("/").filter(Boolean).pop() ?? "";
    if (url.protocol !== "https:" || !/^\d+$/.test(projectId)) return null;
    if (!/(^|\.)sentry\.io$/.test(url.hostname)) return null;
    return { host: url.host, projectId };
  } catch {
    return null;
  }
}

/** The DSN named in an envelope's first line, which Sentry requires to be present. */
export function envelopeDsn(body: Uint8Array): string | null {
  const newline = body.indexOf(0x0a);
  const headerBytes = newline === -1 ? body : body.subarray(0, newline);
  try {
    const header = JSON.parse(new TextDecoder().decode(headerBytes));
    return typeof header?.dsn === "string" ? header.dsn : null;
  } catch {
    return null;
  }
}

export function upstreamEnvelopeUrl(target: SentryTarget): string {
  return `https://${target.host}/api/${target.projectId}/envelope/?hsts=0`;
}

/** Returns the upstream URL when the envelope is for our own project, else null. */
export function resolveTunnelTarget(body: Uint8Array, configuredDsn: string | undefined): string | null {
  const ours = parseSentryDsn(configuredDsn);
  const claimed = parseSentryDsn(envelopeDsn(body));
  if (!ours || !claimed) return null;
  if (ours.host !== claimed.host || ours.projectId !== claimed.projectId) return null;
  return upstreamEnvelopeUrl(ours);
}
