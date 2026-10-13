# Meeting Flow measurement

GTM `GTM-PC2534CM` is the only public website tag manager. GA4 property `558745983`, measurement ID `G-L4SSHM8MDM`; Meta dataset `1638555397616853`. Zaraz has no configured tools and automatic injection is off.

## Website

New visitors start with Analytics and Marketing enabled while the compact cookie banner stays open. Customize exposes independent switches; Reject, Save and Close persist the choice. Saved rejections are respected and withdrawal reloads the page to unload optional SDKs. The banner can be reopened from the footer. Account/admin routes and URLs carrying private parameters are excluded. Google URLs and referrers are sanitized.

GA4 `app_download` and Meta `AppDownload` count clicks on shipped installer links, not completed installs. GA4 download is a key event with a platform dimension.

## Purchases

Only signed Stripe webhooks record live paid receipts. Subscriptions and renewals use invoice IDs; credit packs/top-ups use PaymentIntent IDs. Free, failed and test payments are excluded. Duplicate webhook deliveries create one receipt. Admin Billing shows the latest 100 gross payments before refunds, separately from estimated MRR. Existing purchases are not backfilled.

Optional purchase exports remain a separate, default-off account preference. Opted-in amounts, currency, product, transaction IDs and browser identifiers go directly from Supabase to GA4 Measurement Protocol and Meta Conversions API. No names, email, card data, audio or transcripts are included. Later opt-in does not export historical purchases. Consent is rechecked before delivery.

Provider credentials are Supabase server secrets. The private worker uses scheduler authentication, leases, retries, expiry and stable event IDs. Cron runs every five minutes. Apply migration `20261013140953_confirmed_purchase_tracking.sql` before deploying the web queries or functions. Function configuration disables platform JWT verification only because the Stripe signature and scheduler secret are verified inside their handlers.

## Verification

26 website tests, focused lint, TypeScript/production build and Deno purchase/provider assertions pass. Rollback-only SQL tests cover receipts, queue deduplication, consent timing and grants. Live tests show GA4 page/download HTTP 204 and Meta page/download HTTP 200, no optional requests after rejection, and no Zaraz requests. GA4 debug validation and Meta test-only Purchase were accepted. A genuine opted-in payment remains the production end-to-end proof. Signed-in purchase preference and admin UI behavior has not been exercised in the browser.

Final visual assets and banner views are in `docs/design/marketing/`. Temporary setup scripts, exports, screenshots and superseded drafts were removed.
