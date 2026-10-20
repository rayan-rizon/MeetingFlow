# Admin purchase badge verification — 20 October 2026

Passed using the local frontend at http://localhost:3000 and the live Meeting Flow database. The database migration is applied; frontend changes have not been deployed.

## Migration and performance

Live migration version/name matches `20261020132703_admin_purchase_notification_index.sql`. The `confirmed_purchases_recorded_at` index is valid.

The actual bounded SELECT was tested with EXPLAIN ANALYZE as an authenticated staff member. PostgreSQL used an Index Only Scan on the new index under the 100-row limit. Execution took 9.536 ms with two demo records. This is a small-data observation, not a load benchmark.

## Rendered verification

Playwright Chromium was used because the Browser plugin is unavailable. Viewports: 1440 × 1000 and 390 × 844.

A temporary demo admin and two clearly marked confirmed-purchase records were created: one subscription and one credit pack. Direct inserts did not invoke Stripe, grant paid entitlements, or enqueue purchase conversion events.

| Check | Result |
| --- | --- |
| Correct URL/title, meaningful page content | Pass |
| Framework error overlay | None observed |
| Browser runtime errors | None observed |
| Bell badge shows two unread payments | Pass |
| Expanded/collapsed desktop sidebar and mobile drawer | Pass |
| Billing page shows both demo products | Pass |
| Badge clears after Billing loads | Pass |
| Support can read demo payments | Pass, transactional RLS test |
| Non-staff cannot read payments | Pass, transactional RLS test |

Screenshots use the actual Next.js application and real authenticated database access, without mocked responses. They are stored outside the repository:

`/Users/rayanrizon/.codex/visualizations/2026/10/20/01a15952-e048-7e41-98ec-e8d44d3896e1/`

- `admin-purchase-badge-desktop.png`
- `admin-purchase-badge-collapsed.png`
- `admin-purchase-badge-mobile.png`
- `admin-purchase-badge-read.png`

## Other checks

Targeted ESLint, TypeScript `--noEmit`, and diff whitespace checks passed. A separate mocked browser harness passed: bounded 100-row results, focus deduplication, no overlapping requests, hidden-tab suppression, pending read-cursor changes, later payments remaining unread, error retention, monotonic acknowledgment, and cross-tab synchronization.

Security advisors were inspected. Existing schema discoverability notices do not replace row-access checks; staff RLS was independently verified above. This migration changes only an index. Advisor guidance: https://supabase.com/docs/guides/database/database-linter?lint=0027_pg_graphql_authenticated_table_exposed

## Cleanup and limits

Both demo purchases and the temporary account were removed. Follow-up SQL confirmed zero matching demo purchase records, auth users, staff roles, and auth sessions. The index remains valid.

No real card transaction or Stripe webhook was exercised. This verifies the payment ledger-to-badge flow. The frontend remains local, and read status is per admin per browser.
