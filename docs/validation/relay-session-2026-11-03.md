# Relay session extraction and final crosscheck — 3 November 2026

Implemented final-review recommendation 3. The same relay implementation serves
macOS and Windows; the desktop wire protocol remains unchanged. Recommendations
1, 2 and 4 are included in the same commit and documented in
[the earlier follow-up record](final-review-followups-2026-11-03.md).

## Result

`RelaySession.run` owns provider preconnect during lease admission, upgrade,
ordered audio, startup buffering, early-frame replay, readiness, renewal/drain
and terminal retirement. `relay-provider.ts` retains distinct Deepgram Flux,
Nova, Soniox and AssemblyAI protocol behavior. Authentication, model/language
selection, admission responses and SQL accounting retain their existing owners.
See [the contract](../qa/relay-session-contract.md).

The entrypoint shrank from 653 to 254 lines. Lifecycle tests now import the
production module directly: source rewriting, global replacement and temporary
test modules are removed. Existing eight provider cases remain, plus fifteen
session cases and five actual localhost WebSocket cases.

## Failure sensitivity

The new tests initially could not compile because the module was absent. After
extraction they exposed three concrete cases, each fixed before final checks:

- A throwing socket send could escape its callback without retiring the session.
- Buffered Soniox PCM could flush before configuration in an adapter's open order.
  Initialization is now idempotent and precedes flushing, while preconnect still
  configures Soniox during admission.
- Awaiting stalled health telemetry could retain the retired worker indefinitely.
  Diagnostic observations now have a five-second retirement deadline; actual
  lease settlement is still awaited and starts immediately.

Three deliberate mutations failed behavioral assertions: bypass settlement,
accept new audio during Soniox drain, and bypass serialized Blob/frame handling.
All were restored byte-for-byte. An initial settlement mutation was a type error
and was not counted; its corrected behavioral mutation failed the expected
settlement assertion. The final tests run the restored implementation.

## Final verification

| Check | Result |
| --- | --- |
| Full edge/security/relay/shared Deno suites | 315 passed, zero failed |
| Direct session/provider lifecycle cases within that run | 23 passed |
| Actual localhost Deno WebSockets, five engine adapters | 5 passed |
| Full portable desktop gate | Exit 0, run `20261103T154923Z` |
| Rust library / context probes / benchmark | 716 / 10 / 1 passed |
| Swift XCTest | 1,723 executions, 56 skipped, zero failures |
| Swift Testing | 6 passed |
| Windows portable policy / managed recovery | 518 / 12 passed |
| Native/companion/single-source Node contracts | 10 passed |
| macOS bundle and strict deep signature | Passed |
| Relay entrypoint, session, provider adapter and new tests: CodeScene | 10/10 |
| CodeScene modified/staged safeguard | Passed |
| Whitespace / graphify AST update | Passed / completed |

Commands:

```sh
deno test --node-modules-dir=none --allow-env \
  --allow-read=supabase/functions/flux-relay,shared/crates/core/src/billing_catalogue.json,/tmp,"${TMPDIR:-/tmp}" \
  --allow-write=/tmp,"${TMPDIR:-/tmp}" \
  --import-map=Tests/security/deno.import-map.json \
  Tests/security/edge-boundaries.test.ts Tests/security/lifecycle-email-edge.test.ts \
  supabase/functions/ai-proxy supabase/functions/flux-relay supabase/functions/_shared
deno test --node-modules-dir=none --allow-net=127.0.0.1 Tests/security/relay-session-native.test.ts
deno check --node-modules-dir=none --import-map=Tests/security/deno.import-map.json supabase/functions/flux-relay/index.ts
deno lint supabase/functions/flux-relay/relay-provider.ts supabase/functions/flux-relay/relay-session.ts \
  supabase/functions/flux-relay/relay-session.test.ts supabase/functions/flux-relay/session-fixture.ts \
  supabase/functions/flux-relay/lifecycle.test.ts Tests/security/relay-session-native.test.ts
deno lint --rules-exclude=no-import-prefix,no-unversioned-import supabase/functions/flux-relay/index.ts
bash scripts/verify-stt.sh
make bundle
codesign --verify --deep --strict --verbose=1 .build/MeetingFlow.app
```

The native socket test is added to the existing manual CI workflow. It starts
actual Deno client/server WebSockets with synthetic provider responses and a
recording RPC adapter around the actual MeteredLease. It verifies PCM ordering,
readiness, one final delivery and settlement through production modules without
commercial provider requests.

## Parity and limits

Shared answer lifecycle, finalization and recovery fixtures exercise the actual
Swift/C# modules. Focused rewrites on both desktops now attach their target
evidence. Windows's unused paid queue is removed; its existing manual and normal
delivery-producing reconnect paths remain. The shared relay extraction requires
no macOS/Windows protocol or native-binding change.

This is contract/portable parity evidence, not full desktop/device equivalence.
Native Windows UI/device acceptance remains unperformed. The managed diagnostic
compile on Mac still fails with 798 generated/missing UI errors, with none in the
changed AI files, as recorded in the follow-up document. No real cloud-provider
ASR, physical audio/device replay or cloud rollout was performed for this change.

Repository-import-map typechecking passes. A separate real remote SDK check was
bounded to 40 seconds and timed out fetching esm.sh; it is not counted as passing.
Unrestricted lint on the entrypoint reports its three pre-existing inline and
unversioned import findings; only those two import-style rules are excluded in
the entrypoint command above. The six other changed TypeScript files pass all
lint rules. Existing Swift/Rust/xUnit warnings and reported skips remain visible.
Graphify's nine partial AST extractions and empty Cargo.toml remain parser limits.

## Cleanup and commit scope

Task-only mutation scripts/logs, stale dynamic relay test files from the old
fixture, temporary architecture HTML and task-owned ignored STT evidence are
removed after recording their commands/results here. Production modules, tests,
contracts and validation records are intentional source artifacts. Build caches,
the signed app, native libraries/models and the knowledge graph remain useful
artifacts. Cleanup does not use a broad `git clean` or delete unrelated files.

The local main commit includes only the authorized follow-ups and relay work.
It does not deploy the relay or publish a Windows release.
