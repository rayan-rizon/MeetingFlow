# Cloudflare migration verification

Verified on 9 October 2026 against https://www.meetingflowapp.com.

## Deployment

- Worker: `meeting-flow-web`, account configured in `wrangler.jsonc`.
- Active version: `80ef2523-3821-4f7b-b48a-7caf671bcb06`, receiving 100% of Worker traffic after the 9 October cleanup build.
- Initial verification used `www.meetingflowapp.com/*` and `meetingflowapp.com/*` routes, with fail-open disabled. Both hostnames are now enabled Worker Custom Domains; the legacy routes have been removed.
- The Worker serves the entire Next.js app through OpenNext. Supabase remains the database/auth/Stripe-function backend. Native applications and the R2 download host are outside this migration.
- After the user removed the Vercel project, a live DNS inspection found both website CNAME records still targeting Vercel. With the user's explicit approval, each legacy CNAME was removed through Safari and replaced immediately with a Worker Custom Domain. The Cloudflare API confirms both domains enabled on `meeting-flow-web`, with managed certificate IDs. No Vercel DNS target is required for the website.
- The optional staging Worker, `meeting-flow-web-staging.rayan-rizon.workers.dev`, was removed after confirming it had no custom domains or routes; production's two domains were attached only to `meeting-flow-web`. The staging script had only its generated `ASSETS` binding. Cloudflare now lists only the production Worker script.
- Manual releases use `npm run cf:deploy` from `web/`. Cloudflare Workers Builds is connected to `rayan-rizon/MeetingFlow`, branch `main`, root `web`, build `npm run cf:build`, deploy `npx opennextjs-cloudflare deploy --env ""`, Node `24.19.0`, and watch path `web/**`. Production build variables are saved, build caching is enabled, and preview-branch builds are disabled. Git-triggered build `d7f6cb7d-82d6-4910-8b11-604b3ad43316` built and deployed commit `683ff14c5aa35611d164a68e18f7182273efe555` successfully. After removing staging configuration, build `87141b49-d2ff-4fc5-85a7-7fbb22362b48` completed successfully for commit `51c8fc2e9e3af21bac9befbc4a1e4811669572c6`; GitHub reports its Workers Builds check as successful, and Wrangler shows version `80ef2523-3821-4f7b-b48a-7caf671bcb06` at 100%. Both production Custom Domains remain enabled and `https://www.meetingflowapp.com` returned HTTP 200. The initial checkout failure was resolved after setting `GIT_LFS_SKIP_SMUDGE=1`; native speech-model/static-library LFS files are outside the web app. Documentation paths (`web/docs/**`, `web/*.md`) are excluded from build triggers.

## Bundle investigation

These are Worker upload sizes, separate from files downloaded by a browser:

| Measurement | Initial build | Deployed build |
| --- | ---: | ---: |
| Uncompressed upload | 18.97 MiB | 9.69 MiB |
| Gzip upload | 4.37 MiB | 2.94 MiB |

The automatic Git deployment reports 9,924.08 KiB uncompressed / 3,009.11 KiB gzip for the deployed version. Startup validation reports 53 ms.

The initial Worker JavaScript included about 12.63 MB of server code and 5.61 MB of separately bundled Node middleware. The current minified output includes about 7.91 MB of server code and 0.64 MB of Edge middleware. These figures reflect the combined SDK, middleware and minification changes, not an isolated middleware experiment.

The server source-map attribution before final Wrangler minification is approximately:

| Code group | Uncompressed contribution |
| --- | ---: |
| Next.js runtime and framework modules | 3.89 MiB |
| Sentry packages | 1.24 MiB |
| Application source | 0.72 MiB |
| Animation/effect libraries | 0.62 MiB |
| Supabase packages | 0.55 MiB |

These are estimates for the server function, not additive compressed-upload figures. The separate social-image renderer's WebAssembly modules and font also contribute about 1.50 MiB uncompressed. Source maps are excluded from the Worker upload size.

The homepage references 19 browser JavaScript files totaling 1,416,680 bytes uncompressed, or 447,488 bytes with calculated gzip compression (437 KiB). This excludes CSS, fonts, images, and any later lazy-loaded chunks; actual network compression may differ. Static assets are uploaded separately from Worker code. Native AI engines, speech models, installers and the rest of the monorepo are not in the web Worker.

The main causes are framework/server packaging, duplicated Node middleware, monitoring instrumentation, and OG rendering. The browser additionally loads GSAP, Framer Motion, and Sentry Replay. An uncomplicated product interface can still carry these dependencies.

Changes retain monitoring and the existing interface: upgrade Sentry to 10.76.2, correct its config API, use Edge session middleware, and enable final Worker minification. Cloudflare currently documents a [64 MiB uncompressed Worker limit with no compressed-size limit](https://developers.cloudflare.com/workers/platform/limits/#worker-size), so the old 3 MiB gzip assumption should not guide hosting decisions.

## Real-domain verification

Chrome automation ran against the deployed domain using disposable user and admin accounts. The final main-domain run recorded 38 checks with no browser console errors; an additional eight integration checks passed.

- All public pages: home, pricing, download, changelog, help, security, contact, privacy, terms, refunds and sign-in.
- Mobile homepage at 390 × 844: rendered without horizontal overflow; screenshots inspected.
- Password login, all five user-panel pages, profile save and reload persistence.
- All eight admin page variants: overview, users, individual user, plans, billing, promo codes, sessions and health. User search and a plan-override server action worked on the disposable user.
- Signed-out admin access redirects to sign-in. Ordinary users cannot enter the admin panel. Anonymous checkout, portal and deletion requests return 401; invalid authenticated checkout returns 400.
- Admin can grant and revoke the disposable user's support role. Support sees disabled write controls, and replaying an admin server-action request with support credentials returns the explicit permission denial.
- Monthly and annual Starter checkout sessions return 200 with Stripe checkout URLs; the billing portal returns 200 with a Stripe portal URL. No payment was submitted or card charged.
- An expired session refreshed to a new valid token through middleware. Sign-out removes access to protected pages.
- A generated recovery token was verified without sending an email; the reset-password UI updated the disposable account's password, and login with the new password succeeded.
- The account-deletion UI deleted that account and denied subsequent protected access. An authenticated Supabase admin lookup independently returned 404 afterward. The temporary administrator was removed separately.
- Google OAuth initiation uses the correct production callback and a PKCE challenge. Interactive Google consent and a real Google callback exchange were not executed.
- Public robots.txt allows crawling while protecting private paths; sitemap, manifest, social image and image loading return 200. The image endpoint serves original assets; a Cloudflare Images transformation binding is not configured. Legacy login paths preserve safe destinations; an external `next` destination is rejected. Unknown routes return 404.
- Apex requests preserve path/query in the 308 redirect to www. Public pages are indexable; workers.dev previews send noindex. Static JavaScript has immutable caching and nosniff headers.
- Cloudflare runtime logs confirmed real-domain requests reached the Worker; the sampled logs had no unhandled exceptions. The Sentry tunnel returned 200 for 21 observed requests. Sentry dashboard ingestion was not separately inspected.

Build, TypeScript checks within the Next.js build, and lint passed. Generated OpenNext/Wrangler directories are now excluded from source linting. The manual CI workflow builds the Cloudflare artifact as well as Next.js.

## Evidence boundaries and cleanup

This validates the web hosting migration and the exercised workflows. It does not validate completed payments, delivery of real signup/reset emails, interactive Google consent, native-app releases, or every backend business-rule mutation. No existing customers or production catalog entries were modified. Disposable auth accounts, local API-key files and session stores were removed. Unused Stripe checkout sessions were not paid and will expire normally.

The pre-existing `videos/` directory is outside this migration. The required graph refresh completed; its existing Swift/native-binding parser warnings are outside the web migration.

## Verification after Vercel project deletion

Fresh Chrome requests to the homepage, pricing, sign-in, robots.txt and sitemap returned 200 through Cloudflare. Anonymous dashboard and admin requests redirected to sign-in. Apex redirects preserved the path and query. After the approved cutover, the Cloudflare API confirms both Worker Custom Domains enabled with managed certificates, and no legacy Worker routes remain. Both website CNAME records targeting Vercel were removed. Fresh Chrome checks of the homepage, pricing, sign-in and protected admin redirect passed through the Custom Domains. Supabase Auth health and the active plan catalog both returned 200 using the public application credentials.
