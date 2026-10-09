# Meeting Flow — Web Control Surface

This is the Next.js web application for Meeting Flow, providing the commercial and setup layer for the product.

## Product Context
The web app is NOT the product runtime. It handles:
- **Authentication**: Email/Password or Google via Supabase Auth.
- **Account Workspace**: User-specific profile and billing management.
- **Setup Management**: Plan and profile-slot controls; sensitive meeting context remains encrypted in each native app.
- **Billing**: Membership and plan limits through Stripe (via Supabase Edge Functions).
- **Distribution**: Providing download links for native macOS and Windows clients.

## Tech Stack
- **Framework**: Next.js 16 (App Router), deployed to Cloudflare Workers with OpenNext
- **Styling**: Tailwind CSS
- **Database/Auth**: Supabase (via `@supabase/ssr`)
- **Icons**: Lucide React

## Getting Started

Run from root directory:
```bash
npm install
npm run dev
```

Or run from the `web/` directory directly:
```bash
cd web
npm install
npm run dev
```

## Setup
Ensure you have the required environment variables in `.env` (copy from `.env.example`).


## Cloudflare deployment

Use Node.js 22 or newer. Run from `web/`:

```sh
npm ci
npm run lint
npm run cf:build
npm run cf:preview
```

`cf:preview` runs the built app in the Workers runtime, including the server,
auth middleware and API routes. `next dev` alone does not test that runtime.

Set the public Supabase URL and publishable/anon key, canonical site URL, and
optional Sentry DSN before building; Next.js embeds `NEXT_PUBLIC_*` variables
at build time. The website does not require a Supabase service-role key.
Authentication, database policies and Stripe edge functions remain on Supabase.
Sentry source-map uploads optionally use a build-only `SENTRY_AUTH_TOKEN`.

Authenticate Wrangler to the account in `wrangler.jsonc`, then deploy:

```sh
npm run cf:deploy:staging
npm run cf:deploy
```

Staging is `meeting-flow-web-staging.rayan-rizon.workers.dev`, is not indexed,
and has no production routes. Production uses `meeting-flow-web` and
the two Worker Custom Domains in `wrangler.jsonc`. Cloudflare owns the website's
DNS routing and TLS certificates; OpenNext serves the application directly from
Workers. The Vercel project and its website CNAME records have been removed.
Email and download subdomains are unchanged.
The apex redirects to `https://www.meetingflowapp.com` while preserving the path
and query. All `workers.dev` pages send `X-Robots-Tag: noindex, nofollow`.

The Edge `middleware.ts` convention is intentional: Next.js Node `proxy.ts`
creates a much larger middleware bundle and is not fully supported by OpenNext.
Keep session refresh and protected-route authorization checks when changing it.

### Automatic Git deployments

Cloudflare Workers Builds is connected to `rayan-rizon/MeetingFlow`. Production
deployments run for changes under `web/**` pushed to `main`, excluding
`web/docs/**` and `web/*.md`:

| Setting | Value |
| --- | --- |
| Root directory | `web` |
| Build command | `npm run cf:build` |
| Deploy command | `npx opennextjs-cloudflare deploy --env ""` |
| Node version | `24.19.0` |
| Build cache | Enabled |
| Git LFS checkout | `GIT_LFS_SKIP_SMUDGE=1` |

The production build variables include `NEXT_PUBLIC_SUPABASE_URL`,
`NEXT_PUBLIC_SUPABASE_ANON_KEY`, `NEXT_PUBLIC_SITE_URL`,
`NEXT_PUBLIC_SENTRY_DSN`, `SENTRY_ORG`, `SENTRY_PROJECT` and `NODE_VERSION`.
Keep private keys and `.env` files out of Git. These public Supabase credentials
operate under the existing database access policies; no service-role key is used.
The web build skips Git LFS downloads: the tracked speech model and native
static library belong to the desktop app and are not needed by the website.
Automatic builds for preview branches are disabled. Use the explicit staging
deployment command when verifying a proposed release.

To inspect the actual server upload without deploying:

```sh
npx wrangler deploy --env "" --dry-run --outdir /tmp/meeting-flow-worker
```

Worker upload size includes Next.js server code, middleware, monitoring, and OG
image generation. It is separate from the browser chunks and static assets.
After changes, verify password login, session persistence, user and admin pages,
admin server actions, permissions, billing API responses, and account deletion
using disposable accounts before promoting a build. Never charge a card or
change real customers' plans for deployment verification.
