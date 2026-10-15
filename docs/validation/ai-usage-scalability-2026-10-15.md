# Usage dashboard, billing recovery and AI admission verification

Date: 2026-10-15 (Asia/Dhaka). Scope: the three confirmed findings from the scalability audit.

## Changes

- `get_my_usage_dashboard` reads the signed-in account's history once and returns daily/request-type aggregates and the latest twelve rows in one statement/snapshot. The page keeps capability labels, historical route mapping, charts, billing-period cards and recent activity. It no longer downloads the entire thirty-day history in sequential 1,000-row pages. The database still scans the indexed window; this is not a daily-rollup storage system.
- `admit_ai_request` combines existing plan, verification, Free eligibility, vision/insights entitlement, priority token bucket and profile checks in one service-only RPC. Authentication precedes admission. Existing entitlement/rate functions remain authoritative. STT continues to bypass answer budgets/profile slots. Moderation and payload checks precede credit reservation and provider dispatch.
- `ai_usage_reservations` records each server-generated request ID, original billing period, hold, dispatch checkpoint, provider result and completion state. Completion checkpoints the result before attempting settlement in a savepoint. Failed settlement leaves a durable `ready` job. Settlement, funding adjustment, usage log and summary counters commit atomically and replay once.
- The minute scheduler uses bounded `SKIP LOCKED` batches. Undispatched holds older than fifteen minutes are refunded. Ambiguous dispatched work retains/logs the conservative hold as `unknown`; it never repeats provider generation. Exact usage cannot be reconstructed if a worker dies before persisting any provider result. `unknown` records remain available for operator investigation.
- Settlement honors an upgrade in the same billing period. After a period rollover it adjusts the original period, rather than charging/refunding the new month.
- Existing billing, checkout, streaming-lease and client RPCs remain available. This patch does not alter native capture or rendering code, subscription prices, model routes or payment integrations.

## Automated verification

- Deno production entry point type-check: passed with the credential-free import map. The unrestricted esm.sh dependency fetch timed out on this machine; no successful unrestricted local type-check is claimed. Supabase subsequently bundled/deployed the actual production imports successfully.
- Edge/provider/accounting regression command: **50 Deno tests passed**, zero failures. Additional modules contain top-level assertions that also completed successfully.
- Dashboard server rendering: **2 tests passed**, including 2,505 total requests represented by twelve recent rows, historical/current capability merging, and empty-state/allowance/pack rendering.
- Cloudflare edge-policy tests: **26 passed**.
- Disposable PostgreSQL 16 suites passed: new AI usage/recovery/dashboard suite, existing billing boundaries suite, and existing lifecycle-email suite.
- PostgreSQL coverage: concurrent reserve/dispatch/completion replay, concurrent distinct requests at allowance exhaustion, pack funding, measured overdraft, original-period settlement, mid-generation upgrade, settlement rollback/recovery, orphan refund, conservative unknown dispatch, owner isolation, service-only privileges, trial/payment grace/renewal silence, unlimited allowance, profile cap, background shedding, STT bypass, aggregate completeness and twelve-row response bound.
- Web lint, TypeScript and OpenNext/Cloudflare production build: passed with Node 22.
- Regressions are included in the existing manually dispatched CI workflow. Fixed a stale lifecycle test migration filename and an assertion-alias type annotation that blocked the broader test command.
- `git diff --check`: passed.
- Graphify AST update completed. It reported existing partial extraction warnings in unrelated Swift/generated-header files; graph output is navigation evidence, not runtime validation.

Reproduce the key tests:

```sh
deno check --import-map=Tests/security/deno.import-map.json supabase/functions/ai-proxy/index.ts
deno test --allow-env --allow-read=supabase/functions/flux-relay --import-map=Tests/security/deno.import-map.json Tests/security/edge-boundaries.test.ts Tests/security/lifecycle-email-edge.test.ts supabase/functions/ai-proxy supabase/functions/flux-relay supabase/functions/_shared
PGHOST=/tmp PGPORT=55439 python3 Tests/security/ai-usage-database.py
PGHOST=/tmp PGPORT=55439 python3 Tests/security/billing-database.py
PGHOST=/tmp PGPORT=55439 python3 Tests/security/lifecycle-email-database.py
node --test Tests/security/usage-dashboard-render.test.mjs
```

The PostgreSQL commands require a disposable local cluster; tests create/drop their own databases. `PSQL` can override the macOS default client path. The Node command resolves dependencies from `web/node_modules` and requires the project's supported Node runtime.

## Production verification

- Applied migrations `20261015020630_ai_usage_recovery_and_dashboard_aggregation` and `20261015020917_preserve_inflight_upgrade_entitlements`; local filenames match the remote ledger.
- Supabase `ai-proxy` version **69**, ACTIVE, JWT verification enabled. Downloaded deployed `index.ts`, `admission.ts`, `usage-accounting.ts` and shared Free eligibility helper match local source exactly.
- Cloudflare `meeting-flow-web` version **a914f919-a407-4f2b-b113-e600cb4533b9** deployed to both custom domains.
- Live database transaction assertions verified dashboard aggregates against direct counts, reservation, dispatch-once, settlement/log-once, explicit refund, stale undispatched recovery, and private mutation privileges. Every fixture transaction ended in ROLLBACK; no lasting customer balance, log, profile or email changes were made by these checks.
- Recovery cron is active every minute; a completed run reports `succeeded`.
- HTTP smoke checks: homepage 200, signed-out Usage dashboard 307 to sign-in with private-cache bypass, unauthenticated AI proxy 401.
- Advisors report the intentionally private ledger has RLS with no client policy; client grants are revoked. The authenticated dashboard RPC is SECURITY DEFINER with explicit `auth.uid()` ownership and bounded date window. These expected advisories are not claims of unrestricted data access. Existing unrelated advisor findings were not changed.

## Limits

No paid provider request, real payment or logged-in native meeting was executed. Dashboard rendering used fixture data and real components; a signed-in production browser walkthrough was not performed. The tests demonstrate covered contracts, not a guarantee that every possible feature is regression-free. No production stress test or throughput/p95 improvement benchmark was run. Checkpoint persistence still depends on database availability; unpersisted ambiguous results preserve the hold and require investigation. Monitor ready/unknown reservations and the scheduler as traffic grows.

## Rollback

Restore the pre-change AI proxy source from Git and deploy only `ai-proxy`; roll the web Worker back to its preceding version. Leave the additive schema/functions and recovery cron in place until every pending new-ledger request has reached a terminal state. Existing clients and lease RPCs still work. Do not drop the ledger or refund dispatched/unknown requests in bulk. Database migration-history repair or a broad db push is unnecessary.

No commit or push was performed as part of this request.
