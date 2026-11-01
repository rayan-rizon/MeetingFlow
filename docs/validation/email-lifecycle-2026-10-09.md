# Transactional email audit and deployment — 2026-10-09

The billing backend previously had no email delivery code. Hosted Auth had Resend SMTP settings and default Supabase templates. Its stored SMTP password is masked by the Management API, so the old credential's validity cannot be established from that response. A new domain-restricted sending credential is now installed for both Auth SMTP and the lifecycle worker, and was verified through actual sends.

## Coverage

| Event | Source | Deduplication |
|---|---|---|
| Subscription purchase / renewal / other subscription payment | Verified `invoice.paid` Stripe handler | Invoice ID + paid |
| Failed subscription payment | Verified `invoice.payment_failed` handler; current status rechecked | Invoice ID + failed |
| Paid plan change / cancellation scheduled or reversed / ended / recovery / trial started | Atomic subscription row transition after monotonic Stripe event application | Subscription + applied event + kind |
| Credit-pack purchase (Checkout or desktop quick top-up) / refund or dispute reversal | Atomic purchase-row trigger | Purchase ID; reversal total |
| Low credits (10% of monthly allowance) / exhausted credits | Usage and pack-balance triggers; total includes pack credits | User + allowance period + threshold |
| Renewal / trial / cancellation reminder, three days ahead | Scheduled worker | Subscription + period end + reminder kind |
| Failed payment grace period ended | Scheduled worker; matches existing seven-day entitlement policy | Subscription + period |
| Signup confirmation, recovery, email change, invite, magic link, reauthentication | Hosted Auth SMTP with saved branded templates | Supabase Auth |
| Password changed and email changed security notice | Hosted Auth security notifications enabled | Supabase Auth |

No historical purchase receipts are backfilled. Invoice snapshots older than three days do not generate receipts. Credit warnings are checked again before delivery, so refunded reservations, a new credit pack, or a reset allowance can suppress a stale warning. A low warning is suppressed when exhaustion has already occurred. Upcoming reminders and payment warnings are also checked against current state before first send.

## Architecture and access

`lifecycle_email_outbox` is durable and service-only. Database triggers enqueue in the same billing transaction; they never call an email provider. Invoice emails are separately deduplicated because invoice delivery can occur after its subscription event was already applied. Stripe failures to persist an invoice notice return 500 for webhook retry. Foreign Stripe product prices cannot enqueue subscription emails.

`lifecycle-email-worker` runs every minute through pg_cron + pg_net, authenticated with a dedicated Vault-backed secret. The worker claims at most ten rows with `FOR UPDATE SKIP LOCKED`, leases them for five minutes, and stores the exact provider payload before sending. Resend receives a stable idempotency key per queue row. Transient failures back off; permanent failures remain visible as failed. Uncertain sends stop after 23 hours, before the provider's 24-hour idempotency window expires; inspect Resend before replaying these jobs. No exactly-once guarantee is claimed across provider/database outages beyond that window.

The signed Svix webhook tracks acceptance, delivery, delay, bounce, complaint, failure, and suppression. Bounce/complaint/suppression only suppress recipients of matching Meeting Flow outbox messages, since the Resend account is shared. Webhooks arriving before the send response are reconciled after the provider ID is stored. Client roles cannot read or enqueue notifications. The worker never logs API keys, recipient addresses, or raw provider errors.

SPF and DKIM records are verified. DMARC is `p=reject; sp=reject; adkim=s; aspf=s`. Sending is enabled for `meetingflowapp.com`. Open/click tracking was disabled on that domain so authentication and billing links remain direct. Sender: `notifications@meetingflowapp.com`; Auth sender and reply-to: `support@meetingflowapp.com`.

## Auth recovery

The `/auth/confirm` route verifies a one-time recovery token and sets the web session cookie before redirecting to `/reset-password`. The branded recovery template uses this route, so desktop recovery requests and links opened on another browser do not require the originating browser's PKCE verifier. The route accepts only recovery tokens, rejects replays, and returns no-store/no-referrer headers. Existing callback URLs are preserved, callback query variants are allowlisted, and the profile reset button now uses the regular callback route.

`scripts/configure-auth-emails.py` reapplies the committed hosted templates and redirect settings. It uses an existing Supabase CLI keychain token or `SUPABASE_ACCESS_TOKEN`; a protected `--secrets-file` can set a replacement SMTP key. Credentials are never committed. SMTP passwords returned by the Management API are masked; validate them with a real SMTP or Auth send.

## Deployment and verification

- Two migrations applied to the linked Meeting Flow project.
- `stripe-webhook`, `lifecycle-email-worker`, and `resend-webhook` deployed.
- Cron verified active; recent cron executions succeeded.
- Cloudflare web deployed: version `e23f63f8-b2c3-4e67-92b4-c9b30734ff8e`.
- Actual outbox notification sent to Resend's delivery simulator; Resend marked delivered and the signed callback set `delivery_status=email.delivered`.
- Actual signup confirmation and recovery emails sent through Supabase Auth and marked delivered by Resend. Signup still requires email confirmation.
- Live recovery link set session cookies and redirected to the reset form; replay redirected to the expired-link sign-in state. A generic HTTP client was initially blocked by Cloudflare; a normal browser user agent passed.
- Anonymous worker request rejected with 401; invalid delivery signature rejected with 400.
- Disposable PostgreSQL tests passed: concurrent deduplication, client privilege denial, subscription transitions, reminders, total credits, exclusive claims, lease recovery, retry-window guard, delivery ordering and suppression.
- Six email unit/edge tests and twelve existing/extended security edge tests passed. Deno type checks, web TypeScript, focused ESLint, and OpenNext production build passed.
- Synthetic Auth accounts removed after verification. Tests used provider simulator addresses; no customer was charged.

## Operational limits and remaining verification

The shared Resend plan has 100 emails/day and 3,000/month. It serves both products. This limit applies to authentication plus lifecycle emails; upgrade capacity before traffic exceeds it. Failed jobs and provider health events require operational review, especially expired uncertain sends. The system does not automatically replay them and risk duplicates.

Stripe Dashboard verification was completed after the user signed in. The live Meeting Flow endpoint is Active and now subscribes to all 13 event types in the handler. `payment_intent.canceled` was missing and was added; the other 12 events were preserved. This week's dashboard showed 13 deliveries and zero failures. Endpoint API version remains `2025-08-27.basil`. The account's other webhook was left unchanged. Screenshot: `stripe-webhook-verified-2026-10-09.jpg`.

The templates were refined into a shared professional transactional layout: 600px maximum width, inbox preheader, consistent wordmark, concise heading, billing/credit summary rows, contextual call to action, support and privacy footer, Outlook conditional table/padding fallbacks, and explicit mobile/dark styles. Eight hosted Auth templates and all lifecycle email kinds share `email-layout.ts`. Sources are generated with `deno run --allow-write scripts/generate-email-templates.ts`. Templates and the deployed worker were updated; seven email tests passed. Browser checks at 375px found no horizontal overflow in light or dark mode. This is browser rendering verification; inbox-client rendering in Outlook, Apple Mail and Gmail has not been independently tested. No real customer was charged or refunded.

Graphify AST update completed. Its parser reported partial extraction warnings in existing Swift/C header files and a zero-node Cargo.toml; these are graph tooling limitations, not failed application builds.

## Inspection

```sql
select kind, status, count(*) from public.lifecycle_email_outbox group by kind, status;
select id, kind, status, attempts, last_error, delivery_status
from public.lifecycle_email_outbox where status='failed' or delivery_status in ('email.failed','email.bounced','email.complained');
select jobname, schedule, active from cron.job where jobname='meeting-flow-lifecycle-email-worker';
```

A `sent` row means Resend accepted the request. `delivery_status=email.delivered` means the receiving mail server accepted it; neither proves the person read it.

## Dark template revision

Replaced the light cards with a charcoal layout, softer orange buttons, the current Meeting Flow app icon, and contextual check, card, wallet, clock, shield, mail, and key icons. Icons are generated as high-resolution PNGs from committed vector sources and hosted in the public Supabase email-assets bucket; no recipient identifiers are included in asset URLs. Text, actions, and summaries remain usable when images are blocked.

Regenerated and applied all eight hosted Auth templates and deployed the lifecycle email worker using the shared layout. Desktop and 375px browser previews show loaded icons and no horizontal overflow. Screenshots: docs/design/email-templates/dark-renewal.jpg, dark-mobile.jpg, and dark-gallery.jpg. This is browser validation, not a real Outlook/Gmail/Apple Mail rendering test.

## Final brand-led React Email revision

Supersedes the initial light and orange-button dark designs. Applied React Email, better-layout, better-typography, better-colors, better-ui and email accessibility guidance. The shared source now lives in emails/transactional.mjs with role colors in emails/tokens.mjs; its reproducible build produces email-shell.generated.ts for the Edge renderer. Uses the supported unified react-email package (6.11.1), inline pixel styles, a table layout, a compact neutral icon/category line, charcoal surfaces, the small orange brand mark, an off-white primary action and simplified billing rows. React dependencies stay in the email build workspace, outside the deployed Edge worker.

All eight hosted Auth templates were applied and verified; the lifecycle worker was deployed with the compiled shell. Five template/security rendering tests passed. Browser checks verified loaded icons, hidden preheader, readable OTP layout and 320px reflow without horizontal scrolling. Primary action height is 44.8px. Measured foreground/background contrast: heading 15.61:1, body 9.98:1, secondary 6.63:1, footer 7.11:1, button 15.61:1. Screenshots: brand-led-renewal.png, brand-led-mobile.png and brand-led-gallery.png under docs/design/email-templates/. Real email client rendering remains unverified.

## Centered branding and live catalog delivery

Centered the logo/wordmark as one table group, centered the primary action with a 48px tap target, and aligned the support footer with the centered legal footer. Desktop and 320px previews verified loaded icons, centered action and no horizontal overflow. Updated hosted Auth templates and redeployed the worker.

All 18 lifecycle templates were rendered and sent through the production outbox worker to a disposable Resend delivery-simulator recipient; all 18 reached email.delivered with no errors. The per-template results file was removed after the run; see git history. For this transport test, exact rendered payloads were persisted without fabricating paid subscriptions or balances; it therefore proves template/worker/provider/webhook delivery, not 18 real billing transitions. The local disposable database suite passed trigger, deduplication, credits, lease recovery and suppression tests; all 8 Edge/rendering tests passed. All eight hosted Auth templates retain their expected Go tokens, one heading and valid action URLs, and match the configured templates. Hosted password recovery accepted an SMTP send. The every-minute production cron remains active. The simulator account was removed after delivery. Real mailbox placement and all Auth user journeys were not retested end-to-end in this iteration.
