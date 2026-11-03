# Answer lifecycle contract

macOS is the reference implementation. Windows follows the same answer-lifecycle
rules; OS capture, transport, language measurement and presentation stay native.
This change does not alter STT capture, attribution, turn admission, provider
routing or the shared Rust/generated binding contract.

## Ownership

`AnswerLifecycle` owns the answer identity, supporting evidence, shared quality
retry, ordered recovery, refinement verdict and cache eligibility. Native response
managers adapt the current conversation, model requests, billing counters and UI.
`ResponseRefinement` on macOS measures facts using an explicitly supplied meeting
context. It no longer reads the conversation singleton during refinement.

- A new answer gets a fresh identity and one quality retry.
- Supersession, stop and session reset retire the identity before asynchronous
  cleanup can deliver an old result. Native task handles are cleaned up separately.
- Delivery leaves the identity alive: speculative delivery and its validated
  replacement can belong to the same answer.
- Changed interviewer evidence invalidates an answer. A candidate reply alone
  does not invalidate the shared conversation snapshot.
- Focused rewrites capture the target question's evidence too. New interviewer
  speech retires an in-flight rewrite; candidate speech and empty partials do not.
- A stale answer cannot read a newer answer's cache context, publish preview text,
  start a quality retry, cache output or deliver a late result.
- Refreshing evidence cannot revive an invalid answer or replenish its retry.
- A failed quality retry still spends the retry. All refinement gates and
  degenerate/cut-off recovery use the same budget.

## Recovery and refinement

Recovery preserves the existing macOS sequence: timeout, degeneration, missing
terminal marker, cut-off text. Ordinary stream recovery and the one quality retry
are distinct requests; ordinary recovery does not silently consume the quality
budget. A complete unmarked stream can survive without another request. A long
usable degenerate answer remains a partial; insufficient text earns a quality
retry. These rules are not permission for an unbounded provider retry loop.

Windows connectivity recovery records one failed answer's identity and evidence
and consumes it at most once within the existing 30-second window. Reconnect
claims its replacement under the request lock and uses the normal generation,
delivery and cancellation path. Supersession, reset or changed evidence blocks
automatic retry; manual Retry remains available for the last failed request.
The former detached paid-request queue and its unused result are removed.

Both desktops then use the existing shared Rust `plan_refinement`,
`resolve_refinement_retry` and `refinement_verdict`: profile facts get first claim
on the one retry, and an unusable final is withheld. Native quality measurements,
output normalization, focused-task handling and screen-question handling retain
their own contracts. Focused tasks are not rewritten into ordinary answers.

Cache writes require a current identity, confidence at least 0.60, a non-timed-out
result and a reusable question. Windows now follows the macOS self-contained
question rule: shared screen/reference documents disable reuse. Cache identity
includes the answer's own evidence context, never whichever answer began last.

## Regression evidence

The same fixtures run through both production lifecycle modules:

- `shared/test-fixtures/answer-lifecycle.json`: clean answer, fact-first retry,
  failed fact repair and exhausted retry.
- `shared/test-fixtures/answer-stream-recovery.json`: clean/unmarked streams,
  sentence-preserving timeout, ordinary recovery, degeneration and recovery that
  needs the quality retry. Tests also verify recovery actually spends the budget.

Native tests cover supersession before/after a request, invalid evidence, refresh,
cache eligibility and budget isolation. Existing macOS transport, refinement,
recovery, language, alternatives and response tests remain in the full suite.
The former refinement-helper tests now exercise the lifecycle's final result.

Four deliberate mutations were rejected by tests: bypassing the retry budget on
each platform, and denying the refinement plan its retry on each platform. All
mutations were restored before final verification.

Run `bash scripts/verify-stt.sh` for the full portable regression gate and
`make bundle` for the macOS app. The portable Windows policy project compiles the
actual C# lifecycle/recovery files and calls the actual Rust library. It does not
compile or run the complete WinUI manager/UI.

Native WinUI verification requires Windows: both the executable and managed XAML
compiler paths stop on this Mac before a native build completes. Portable parity
tests do not prove WinUI presentation, microphone/device acceptance or live model
quality. Run native Windows CI and device acceptance before a Windows release.
No provider replay, physical device acceptance or live cloud deployment is part
of the unattended local verification.
