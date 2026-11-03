// Content-Security-Policy for the website.
//
// Every source below is something the site loads today:
//   * Cloudflare Turnstile (sign-in/sign-up): script, frame and its own calls.
//   * Google Tag Manager, loaded only after the visitor consents. The container
//     (GTM-PC2534CM) holds a Google tag, GA4 events, a click listener and one
//     custom HTML tag that loads Meta Pixel. It has no custom-JavaScript
//     variables, so nothing needs 'unsafe-eval'. docs/marketing-tracking.md.
//   * Supabase (auth and data from the browser) and Sentry (errors, via the
//     same-origin /monitoring tunnel, plus Replay's blob: worker).
//   * Fonts are self-hosted by next/font and every video is under /media.
// 'unsafe-inline' stays on script-src and style-src: Next.js writes inline
// bootstrap scripts, GTM re-injects its custom HTML tag as an inline script,
// and React/framer-motion set inline styles. The policy's value is in the
// directives that need no inline allowance: object-src, base-uri, form-action,
// frame-ancestors, and the host lists that bound where scripts, frames and
// network calls can go.

const GOOGLE_COLLECT = [
  "https://*.google-analytics.com",
  "https://*.analytics.google.com",
  "https://*.googletagmanager.com",
  "https://*.doubleclick.net",
  "https://www.google.com",
];
const META_PIXEL = ["https://connect.facebook.net", "https://www.facebook.com"];
const TURNSTILE = "https://challenges.cloudflare.com";
// Cloudflare Web Analytics: Cloudflare injects this beacon into pages itself
// (it is not in our source), loads it from `static.` and reports to the apex.
const CLOUDFLARE_INSIGHTS_SCRIPT = "https://static.cloudflareinsights.com";
const CLOUDFLARE_INSIGHTS_REPORT = "https://cloudflareinsights.com";

function origin(value) {
  try {
    return new URL(value).origin;
  } catch {
    return null;
  }
}

/** The `wss://` twin of an https origin, for Supabase Realtime. */
function websocketOrigin(httpsOrigin) {
  return httpsOrigin.replace(/^https:/, "wss:");
}

/**
 * @param {{ supabaseUrl?: string, sentryDsn?: string, development?: boolean }} options
 */
export function contentSecurityPolicy({ supabaseUrl, sentryDsn, development = false } = {}) {
  const supabase = supabaseUrl ? origin(supabaseUrl) : null;
  const sentry = sentryDsn ? origin(sentryDsn) : null;

  const connect = [
    "'self'",
    ...(supabase ? [supabase, websocketOrigin(supabase)] : []),
    ...(sentry ? [sentry] : []),
    "https://*.ingest.sentry.io",
    "https://*.ingest.us.sentry.io",
    "https://*.ingest.de.sentry.io",
    TURNSTILE,
    CLOUDFLARE_INSIGHTS_REPORT,
    ...GOOGLE_COLLECT,
    ...META_PIXEL,
    // `next dev` hot reload.
    ...(development ? ["ws://localhost:*", "http://localhost:*"] : []),
  ];

  const directives = {
    "default-src": ["'self'"],
    "script-src": [
      "'self'",
      "'unsafe-inline'",
      // `next dev` evaluates source maps; production never needs it.
      ...(development ? ["'unsafe-eval'"] : []),
      "https://www.googletagmanager.com",
      TURNSTILE,
      CLOUDFLARE_INSIGHTS_SCRIPT,
      "https://connect.facebook.net",
    ],
    "style-src": ["'self'", "'unsafe-inline'"],
    "img-src": ["'self'", "data:", "blob:", "https:"],
    "font-src": ["'self'", "data:"],
    "media-src": ["'self'", "blob:", "data:"],
    "connect-src": connect,
    "frame-src": [TURNSTILE, "https://www.googletagmanager.com", "https://*.doubleclick.net"],
    "worker-src": ["'self'", "blob:"],
    "manifest-src": ["'self'"],
    "object-src": ["'none'"],
    "base-uri": ["'self'"],
    "form-action": ["'self'"],
    "frame-ancestors": ["'none'"],
  };

  return Object.entries(directives)
    .map(([name, sources]) => `${name} ${sources.join(" ")}`)
    .join("; ");
}
