# Billing catalogue verification — 16 October 2026

## Released

- Database: `synchronized_billing_catalogue` and the earlier authorized `signup_acquisition_channels` migrations applied.
- Cloudflare Worker: `meeting-flow-web`, version `b43081c2-bfd7-4f4d-bbcb-c8a9558fa50a`.
- Supabase: admin-billing v1, create-checkout v44, create-portal v33, stripe-webhook v42, sync-subscription v25.
- No subscription records changed. The before/after hash of all `user_subscriptions` rows stayed `b2999d11ab3cf7691a72e272f36df420`; Premium's allowance stayed 5,500 credits. These are explicitly user-owned testing accounts; their manual entitlements were retained.

## Live proof

The authenticated admin form published Pro at 1,500 cents monthly and 15,000 cents annually. Both live Stripe Price objects were active USD prices with exactly those amounts and month/year intervals. Public pricing carried the exact annual amount, and homepage Offer metadata changed to 15.00.

Pro was restored through the same atomic publication RPC to its original 1,499 / 14,999 cents and original live Stripe Price IDs. Its revision is now 2. The historical mapping retains both the original and verification prices. No Checkout Session, payment, or subscription change was made for this test.

## Behaviour

- Saving a tier prepares matching Stripe Prices before atomically publishing its exact monthly/annual amounts and allowances. A stale editor is rejected by catalogue revision.
- Existing subscriptions retain their contracted charge until an explicit plan switch. Old price IDs remain mapped for renewals and reconciliation.
- The portal configuration cache and Stripe idempotency key include the current catalogue fingerprint.
- Website pricing, billing, homepage comparison and homepage structured data read database amounts. Inactive tiers are not recreated from fallback copy.
- Updated web/macOS/Windows clients submit the amount they displayed. A stale quote is refused before a checkout is created. Checkout also verifies Stripe's amount, currency and interval against the catalogue.
- Promo codes apply to the first payment of a new subscription, including annual billing. They exclude existing subscriptions and credit packs. Unsupported use is rejected instead of silently opening an undiscounted portal.
- Coupon reuse checks the percentage and once-only duration. Stripe-hosted code entry is disabled because it bypasses application redemption reservations; codes are entered in Meeting Flow before checkout.
- Promo pre-validation checks the signed-in account, validity, available capacity and optional selected tier. Expiry dates in the admin form run through the selected UTC day's end.

## Local validation

- Web: 46 tests; ESLint; TypeScript; production Next/OpenNext build.
- Admin action suite: 6 tests, including dollar input to exact plan/pack cents.
- New real-handler tests: 7 checks for admin authorization, pre-publication Stripe success, stale editor rejection, monthly/annual promo attachment, rejected promo conditions, pack exclusion and stale quote rejection.
- Catalogue and checkout identity unit suites: 5 tests, plus subscription-period/event-ordering assertions.
- Existing edge billing/webhook boundaries: 12 tests.
- Disposable PostgreSQL: atomic publication, independent annual amounts, historical mappings, unchanged account records, stale-save rejection, permissions, legacy price-edit prevention and selected-plan/pending-capacity promo checks. Existing billing concurrency/idempotency suite also passed.
- macOS: Swift build and 4 SubscriptionPlanDisplayTests passed, including exact annual catalogue decoding and Codable round-trip.
- Windows: model/view/source changes and XML parsing checked. The configured SSH host timed out; no Windows compilation or runtime pass is claimed.

## Release boundaries

Native application source is updated, but new macOS/Windows distributable releases were not published. Already-installed older apps retain their old annual-display calculation until updated. A new real discounted payment was not made; checkout promo attachment and rejection were exercised against the actual handler with isolated provider/database fixtures.

The user subsequently requested commit, push, redeployment and verification. The release includes the earlier acquisition-badge changes from this chat. The pre-existing generated `web/next-env.d.ts` modification is excluded from the commit.

## Dollar-input follow-up

Monthly, annual and top-up price inputs now show US dollars (14.99, 149.99 and 4.99). The server converts validated decimal strings into integer cents without floating-point rounding; Stripe/database storage remains 1499, 14999 and 499. More than two decimal places, negative values, exponent notation and amounts outside the database integer range are rejected before mutation.
