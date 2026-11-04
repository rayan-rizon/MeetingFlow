# Metered request implementation and verification — 3 November 2026

## Scope

Implemented architecture-review candidate 3, metered request orchestration, in
`supabase/functions/ai-proxy/metered-request.ts`. All paid proxy branches now use
the module described in the [contract](../qa/metered-request-contract.md).
Transport formatting, admission policy, ledger RPCs and relay leases retain their
existing owners. No migration, production operation, deployment, commit or push
was performed.

Also completed the scoped answer-lifecycle dead-code cleanup: removed the unused
Windows `WordCount` helper and corrected stale refinement comments. The earlier
extraction removed the independent Windows validator/retry ladder, obsolete
macOS retry/refinement helpers and duplicate identity/evidence/retry state. This
is a cleanup of these changed paths, not a claim that the entire repository has
no dead code. In particular, the full Rust build still reports a pre-existing
unused preview-echo constructor.

## Fresh final results

All completed commands below exited 0 after restoring deliberate mutations.

| Check | Result |
| --- | --- |
| Deno edge/security/relay/shared suites | 300 passed, 0 failed |
| New metered-request cases within that run | 13 passed |
| Proxy typecheck with repository import map | Passed |
| Lint new module, its tests and screening helper | Passed, 3 files |
| Local PostgreSQL usage suite | Passed, including 30 settled + 30 refunded concurrent admission/hold requests without deadlock or leak |
| Local PostgreSQL billing suite | Passed |
| `bash scripts/verify-stt.sh` | Passed |
| Rust library/context probes/benchmark | 716 / 10 / 1 passed |
| Swift XCTest | 1,712 executions, 56 skipped, 0 failures |
| Swift Testing | 6 passed |
| Windows portable policy / actual Rust FFI | 505 passed |
| Windows portable recovery | 12 passed |
| `make bundle` | Passed; bundle inputs unchanged, existing package retained |
| Strict deep macOS signature verification | Passed |
| CodeScene review and score | New module and tests 10; screening helper 10; proxy index 9.38, stable against baseline |
| CodeScene pre-commit safeguard | `quality_gates: passed` |
| `git diff --check` | Passed |
| `graphify update .` | Completed; nine partial AST extractions and empty Cargo.toml result remain parser limitations |

Desktop gate evidence: `out/stt-validation/20261103T135721Z/` (ignored output).
Detailed local logs: `/tmp/metered-request-all-edge.log`,
`/tmp/metered-request-desktop-regression.log`, `/tmp/metered-request-db-usage.log`,
`/tmp/metered-request-db-billing.log`, `/tmp/metered-request-mutations.log`,
`/tmp/metered-request-macos-bundle.log` and `/tmp/metered-request-graphify.log`.

## Reproduce

```bash
deno test --node-modules-dir=none --allow-env \
  --allow-read=supabase/functions/flux-relay,shared/crates/core/src/billing_catalogue.json,/tmp,"${TMPDIR:-/tmp}" \
  --allow-write=/tmp,"${TMPDIR:-/tmp}" \
  --import-map=Tests/security/deno.import-map.json \
  Tests/security/edge-boundaries.test.ts Tests/security/lifecycle-email-edge.test.ts \
  supabase/functions/ai-proxy supabase/functions/flux-relay supabase/functions/_shared
deno check --node-modules-dir=none --import-map=Tests/security/deno.import-map.json supabase/functions/ai-proxy/index.ts
deno lint supabase/functions/ai-proxy/metered-request.ts supabase/functions/ai-proxy/metered-request.test.ts supabase/functions/ai-proxy/screen-and-reserve.ts
PGHOST=localhost PGPORT=5432 PSQL=/opt/homebrew/opt/postgresql@16/bin/psql python3 Tests/security/ai-usage-database.py
PGHOST=localhost PGPORT=5432 PSQL=/opt/homebrew/opt/postgresql@16/bin/psql python3 Tests/security/billing-database.py
bash scripts/verify-stt.sh
make bundle
codesign --verify --deep --strict --verbose=2 .build/MeetingFlow.app
git diff --check
graphify update .
```

The PostgreSQL scripts create and finally drop isolated local test databases.
They do not use production credentials or mutate a production database.

## Failure sensitivity and limitations

New tests first exposed missing terminal `unknown` on billed-usage lookup failure,
failure to abort on a throwing screening adapter, incorrect warmup model
accounting, and incorrectly forwarding a mapped provider refusal as a successful
operation result. Those failures were fixed before the final run. Three separate
deliberate mutations (bypassing dispatch, bypassing refund, disabling screen abort)
each failed assertions; all were restored before final verification.

An initial broad run lacked macOS TMPDIR read/write permission; the command above
includes it. The repository-import-map typecheck passes. A separate typecheck
resolving the remote Supabase SDK could not finish because esm.sh did not respond;
that attempt was terminated and is not counted as passing.

No real provider requests, provider replay, production load test or cloud rollout
was performed. The Swift suite's existing skips remain skips; physical macOS
audio acceptance was not run. Actual Windows policy/recovery modules run on this
Mac, but a complete WinUI build and Windows UI/device acceptance still require
Windows, as documented in the answer-lifecycle verification record. Passing
automated regressions does not establish universal absence of regressions.

Task cleanup after turn-finalization verification removed temporary `/tmp` logs
and task-owned ignored evidence directories. Paths above identify historical
runs; this record retains their commands and results.
