# Relay session contract

Both desktop platforms use the same relay and observable wire protocol.
`RelaySession.run` owns preconnect, admission waiting, upgrade, audio ordering,
provider promotion, early-frame replay, renewal/drain and terminal retirement.
The handler retains authentication, language/model selection, refusal responses,
AssemblyAI token minting, lease admission and health persistence adapters.
`MeteredLease` and the existing SQL ledger retain accounting ownership.

## Ordering and retirement

- Preconnect overlaps lease admission. Refusal or a throwing admission adapter
  retires the socket. No audio is forwarded before a granted lease and upgrade.
- The audio budget starts at request arrival, including authentication/admission
  time. Existing 16,384-byte frame and 512 KiB buffering limits remain.
- ArrayBuffer and Blob frames remain in capture order, including across awaits.
  Only successfully forwarded PCM bytes enter the lease's audio duration.
- Early provider frames replay after relay readiness once. Nova's open socket
  is readiness proof; Flux Connected, Soniox's first valid response, and
  AssemblyAI Begin retain their distinct provider readiness rules.
- Soniox configuration precedes audio, including buffered startup frames, and
  is sent once. It still authenticates through connection protocols; permanent
  keys are never included in client-facing frames.
- Renewal remains 110 seconds. Soniox sends an empty end-of-stream frame and
  stops accepting audio while final words drain; finished or the 1.5-second
  drain deadline retires the session. Other providers retain ordinary renewal.
- Termination closes both peers safely, clears all session/drain timers, retires
  buffered work and completes the worker lifetime even if close events are lost.
  The hard lifecycle deadline remains 115 seconds.
- The lease's idempotent finalization is awaited. Health observations are retained
  for up to five seconds after retirement; stalled diagnostic I/O cannot retain
  the worker indefinitely or delay starting settlement.
- Client cancellation is not a provider outage. Failed admission/readiness is
  classified once; AssemblyAI's capacity backoff remains worker scoped.
- A throwing provider callback retires the session and lease rather than leaving
  an unhandled socket callback. Late converted audio cannot reach a retired peer.

## Verification

`lifecycle.test.ts` and `relay-session.test.ts` directly import the production
module and protocol adapters with deterministic sockets/clock and the actual
`MeteredLease` plus a recording RPC adapter. They do not rewrite production
source/imports, replace globals or create dynamic test modules.

`Tests/security/relay-session-native.test.ts` additionally runs actual Deno
WebSocket servers and clients on localhost for Flux, Nova, Soniox, AssemblyAI Pro
and AssemblyAI English. It verifies PCM, relay/provider readiness, final delivery,
and lease settlement through the production session and protocol adapters.
Synthetic upstream frames establish wire behavior, not commercial ASR accuracy.

```sh
deno test --node-modules-dir=none \
  supabase/functions/flux-relay/lifecycle.test.ts \
  supabase/functions/flux-relay/relay-session.test.ts
deno test --node-modules-dir=none --allow-net=127.0.0.1 \
  Tests/security/relay-session-native.test.ts
bash scripts/verify-stt.sh
```

The native socket check is also in CI. Cloud deployment, real provider billing,
live ASR, physical desktop devices and native Windows UI remain separate checks.
No desktop protocol, DSP threshold, database schema or pricing change is part of
this extraction. See the relay-session validation record for results and limits.

Runtime references checked during implementation:
[Supabase WebSockets](https://supabase.com/docs/guides/functions/websockets),
[background tasks](https://supabase.com/docs/guides/functions/background-tasks).
