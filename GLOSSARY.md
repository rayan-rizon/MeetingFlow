# Glossary

Domain terms used in code, reviews and architecture notes. One meaning each.

**Lane** — one capture source and its transcription: the *mic lane* (the user)
and the *speaker lane* (system or loopback audio, the other people in the call).

**Streaming lane** — a lane transcribed over a live socket (Nova-3, Flux,
Soniox). The *lane set* is a meeting's streaming lanes; it is *live* only once
every lane in it has confirmed (`StreamingLaneSet`).

**Turn** — one committed utterance of one speaker, as it enters the
conversation history (`ConversationTurn`).

**Turn admission** — what happens to a turn before it enters history: dropped
as a repeat, joined onto the speaker's previous turn, dropped or re-attributed
as mic bleed, or appended (`turn_admission.rs`, `admit_turn`).

**Continuation** — speech joined onto the same speaker's previous turn after a
short pause. The joined turn keeps its first part's time; its *latest fragment*
is the part joined last.

**Mic bleed** — the speaker's audio picked up by the mic, so one utterance is
transcribed on both lanes. *Loudspeaker echo* is mic bleed from speakers
playing into the room.

**Attribution** — deciding whose voice a mic line is: the user's own, or mic
bleed of the speaker.

**Attribution arbiter** — the module that owns attribution's evidence over
time: when the speaker's lane sounded and spoke, speech bursts on each lane,
mic speech heard during the speaker's, and each lane's recent finals
(`AttributionArbiter`). Times are passed in, so a meeting can be replayed in a
test.

**Attribution hold** — a mic turn's commit waiting for the speaker lane to
catch up before deciding whose it is (`shouldDeferCandidateAttribution`).

**Refinement** — what happens to a generated answer before it is shown: the
first *gate* it fails spends the turn's one quality retry, then a final verdict
delivers or withholds it (`response_refinement.rs`, `ResponseRefinement`).

**Withheld answer** — an answer that fails the final verdict and is never shown.

**Meeting pipeline** — the module that starts, recovers and ends a meeting's
capture: microphone, then speaker tap, then transcription (`MeetingPipeline`).

**Speaker tap** — the capture source of the speaker lane
(`SystemAudioCaptureService`). It is *stalled* when it still reports capturing
but has stopped delivering audio; *recovery* rebuilds it, three tries at most.

**Metered call** — one request's paid work: a *hold* on credits, a *dispatch*
checkpoint, then one outcome. *Settled* charges what was used, *refunded*
charges nothing, *unknown* keeps the hold because the provider may have charged
us (`MeteredCall`). A streaming lane's version is a *lease* (`MeteredLease`).

**Answer lifecycle** — one turn's answer from generation through recovery,
refinement and delivery. It retains its identity and supporting evidence until
superseded or stopped, and shares one quality retry across its checks.

**Metered request** — one admitted paid request, including model selection,
screening, its metered call and the provider result. It controls when paid work
starts and output is released, and records settlement, refund or uncertainty
(`MeteredRequest`). Provider transports and the SQL ledger remain adapters.

**Turn finalization** — one audio lane's confirmed words, ordered final jobs and
bounded attribution wait, ending in one commit and retirement of its live draft
(`TurnFinalization`). A reset retires old work before a new lane/session can use
its text. Capture, recognition and echo evidence remain native adapters.

**Relay session** — one desktop lane's admitted WebSocket lifetime through the
metered relay: provider preconnect, ordered audio, readiness, transcript replay,
renewal/drain and terminal cleanup (`RelaySession`). Provider protocol adapters
translate frames; the metered lease owns durable credit accounting.
