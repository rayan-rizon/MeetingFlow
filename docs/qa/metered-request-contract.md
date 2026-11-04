# Metered request contract

`MeteredRequest` owns orchestration for the paid `ai-proxy` paths: streaming and
non-streaming answers, vision, decisions, batch STT, warmup and document embedding.
The handler supplies admission, transport, screening and telemetry adapters.
`MeteredCall` and the existing SQL ledger still own durable accounting transitions.
`MeteredLease` in the real-time relay is a separate existing protocol.
Query embedding remains free after admission and its existing local rate limit.

## Ordering and outcomes

- Interactive answers overlap their hold with admission. Refused or failed
  admission refunds a late grant. Background requests reserve after admission.
- Plan model selection precedes dispatch. A granted premium hold can cover a
  cheaper model; a refused premium hold is replaced with a cheaper reservation.
- Vision screens before reservation; non-streaming answers screen beside the
  reservation. Live answers may generate while screening, but release no output
  until screening passes. Known refusal avoids dispatch. A later refusal aborts
  generation, discards output and refunds the user.
- The durable dispatch checkpoint must succeed before any provider operation.
  One admitted request executes at most once.
- A definite provider rejection refunds the hold. Existing error classification,
  provider 429-to-503 mapping and Retry-After propagation remain in the handler.
  Provider-accepted malformed vision output remains billable.
- Measured usage settles through the existing pricing policy. Partial usage is
  capped to the hold. Missing usage or billed-usage lookup failure records
  `unknown`; pre-dispatch exceptions refund and post-dispatch exceptions retain
  uncertainty. The existing reconciler owns recovery from lost ledger writes.
- Fixed-price STT records the model actually served and resizes for fallback.
  Warmup reserves and settles against the actual primary model. Warmup and
  document embedding await accounting; interactive settlement is registered with
  `EdgeRuntime.waitUntil`. Pending usage has a deadline and clears its timer.

No schema, ledger RPC, entitlement or subscription policy changes accompany this
extraction. Neither a test double nor a local PostgreSQL run proves deployment,
real provider billing or production concurrency behavior.

## Verification

The production module's tests use real `MeteredCall`/`UsageAccounting` with a
credential-free recording RPC adapter and scripted provider results. Existing
edge-boundary tests invoke the real handler. Local database suites additionally
exercise the actual migrations and concurrent accounting transactions.

See [verification record](../validation/metered-request-2026-11-03.md) for commands,
results, failure sensitivity and native/live limitations.
