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

## Rollout and native Windows verification

Applied `20261103130001_security_admission_capture_and_deletion.sql` to Meeting Flow. AI proxy version 98 retains JWT verification; every deployed source file matches the implementation. Live database function bodies and grants match the migration. Transactional live helper checks reject stale/future/refresh-only authentication and accept a recent password sign-in; the transaction rolled back and no account was deleted.

Deployed Cloudflare worker version `df399f01-8617-4225-8c4a-b5ad2bbec513`. Live homepage returns 200 with CSP/HSTS/frame protection; deletion returns 401 without a session and 403 for a foreign origin.

The first remote macOS CI run exposed two older test assumptions, independently of the security changes: fixed heartbeat frequency under runner load, and a preferred window height exceeding the runner's virtual screen. The heartbeat now uses a cross-queue handshake and was proven to fail when hardware startup is deliberately moved onto the main actor, then pass after restoring production code. Window tests preserve native minimum constraints and verify zoom containment while requiring the preferred size only when the display can fit it. No production audio/window implementation was changed.

The final macOS CI rerun passed: 1,709 XCTest executions, 56 skipped, zero failures, six Swift Testing cases, and the regenerated Swift binding consistency check.

The first native Windows run built the core and passed all 12 recovery tests. It then exposed two source-parity expressions that rejected CRLF and an embedding deadline test tied to runner wall-clock speed. The parity tests now explicitly exercise LF and CRLF; the deadline/cancellation tests verify completion while the shared provider request remains pending. Both checks were proven to fail with the original assumptions or with deadline/cancellation deliberately bypassed, and pass after restoration. The full portable suite now has 495 passing cases. Remaining native checks also run for diagnostics after earlier test failures, without changing the job's failed outcome; completed Rust dependencies are cached on failure.

One local repetition also failed two unchanged preview echo-processing tests; a subsequent full 495-case run passed without production echo changes. AEC3/neural AEC remain off by default. Physical-device and loaded preview acceptance remain separate from the security verification.

Native CI [41612864996](https://github.com/rayan-rizon/MeetingFlow/actions/runs/41612864996), testing source commit `6f4e462166b20fd82bae4a86979d3b0f1422a5ce`, passed macOS, web, Edge/Postgres and Linux Rust. Windows built the x64 core and passed 12 recovery and 495 portable cases, then exposed a missing `Microsoft.UI.Xaml.Automation.Peers` import in the shortcuts view. That compile error prevented the full app test assembly and WinUI build. Its generated-binding check also exposed a mismatch between the checked-in C# files and a script rewrite. Added the namespace import. An initial regeneration applied that script's direct-clone rewrite; further ownership review showed it bypassed the generated disposal/call-counter guard. A new actual-FFI disposal test timed out and was aborted by its 10-second watchdog with that rewrite; after removing it, both ownership-transfer and disposed-object tests passed. The final C# files preserve the original pinned generator's guarded lowering behavior. No intermediate binding build was released. The script now preserves that behavior as well. A fresh full regression gate and native rerun cover this correction.

Backend admission protects both desktop clients and direct API callers; native deletion copy requires the updated desktop binaries. No desktop release was published.

Native CI [41618053466](https://github.com/rayan-rizon/MeetingFlow/actions/runs/41618053466) passed the Windows x64 Rust build, all 497 native policy/FFI cases, 12 recovery cases, the WinUI x64 Release build and the generated C# consistency check. The full app test project then exposed an existing CS0051 error: a public theory parameter used an internal generated enum. Its four cases now accept integer enum constants and cast inside the method, preserving each expected value. Compiling and running the exact theory block against the real core passed all four cases locally; the full Windows test project requires another native rerun. No production behavior changed for this correction.

The subsequent rerun exposed two further test-only overload ambiguities: a collection expression in an xUnit assertion, and a target-typed `ReferenceLibrary` constructor. They now use a direct scalar assertion and an explicit document list. Its macOS repeat also failed one 200-ms event-delivery assertion in `EchoOnlyTurnTests`; that test now awaits the real candidate-final event with a five-second watchdog and retains the exact transcript assertion. Deliberately removing the production cancellation guard made it fail; restoring the unchanged production source passed the full local STT gate (`out/stt-validation/20261103T103704Z`). These test harness corrections require a final native CI rerun; no production STT source change remains.

Run [41621011103](https://github.com/rayan-rizon/MeetingFlow/actions/runs/41621011103) passed macOS and reached 821 full Windows app test cases: 812 passed, eight failed, one skipped. Seven failures were `REGDB_E_CLASSNOTREG` in WinUI statics because CI explicitly disabled the Windows App SDK bootstrap. The test project now initializes the installed runtime and runs as win-x64, following [Microsoft's test-project guidance](https://learn.microsoft.com/en-us/windows/apps/develop/testing/). The eighth assertion incorrectly capped a design response at its text-only allowance; it now explicitly verifies the shared 520-token design budget and 320-token technical budget. Production budgets are unchanged. The WinUI x64 build and generated binding check passed in that run. The final runtime-enabled Windows rerun remains pending.

Automatic bootstrap then stalled discovery in run `41622492154`; the three-minute watchdog aborted that test host before cases ran. The final test harness instead explicitly calls the documented bootstrap API in an xUnit class fixture, after discovery, for the four classes that use WinUI statics. Generated module auto-initialization stays disabled in the test build only. Runtime errors remain test failures, with initialization progress logged; no affected test was skipped or weakened. A fresh native run must verify this fixture.
