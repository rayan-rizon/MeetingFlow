# Cloudflare web protection

`worker.ts` wraps the generated OpenNext handler. `wrangler.jsonc` is the source
for production bindings, budgets and the public Turnstile site key. Store the
Turnstile secret with Wrangler secrets; never commit it or put it in a
`NEXT_PUBLIC_` variable.

## Authentication and billing

- Email sign-in, signup and signed-out recovery use `/api/auth/{signin,signup,reset}`.
  Each request requires a matching browser Origin and a server-validated
  Turnstile token whose hostname and action match the request.
- The three auth actions and authenticated `/api/account/reset-password` share
  an IP budget of 10 requests per 60 seconds. Requests to checkout and portal
  share an IP budget of 30 requests per 60 seconds.
- After successful challenge verification, auth has a second budget of five
  attempts per email/action per 60 seconds. Email keys are SHA-256 digests;
  rejected challenges cannot consume a victim's email budget.
- Checkout and portal additionally share six requests per verified user per
  60 seconds. The user ID comes from Supabase `getUser()`, never a request body.
- Dashboard recovery requires an existing verified session, always sends to
  that user's email and shares the signed-out recovery email budget. It retains
  the `/auth/callback?next=/reset-password` redirect.
- Denials return private, non-cacheable JSON. Rate denials include HTTP 429 and
  `Retry-After: 60`. Missing bindings and verification outages fail closed.
- The client creates a fresh challenge after each submission and mode change.
  Expired tokens disable submit; blocked scripts display a reload action.

Cloudflare rate-limiter counters are approximate and local to each Cloudflare
location. Short bursts can exceed a configured budget before counters converge.
These bindings protect web requests; backend billing credits and quotas remain
authoritative. Native applications and direct Supabase Auth requests remain on
the existing Supabase protection. Project-wide Supabase CAPTCHA is deliberately
not enabled, because the native clients do not yet provide challenge tokens.
Google OAuth continues through its existing Supabase/Google flow.

## Zone-level TLS and crawler behavior

- Always Use HTTPS is enabled, minimum TLS is 1.2, and HSTS is enabled for
  63,072,000 seconds with `includeSubDomains` and `preload`.
- Keep Bot Fight Mode and AI Labyrinth disabled unless crawler compatibility is
  re-evaluated. The app already challenges sensitive auth actions and applies
  route-specific limits; broad bot challenges could interfere with search and
  AI crawlers that should be able to read public pages.
- `links.meetingflowapp.com` remains DNS-only because its CNAME targets
  Resend's click-tracking service. Do not proxy it without confirming Resend's
  tracking and TLS configuration still works.

## Anonymous public HTML caching

- Only full-document GETs to `www.meetingflowapp.com` are eligible. The homepage
  has a 30-second edge TTL. Help, changelog, security, privacy, terms and refunds
  have a five-minute edge TTL. Pricing and download remain live.
- Any Cookie, Authorization, query string, RSC/Next router header, Range,
  server-action header or explicit no-cache request bypasses HTML caching.
- Cache keys include the Worker version and a digest of the exact User-Agent,
  preserving platform download buttons and crawler rendering across releases.
- Eligible renders receive only Accept and User-Agent headers; forwarding and
  other untrusted Next headers cannot influence shared HTML.
- Only successful HTML without Set-Cookie or `Vary: *` is stored. Cache outages
  fall back to rendering. `X-MF-Cache` reports MISS, HIT or BYPASS.
- Edge storage gets the TTL; outgoing HTML is `private, no-store` so browsers
  and intermediary caches cannot retain it after an auth-state change.
- The homepage plan teaser can be up to 30 seconds old after an admin price
  edit. The pricing page and actual checkout always use live backend data.
- Assets keep their existing immutable caching. No broad "Cache Everything"
  dashboard rule is needed.

## Vulnerability disclosure

- Cloudflare's native zone-level Security.txt setting is enabled and serves
  `/.well-known/security.txt` on both apex and canonical `www` hosts.
- The current fields are Contact `https://www.meetingflowapp.com/contact`,
  Policy `https://www.meetingflowapp.com/security`, Canonical
  `https://www.meetingflowapp.com/.well-known/security.txt`, preferred language
  `en`, and Expires `2027-10-13T00:00:00Z`. Renew the expiration before it lapses.
- Manage the disclosure file in Cloudflare Security Center's native Security.txt
  settings. Keep the app and Worker configuration free of a duplicate endpoint.

## Development and verification

Run `npm run test:cloudflare`, `npm run lint`, and `npm run cf:build` with Node 24.
The focused tests exercise the real route handlers with controlled dependencies,
plus the Worker cache and verification policies. Expected outage logs in these
tests confirm failure handling.

`npm run dev` initializes OpenNext's local Cloudflare bindings. For real local
challenge tests, use a separate development widget allowing localhost and keep
its `TURNSTILE_SITE_KEY` and `TURNSTILE_SECRET_KEY` in ignored `.dev.vars`.
Production's widget allows only the two production domains. Dummy or production
tokens should not be accepted on localhost.

Build before deploying with `npx opennextjs-cloudflare deploy --env ""`. After
deployment, verify actual binding presence and active version, repeated anonymous
HTML requests, private/RSC bypasses, challenge rejection, and paced HTTP 429
responses. Real challenge completion must be tested separately from synthetic
UI callbacks and mocked Siteverify responses.
