# Scheduled plan changes and cancellation labels — 2026-10-16

## Behavior

- Lower allowances, lower prices within the same billing interval, and annual-to-monthly switches are confirmed on `/billing/change` and scheduled with Stripe Subscription Schedules for the current paid period end. No subscription price, allowance, invoice, or refund changes at confirmation time.
- The Stripe schedule uses the existing paid price in phase 0 and the selected catalogue price in phase 1, even when their products differ. The schedule releases after one target billing period and that subscription continues on the selected price.
- Existing discount IDs, payment/tax settings and discount expiry are retained. Coupons are not reapplied to restart their discount period.
- A pending change can be undone. Cancellation of renewal removes an application-owned schedule first, then sets `cancel_at_period_end`. Foreign schedules are protected.
- All clients' existing `create-checkout` calls route deferred changes to the authenticated confirmation page. Native links identify the expected account, preventing a different signed-in browser account from confirming them. Prices, ownership and the reviewed Stripe state are rechecked before mutations. Duplicate requests use Stripe idempotency keys.
- Immediate upgrades use a Stripe confirmation deep link restricted to the selected target price. General billing portals manage cards and invoices without exposing immediate downgrade switching. Cancellation remains a separate action.
- Windows uses `Renew subscription` once renewal is canceled, displays `Ends <date>`, updates bindings when subscription state changes and hides cancellation for ineligible/free accounts.
- Admin Plans includes an authenticated admin-only Stripe billing-settings synchronization action. It prepares the product-specific upgrade configurations and disables unrestricted switching in obsolete Meeting Flow configurations. The shared account default is not changed.

## Verification

- 46 web tests passed, including shared billing IP budgets and private/no-store treatment for billing confirmation.
- 18 Deno billing tests passed: catalogue, portal isolation, exact selected upgrade, deferred checkout routing, ownership, expected-account binding, stale confirmation rejection, schedule creation, duplicate confirmation, undo, cancellation and promo regressions.
- 6 existing admin action tests passed. ESLint, TypeScript and Next/OpenNext production builds passed.
- Actual Stripe **test-mode** calls accepted a cross-product schedule. The paid price remained unchanged before renewal. Advancing a Stripe Test Clock switched to the lower price at renewal and left the subscription active.
- Actual Stripe test-mode calls accepted the selected-price upgrade confirmation. Releasing a schedule preserved the current price; subsequent cancellation set `cancel_at_period_end=true` while access remained active. A discounted subscription retained the original `di_` discount ID in both phases without restarting its coupon.
- Browser interaction with the actual React confirmation component in an isolated local fixture verified schedule success, stale-state error/recovery and cancellation success with a pending change. These fixtures made no live purchases or cancellations.
- Live authenticated admin settings synchronization succeeded. Read-back confirmed eight Meeting Flow configurations: one manage, one cancellation and six selected-price upgrades. The obsolete unrestricted Meeting Flow configuration has subscription updates disabled. The shared default is unchanged.
- The live confirmation page rendered the correct no-subscription message for the signed-in Free account. Anonymous requests redirect to sign-in, retain their return path and are `private, no-store`.
- Live `user_subscriptions` row hash before/after: `b2999d11ab3cf7691a72e272f36df420`. All subscription rows and the Premium 5,500-credit allowance were preserved. Published monthly/yearly amounts and price IDs were not changed.
- Test Clock/customer/subscription fixtures were disposed of and their test products/prices archived. No live subscription or payment was created, canceled, or migrated.

## Release evidence and limits

- Web Worker version: 44a24dc5-1674-43cb-8621-85827dce7ff2
- Supabase `change-subscription`, `create-checkout`, `create-portal`, and `admin-billing` deployed to project `rapewbvtyyscdjrmpqxc`.
- Windows XAML parses. The configured Windows SSH host timed out and this Mac has no .NET SDK; Windows compilation/runtime and a native binary release are not claimed. The label fix is source only until the next Windows app release.
- No actual user's live cancellation was executed. Provider lifecycle evidence is Stripe test mode; live evidence is configuration, authenticated page rendering and preserved account state.
- Graphify AST update completed; it reported existing extraction limitations for Cargo.toml and several unrelated Swift/generated header files.
