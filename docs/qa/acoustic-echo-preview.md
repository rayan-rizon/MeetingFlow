# Acoustic echo cancellation preview

Status (2026-11-13): **neural echo cancellation is on by default for cloud
streaming microphone lanes on loudspeakers**, macOS and Windows. AEC3 is retired
from the app: it removed a candidate sentence spoken over the speaker when no
echo was present (replay scenario B, Soniox and Flux). The on-device Whisper mic
path (Smart Saver, Local Privacy) is unchanged. Earlier sections below record
how the preview got here; "Default on for cloud lanes" has today's evidence and
what is still unverified.

## Architecture

`AcousticEchoProcessor` in the shared Rust core owns a dedicated worker. The
pinned `aec3` Rust port stays on that worker: its non-Send graph never crosses
threads through an unsafe wrapper. Both platforms call the same generated FFI.
The new dependency requires Rust 1.88 or newer; local validation used 1.97.1.

Render frames are held in a bounded two-second timestamp-indexed ring. Capture
and render callbacks are split and paired as 10 ms, 16 kHz mono frames. Capture
can wait at most 10 ms for a queued render callback; the worker-result wait is capped at
20 ms, in addition to copying, FFI and OS scheduling overhead. Startup, missing frames, discontinuities, bad output, overload,
or a missed deadline return the original microphone samples. There is no extra
network call or LLM cleanup. Noise suppression and gain changes are disabled.

macOS carries host/sample-derived capture end times through chunk assembly.
Windows stamps the capture callback and subtracts pending-buffer duration before
queue delivery; that is an estimate, not a hardware WASAPI clock measurement.
Speaker audio stays unmodified. Processed microphone chunks bypass the old
energy-based audio-drop rule before every local/cloud STT engine. Text-based
attribution and deduplication remain in place. Pause/stop/reconfiguration reset
processor state. An idle worker is retained while the owner is alive.

## When it runs, and overrides

The shared core's `echo_cancellation_decision` decides, per microphone capture:
cancel when the meeting captures system audio **and** the mic is a cloud
streaming lane, unless the **OS** reports the default output as headphones
(`AudioOutputKind`). macOS reads the default output device through Core Audio:
Bluetooth / Bluetooth LE, or the built-in device on data source `hdpn`, is
headphones; built-in `ispk` is speakers; USB, HDMI, DisplayPort, aggregate,
virtual or a failed read is unknown. Windows reads the default render
endpoint's `PKEY_AudioEndpoint_FormFactor`: Headphones or Headset is headphones,
Speakers is speakers, the rest unknown. Unknown cancels. Both re-read on every
default-output change (macOS also on a data-source change, i.e. the jack).
A Bluetooth speaker therefore counts as headphones on macOS (known gap).

The room-echo judge (mic-vs-speaker level correlation) no longer switches
cancellation off: on real MacBook speakers it read three flat windows as
headphones, AEC never ran, and the speaker's words were committed on You
(2026-11-13). It still feeds text attribution. It reads the **raw** microphone
level; VAD, drafts and recognizers get the processed samples.

macOS: the `acousticEchoCancellationEnabled` default is now tri-state. Absent
means automatic, `true` forces it on, `false` forces it off. DEBUG URLs:
`meetingflow://debug/aec?enabled=1|0|default`, where `default` returns to
automatic. The `backend` parameter and `neuralEchoPreviewEnabled` are gone.
Windows: `AcousticEchoCancellationOverride` (null means automatic). The preview's
`AcousticEchoCancellationEnabled` and `NeuralEchoPreviewEnabled` were stored as
false on every install, so they are no longer read. There is no settings UI.

`/debug/aec` (and `aec-state`) writes the mode, decision, output kind with its
raw device detail (`output=speakers(bltn/ispk)`), room verdict, captures processed and
bypassed by reason (disabled, headphones, notAdmitted, silentReference,
missingReference, deadline, failed), and the worker's DSP time (count, mean,
max) plus the longest whole capture call. Windows exposes the same in
`MeetingEchoFrontEnd.Diagnostics`.

`/debug/replay?recording=NAME&begin=1` replays paired bounded float32 captures
from `Downloads/meetingflow-aec-debug/NAME/{mic,sys}.f32`. Names cannot escape
that directory; data must be equal-length finite PCM and at most 120 seconds.
Record the expected speaker and candidate scripts independently of ASR output.

## Validation and remaining gates

Unit checks cover disabled passthrough, stale/missing reference, reset, queue
bounds, echo reduction, callback ordering and frame-versus-chunk equivalence.
The cold/debug worker may exceed the deadline; fail-open is the required
behavior. Reference scheduling is tested deterministically, separately from
performance. Engine initialization is asynchronous; it does not block the UI.

Before enabling by default, real overlap and low-volume candidate speech must
retain words and facts at least as well as the unchanged baseline. Echo-only
must produce no false candidate live/final rows. Repeated phrases, negation,
headsets, route changes and long sessions need physical macOS/Windows coverage.
Automatic headset bypass and explicit hardware device-change signals are not
implemented; the current preview is not sufficient for that rollout. Shared
clock discontinuity detection is a fail-open guard, not drift compensation.

## Offline stage isolation (2026-11-03)

The engine now bypasses capture bit-for-bit until it has received nonzero
playback. This avoids startup attenuation of candidate-only speech. It does
not bypass merely because playback becomes silent after speech: an acoustic
echo tail still needs cancellation. This is not headset detection.

`cargo run --release -p meeting-flow-core --example echo-diagnose -- MIC.f32
RENDER.f32 OUTPUT.f32` from `shared/` runs the production engine directly,
without provider VAD, attribution, deduplication or asynchronous worker waits.
Inputs must be equal-length normalized float32, 16 kHz mono, 10 ms aligned and
at most 120 seconds. Output includes processed chunk counts and capture DSP
p95/max timings. These timings exclude FFI, queueing, device capture and STT.

Transcribe raw mic and this output with the same pinned ASR model, then compare
with the app's pre-filter `micFinal` and final replay history. This distinguishes
input/DSP/ASR failures from later text rejection. A low echo energy alone is not
a pass; use an independently recorded candidate reference.

The normal/quiet overlap fixture remains inaccurate before app text filtering
with offline whisper.cpp small.en. A frozen C++ WebRTC probe via
`webrtc-audio-processing=2.1.0`, configured with the previously estimated
176 ms delay, also failed those word-preservation checks. This is a measured
comparison of those configurations, not proof against all upstream settings
or against AEC as an approach. No upstream C++ dependency was shipped.

## Capture resampling drift correction

Both capture paths previously rounded or truncated each callback independently.
For example, 300 callbacks of 512 samples at 48 kHz produced 51,300 samples on
macOS instead of 51,200. The shared `StreamingResampler` now retains fractional
phase and a causal 63-tap anti-alias FIR history across callbacks. Partitioning
the same input differently must produce identical samples. Matching 16 kHz
input bypasses conversion. Rate changes and explicit reset clear state.

CoreAudio tap sessions and ScreenCaptureKit delegates each own a converter;
Windows resets its converter on capture start. The causal delay of 31 source
samples is subtracted from capture metadata (Windows rounds to milliseconds).
This removes callback-rounding drift, not arbitrary hardware clock drift.

Correcting the old fixture's reference drift offline restored its full candidate
script with the Rust AEC and local whisper.cpp comparator. Fresh capture had a
stable waveform lag within 0.125 ms across measured speech windows. However,
fresh synthetic double-talk still lost the first candidate sentence; AEC remains
disabled. Do not infer a full overlap fix from the resampling regression tests.

## Neural development backend (2026-11-03)

The shared core also offers an explicitly selected Microsoft ICASSP 2022 baseline
backend. `set_neural_enabled` resets processing; it does not enable capture AEC.
Since 2026-11-13 the app always selects it; see "When it runs, and overrides".

A pinned unmodified 5,201,196-byte MIT model is embedded in the shared Rust core.
Its source commit, checksum and license are in `resources/neural-aec/`.
`tract-onnx=0.22.5` and `rustfft=6.4.1` perform local CPU inference. The model plan
is cached; each worker/reset has independent recurrent and overlap state.
Periodic sqrt-Hann 20 ms windows use 10 ms hops; output has one hop of algorithmic
latency. The original 20 ms worker-result wait/fail-open guards still apply.
This is separate from ASR network latency. A golden-vector test compares the Rust
implementation with independent ONNX Runtime CPU inference.

Physical human recording with speaker questions and “I am fine. I am working.”
was replayed through the integrated neural frontend. Soniox committed “I'm fine.
I'm working.” as candidate, whereas the unchanged input had predominantly
transcribed the loudspeaker question. This is a bounded real-recording result,
not evidence that all volumes, rooms, providers or devices are solved. Quiet
synthetic speech remains incorrect in evaluated baseline and DTLN variants.
The neural backend must remain off by default.

Windows streaming lanes now bypass relative-energy audio suppression, matching
macOS's continuous streaming route. Otherwise quiet candidate chunks could be
discarded before the provider received them. Batch suppression remains gated by
unprocessed echo evidence. Pitch feedback still excludes speaker-dominant raw
chunks. Regression checks exercise both policies and actual neural FFI loading.

Diagnostic CSV now records delivery time, sample count and optional hardware
capture-end time as separate columns. Old two-column recordings require explicit
alignment and cannot be assumed sample-synchronous. Replay history excludes
pre-existing turns and waits up to eight seconds for pending finals without
forcing commits. An unsettled replay is not a successful quality result.

The short physical double-talk recording was subsequently replayed with the
integrated backend through Soniox, Flux, AssemblyAI English, AssemblyAI Universal,
Nova 3 and Whisper: candidate “I am fine. I am working.” survived in all six.
AssemblyAI results use fresh-process retries because rapid engine changes caused
connection/finalization failures. Initial failed or inactive replays are not
counted as passes. Nova's rolling log also contained a delayed prior-provider
final; only the final after its recording marker supports its result.

These are replay tests of a physical recording on macOS, not six physical live
meetings. Windows policy/FFI tests exercise the actual shared neural core on
macOS; native Windows capture/device tests remain outstanding. Broader quiet
speech, device switching and long-session accuracy gates remain unapproved.

## Live native reference scheduling correction (2026-11-03)

Google Translate playback exposed a scheduling defect that aligned offline
replays did not exercise: system references were withheld until 300ms STT
chunks had accumulated. The real mic stream was 148ms out of phase. Its
reference was still unavailable at the bounded capture deadline, so every
chunk bypassed processing (0 processed / 163 bypassed in the failing run).

Native macOS system callbacks now feed the same frontend before chunk
assembly. Windows WASAPI exposes a render-reference callback before its
300ms assembly and subscribes/unsubscribes it with pipeline capture lifecycle.
A local chunk marker prevents the assembled chunks from feeding that
reference a second time; replay and idle silence retain the fallback.
The shared worker accepts finite, bounded render fragments, carrying fewer
than 160 remaining samples across callbacks instead of losing them. Capture
stays frame-aligned, both queue limits and deadlines stay unchanged.

The original phased-fragment test failed before the fix in Rust, Swift and
C# against their old native library. Afterward the live Mac neural preview
processed 37 chunks in one observation and 48 in the repeat observation.
Both actual Google playbacks retained the complete speaker script. The first
contained the user's independently confirmed “My name is Ryan”, correctly
shown as You. The second produced no new candidate interim or final text
in the continuous diagnostic watch. These counters were read before pause,
which resets them.

This resolves the measured live reference starvation. It does not establish
quiet-speech acceptance, all provider accuracy or physical Windows behavior.
The provider still assigns two voice identities to the Google speech, so
voice identity stability remains a separate open issue. Preview defaults
remain off; the bounded test explicitly enabled the neural backend.

## Capture queue lag with retained render frames (2026-11-03)

The same physical Google/name recording exposed a second timestamp-admission
issue in Nova-3: 0 processed chunks, speaker echo on You, and a missing
independent candidate answer. The engine rejected a capture whenever the
latest render arrival was over 100ms ahead, even when every exact matching
reference frame was retained. Queue delivery order is not audio time.

Reference admission now checks retained exact frame keys and the existing
stale-reference limit. A future-only reference still cannot satisfy an older
capture: regression tests cover that separately. No deadline, queue capacity
or two-second retention bound was increased. The queued-capture regression
failed before this correction and passed after it. On the same integrated
Nova-3 replay, 60 chunks processed and the candidate answer stayed on You,
with the speaker script confined to Speaker. This is paired-recording
evidence; it is not blanket approval for every room, volume or Windows device.

Final live-text clearing can still cause a short gap before pending
attribution commits a bubble. Preserve the diagnostic distinction between
a transient interim/final handoff and a candidate answer absent from final
history; neither is demonstrated by one screenshot alone.


## Startup fragment admission (2026-11-04)

Fresh native replays isolated a provider-independent startup leak: the first
300 ms microphone chunk bypassed AEC while subsequent chunks were processed.
Nova transcribed the leaked prefix as “Are my”; AssemblyAI Pro and English
also admitted variants on You. The full speaker sentence did not match that
fragment, so text deduplication could not repair its source. Sending only the
frozen recording's first 300 ms of raw mic, followed by silence, reproduced
“Are my” independently with Nova. This is not a keyword-specific defect.

Two startup boundaries required correction. An unset worker-readiness flag
previously returned raw mic immediately, without the existing bounded reference
wait. Removing that shortcut alone fixed Nova but left AssemblyAI failures:
its first capture missed the worker deadline during cold neural initialization
(about 25 ms including FFI overhead), while later captures processed in 8–11 ms.
The selected backend now prepares on its worker when enabled/reset, and neural
selection can prepare its cached model while capture remains disabled. Both
native adapters select the saved preview during construction, before listening.
Capture's 20 ms result budget, reference wait, PCM clocks, disabled passthrough,
missing-reference/deadline fail-open behavior and preview defaults are unchanged.

`first_capture_waits_for_a_reference_arriving_within_the_startup_budget` covers
first-capture/reference ordering through the public shared processor. The cold
neural test also asserts that preparing a selected model does not enable capture.
Its first-frame processing assertion runs against the optimized core: debug
inference is permitted to miss the deadline and must preserve the original mic.
`bash scripts/verify-stt.sh` now launches that release cold-start case separately
so another neural test cannot prewarm its process-wide model cache first.

Provider replays remain separate from deterministic/native-FFI gates. This
correction does not establish accuracy for every room, hardware route, accent,
quiet overlapping voice or native Windows capture. AEC remains off by default.

## Default on for cloud lanes (2026-11-13)

Replay harness, `echo=0.25|0.05` (scenario C, both talk) unless noted, one run
per cell. "Clean" means all four candidate lines on You, no speaker words on You,
nothing filed on the wrong side.

| Setting | Soniox | Flux | Nova 3 | AssemblyAI |
|---|---|---|---|---|
| Off (today's text fixes) | clean | 2 lines lost, speaker words on You | "Sorry" lost, line merged | speaker words merged into "Sorry" |
| AEC3 forced | clean | clean | clean | clean |
| Neural forced | clean | clean | clean | clean |
| Neural automatic (shipped) | clean | clean | clean | clean |

- Quiet candidate (mic gain 0.3). Off: Soniox merged a line and Flux lost two.
  Neural, forced and automatic: clean on both.
- Weaker, longer echo (`0.08|0.12`, `micfloor=0.01`). Off: Soniox committed a
  phantom You line. Neural: clean on both.
- No echo, both talk (scenario B). **AEC3 deleted "Sorry, could you say that
  again?"** on Soniox and Flux. Neural forced kept every line. Automatic mode
  switched to headphones after three flat windows and was clean on all four engines.
- No overlap (scenario A) and Smart Saver C: unchanged and clean. Smart Saver's
  path reports `decision=onDeviceMic`.
- Neural DSP time per 300 ms chunk: mean 6.3–7.5 ms, worst 21 ms. Worst whole
  capture call: 33 ms. Mic commit latency after audio end: median 1.8–2.8 s,
  worst 3.8 s.
- Real loudspeaker, nobody speaking (Soniox): You stayed empty and Speaker text
  was intact. 132 captures processed, 49 bypassed: 48 `silentReference`, 1
  `disabled`, no `missingReference`, no `deadline`. `silentReference` means
  nothing audible has played yet, so there is no echo to remove. 48 chunks is
  about 14 s, the stretch between meeting start and playback. The earlier run's
  49 bypasses (27%) had the same setup and count. No capture was bypassed for a
  missing reference or a missed deadline during playback.

Still unverified: physical double-talk with a human voice, headsets (the bypass
rests on the level judge), device and route changes mid-meeting, long sessions,
and native Windows audio. The Windows pipeline wiring is type-checked on this
Mac but has never run on Windows.
