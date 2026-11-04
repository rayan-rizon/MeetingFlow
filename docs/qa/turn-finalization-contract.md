# Turn finalization contract

macOS is the behavioral reference. Both desktops use `TurnFinalization` for one
lane's confirmed text, final-job lifetime, pending segment heads and attribution
wait. The former Swift `TurnAssembly` and C# `TranscriptTurnCoordinator` state
holders are removed. The [STT regression contract](stt-regression-contract.md)
still governs source identity, continuity, echo evidence and device acceptance.

## Ownership

- Final jobs run in capture order within a lane, matching the existing macOS
  request order. A slow microphone decode does not delay the speaker lane.
- Pending segment heads remain visible until their result is applied or retired.
  Native adapters supply the live tail, recognizer and per-segment echo judgement.
- Job identity includes a reset epoch. Retired work cannot apply a result, remove
  a newer job/head, finish its UI state or keep a new lane waiting. Individual
  Swift task cancellation retires its place once; a reset also cancels Swift jobs.
  Already-dispatched Windows transports may finish, but their tickets are retired.
- A provider end waiting for batch/recovery jobs is also retired by a lane reset.
  The existing audio-window streaming-final ledger remains the socket replay guard.
- Speech and pending finals defer commit before attribution is consulted. Detector
  noise alone cannot hold confirmed candidate text; recognized continuation can.
- Attribution starts its clock only when the turn can otherwise commit. It keeps
  confirmed text in place, polls through the existing bounded attribution policy,
  and never drains then restores the text. Committing clears that clock.
- Empty finals do not start an attribution wait. Completed or retired Windows
  sequence IDs cannot decrement another final's pending count. Separate repeated
  utterances retain separate sequence IDs even when their text is identical.
- Deferred commits pass the same attribution gate as timer-driven commits.
  Delivery, source metadata, timing correction and live-row handoff remain native.

Swift state is confined to the main actor. Windows's two lane modules share the
same state lock through `TurnFinalization.Lanes`; provider awaits run outside it.
Cross-lane attribution and echo rollback therefore cannot invert separate lane
locks. Ordered final judgement and confirmation run inside this module's shared
lock; the native adapter no longer arranges release/confirm locking.

## Native adapters retained

Capture/resampling, VAD, provider selection, language gates, speaker/microphone
identity, the attribution arbiter, echo thresholds and audio processing defaults
are unchanged. Lost-socket recovery remains native and is included in commit
readiness and provider-end waiting. No additional model request cleans transcripts.
No shared Rust FFI/schema changes are needed by this extraction.

## Tests

`shared/test-fixtures/turn-finalization.json` runs through the actual Swift/C#
modules. It covers final readiness before a bounded hold, detector-only noise,
recognized continuation and empty finalization. Native tests additionally cover
head continuity, queued cancellation, reset while the new lane is active,
duplicate completions, independent lanes and concurrent cross-lane attribution.
An actual Swift STTService test retires a provider end buffered behind a batch job.

Run `bash scripts/verify-stt.sh` and `./scripts/build-and-run.sh --verify`.
Portable tests cannot prove a complete WinUI build or device capture. Real-app
replay is a separate acceptance category; physical speakers/headphones and native
Windows acceptance remain required before release. See the validation record.
