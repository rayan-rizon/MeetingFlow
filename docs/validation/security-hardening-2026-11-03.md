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
- Rebuilt the macOS static Rust archive from the updated lockfile. Swift glue regeneration now normalizes trailing whitespace and the final newline; regenerated API sources/headers match the checked-in copies exactly.
- CI installs npm dependencies with lifecycle scripts disabled and rejects high/critical audit findings.

## Local verification

- All 14 embedding boundary regressions failed before the fix and passed after it.
- Restoring each original SQL function independently made its regression fail; restoring the security migration passed the complete database suite.
- Concurrent capture test: 30 callers compete for five slots; exactly five reservations succeed. Also covers retry, refund, settlement and legacy completed rows.
- Shared embedding budget test: independent concurrent calls share one database budget; account/Free eligibility failures never reach a provider.
- 248 core Deno tests and 69 relay tests passed, including the previously inconclusive lifecycle suite.
- Both PostgreSQL suites passed, covering ledger races, credit expiry, purchase ownership, duplicate fulfillment, refunds and disputes.
- 74 web security tests and 18 Node security checks passed with Node 22. The system's npm wrapper initially used unsupported Node 18; those runner failures are not product results.
- Full `bash scripts/verify-stt.sh` passed: 716 Rust unit tests, 10 context probes, one benchmark, 1,704 Swift XCTest executions (56 skipped), six Swift Testing tests, 497 Windows portable policy/native-FFI tests and 12 Windows managed recovery tests.
- `make bundle` and strict deep codesign verification passed for the macOS debug bundle.
- Rebuilding from `shared/` with its minimum-OS configuration reproduced the checked-in static archive exactly: SHA-256 `3ceb6be44c4dc74ff1df5146b6ea065508b81c9076b1331f323b948ceb86dbf4`.
- Frozen `npm ci --ignore-scripts`, Next build, lint and OpenNext Cloudflare worker build passed.
- CodeScene reviews completed; the pre-commit safeguard passed after refactoring the new error parser and database test fixtures. The new Windows error model scores 10.
- Graphify AST update completed.

These results do not constitute physical Windows/macOS microphone or device acceptance, provider replays, or a released desktop binary. Native Windows CI and production rollout status are recorded below when completed.

An additional .NET-on-macOS check against the minimum-OS-configured dylib initially failed to load it with “mis-aligned LINKEDIT string pool” (63 loader-dependent failures, 432 passes). Rebuilding that test dylib from `shared/` with `CARGO_PROFILE_RELEASE_STRIP=none` made it load successfully; all 495 portable tests then passed. This is an observed local dynamic-artifact/toolchain limitation. The macOS app links the separately verified static archive; neither its archive nor the production build configuration was changed by this diagnostic.

## Dependency deferrals — review by 10 November 2026

The final npm audit reports 23 moderate package findings and zero high/critical findings. Remaining advisory roots include glob cancellation and minimatch amplification in build/lint dependencies. The app does not pass arbitrary public glob patterns to those tools. Fixing every root requires upstream dependency-major compatibility work; forced npm remediation was not applied. Recheck after upstream releases and before the next release.

OSV rechecked all 334 remaining Rust registry packages. Remaining matches are maintenance notices for anymap2, basic-toml, bincode, paste and proc-macro-error, plus atty's maintenance/alignment advisory in the generator dependency chain. The removed TLS/QUIC matches and fixed Tokio/anyhow matches are absent. These remaining advisories need generator/dependency migration review, not an assertion that the shipped app is remotely exploitable.

The NuGet vulnerability listing on this Mac did not produce a usable inventory: normal restore requires Windows targeting, and the no-restore command returned “Sequence contains no matching element.” Do not count that as a clean Windows dependency scan.

An independent OSV query of all 48 resolved NuGet packages and all 11 versioned Swift packages returned no advisory matches. This is advisory coverage, not proof that those packages contain no vulnerabilities.

## Rollout and final native verification

Applied `20261103130001_security_admission_capture_and_deletion.sql` to Meeting Flow and deployed AI proxy version 98 with JWT verification enabled. The final production recheck confirmed all 27 deployed files unchanged and matching the checkout; checksums of all four database function bodies match the migration, with service-only admission/reservation grants intact. Transactional live authentication checks rolled back without deleting an account. Unauthenticated AI calls return 401.

Cloudflare worker version `df399f01-8617-4225-8c4a-b5ad2bbec513` is deployed. The final live homepage check returned 200 with CSP, HSTS and frame protection. Deletion returned 401 without a session and 403 for a foreign origin.

Final CI [41624120289](https://github.com/rayan-rizon/MeetingFlow/actions/runs/41624120289) **passed every job**, testing source commit `5b0049df46289b3f057c8c9ed5f4410004a08f02`:

| Check | Final result |
| --- | --- |
| macOS | 1,709 XCTest executions, 56 skipped, zero failures; six Swift Testing cases passed |
| Windows native recovery | 12 passed |
| Windows policy / actual x64 FFI | 497 passed |
| Full Windows app logic | 820 passed, one skipped, zero failures (821 total) |
| WinUI x64 Release | Build passed |
| Generated Swift and C# bindings | Consistency checks passed |
| Web / Edge and PostgreSQL / Linux Rust | All jobs passed |

Earlier CI failures were investigated and retained in the evidence folder. Corrections cover LF/CRLF source parsing, event-based checks instead of fixed scheduler sleeps, display-constrained window assertions, explicit overload types and internal-enum theory signatures. The response-budget test now verifies the existing 320 text + 200 diagram allowance. The seven WinUI class-registration failures were resolved by explicit Windows App SDK initialization in an xUnit fixture after discovery; automatic module initialization had stalled discovery and was aborted by its watchdog. This uses the [documented bootstrap API](https://learn.microsoft.com/en-us/windows/apps/windows-app-sdk/use-windows-app-sdk-run-time), and no affected test was skipped or weakened.

The existing binding script's direct-clone rewrite bypassed the generated disposal/call-counter guard. A new actual-FFI disposal test timed out under a ten-second watchdog with that rewrite, then passed alongside the ownership-transfer case after removing it. Final checked-in C# bindings retain the original pinned generator's guarded lowering behavior. No intermediate binding build was released. The heartbeat and candidate-final regressions also failed under deliberate production mutations and passed after the exact original production code was restored. No production audio/window/transcript change remains from those diagnostics.

One local repetition failed two unchanged preview echo-processing tests; later complete local and native Windows runs passed. AEC3/neural AEC remain off by default. The final complete local STT gate is `out/stt-validation/20261103T103704Z`.

The deployment protects both desktop clients and direct API callers. Native deletion copy requires updated desktop binaries. **No desktop release was published or branch merged.** Verification covers macOS arm64 and Windows x64 builds; Windows arm64 CI is main-only and was not run on this branch. Physical microphone/device acceptance, live provider replays and real Stripe charges/refunds were not performed.

Companion HTTP transport remains unchanged at the user's request. Compromised-password screening remains unavailable on the current Supabase Free plan. Dependency deferrals above remain open. These results verify the implemented fixes and tested contracts; they do not establish universal application correctness.

Evidence: `/Users/rayanrizon/Documents/Codex/2026-11-03/meeting-flow-security-implementation/`, including final CI logs, job metadata, production-source snapshots, database checks, red/green regressions and `verification.json`.
