# Security hardening — 3 November 2026

## Recheck and scope

Rechecked the audit against the current checkout, live AI proxy and live SQL definitions. The four application findings remained reproducible. The production website now returns CSP, resolving that earlier deployment observation. The user explicitly requested keeping the existing companion transport unchanged. Supabase's dashboard states that compromised-password screening is available only on Pro and above; the organization is on Free. No plan upgrade was made.

## Changes

- Both embedding input types now pass the shared database admission function before provider work: verified account, suspension, remaining allowance, Free mailbox/device rules and shared request budget. Queries remain free. Document credits retain their atomic reservation/dispatch/settlement lifecycle. Embeddings do not consume saved-profile slots.
- Vision credit reservations now atomically claim the monthly capture slot. Active reservations and completed logs both count, including legacy logs without an idempotency key. Retries reuse their slot and definitive refunds release it. The proxy returns a plan refusal when another concurrent request took the last slot.
- The directly callable deletion RPC enforces authentication within 15 minutes, independently of browser UI checks. Missing, stale, future, malformed and refresh-only claims fail closed. Existing admin and subscription guards remain. macOS, Windows and the web recognize the refusal and request another sign-in.
- Removed the unused Rust reqwest dependency and its TLS/QUIC dependency graph; updated Tokio to 1.53.3 and anyhow to 1.0.103. No FFI interface changed.
- Applied compatible npm security updates with install scripts disabled. Scoped the pinned node-minify glob dependency to 10.5.0 to remove its high command-injection advisory; updated brace-expansion within its existing major version.
- Corrected the relay test double to deliver a real CloseEvent to close callbacks. The earlier AssemblyAI lifecycle hang was caused by the mock invoking a callback without its required event, preventing cleanup. Production relay behavior was not changed.
- Moved the Windows account-deletion error model into a portable source file so the actual production implementation is tested without WinUI startup.

## Local verification

- All 14 embedding boundary regressions failed before the fix and passed after it.
- Restoring each original SQL function independently made its regression fail; restoring the security migration passed the complete database suite.
- Concurrent capture test: 30 callers compete for five slots; exactly five reservations succeed. Also covers retry, refund, settlement and legacy completed rows.
- Shared embedding budget test: independent concurrent calls share one database budget; account/Free eligibility failures never reach a provider.
- 248 core Deno tests and 69 relay tests passed, including the previously inconclusive lifecycle suite.
- Both PostgreSQL suites passed, covering ledger races, credit expiry, purchase ownership, duplicate fulfillment, refunds and disputes.
- 74 web security tests and 18 Node security checks passed with Node 22. The system's npm wrapper initially used unsupported Node 18; those runner failures are not product results.
- Full `bash scripts/verify-stt.sh` passed: 716 Rust unit tests, 10 context probes, one benchmark, 1,704 Swift XCTest executions (56 skipped), six Swift Testing tests, 493 Windows portable policy/native-FFI tests and 12 Windows managed recovery tests.
- `make bundle` and strict deep codesign verification passed for the macOS debug bundle.
- Frozen `npm ci --ignore-scripts`, Next build, lint and OpenNext Cloudflare worker build passed.
- CodeScene reviews completed; the pre-commit safeguard passed after refactoring the new error parser and database test fixtures. The new Windows error model scores 10.
- Graphify AST update completed.

These results do not constitute physical Windows/macOS microphone or device acceptance, provider replays, or a released desktop binary. Native Windows CI and production rollout status are recorded below when completed.

## Dependency deferrals — review by 10 November 2026

The final npm audit reports 23 moderate package findings and zero high/critical findings. Remaining advisory roots include glob cancellation and minimatch amplification in build/lint dependencies. The app does not pass arbitrary public glob patterns to those tools. Fixing every root requires upstream dependency-major compatibility work; forced npm remediation was not applied. Recheck after upstream releases and before the next release.

OSV rechecked all 334 remaining Rust registry packages. Remaining matches are maintenance notices for anymap2, basic-toml, bincode, paste and proc-macro-error, plus atty's maintenance/alignment advisory in the generator dependency chain. The removed TLS/QUIC matches and fixed Tokio/anyhow matches are absent. These remaining advisories need generator/dependency migration review, not an assertion that the shipped app is remotely exploitable.

The NuGet vulnerability listing on this Mac did not produce a usable inventory: normal restore requires Windows targeting, and the no-restore command returned “Sequence contains no matching element.” Do not count that as a clean Windows dependency scan.

## Rollout and native Windows verification

Pending at initial report creation. The database dry run identifies only `20261103130001_security_admission_capture_and_deletion.sql`. Backend admission protects both desktop clients and direct API callers; native deletion copy requires the updated desktop binaries.
