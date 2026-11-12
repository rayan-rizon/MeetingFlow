# Runtime Flows

## Live transcript

1. The native capture layer produces independent 16 kHz mono microphone and system-audio chunks.
2. Each source has its own VAD, partial recognizer state, ordered final queue, and turn buffer.
3. System-audio energy immediately gives the remote speaker priority; text similarity suppresses microphone bleed.
4. A microphone final that overlaps recent system audio is held for at most 1.5 seconds; while a system final is actively unresolved, an ambiguous non-dominant mic final can wait up to four seconds. A clearly dominant local mic bypasses the hold.
5. The authoritative final is published as a typed `ConversationTurn`; a late system final can replace a mistaken candidate turn within the eight-second reconciliation window.
6. The UI renders the speaker stored on the turn. It does not guess speaker identity from bubble position.

```mermaid
sequenceDiagram
  participant Call as Call output
  participant Mic as Microphone
  participant STT as Dual STT pipelines
  participant A as Attribution gate
  participant UI as Transcript UI
  Call->>STT: system audio frames
  Mic->>STT: bleed plus local voice frames
  STT->>A: mic final arrives first
  A-->>A: bounded hold
  STT->>A: matching system final
  A->>UI: one interviewer turn
```

## Response generation

Only interviewer partials may start speculative generation. Candidate partials are typed separately and never trigger an answer. A final interviewer turn builds the profile, bounded history, screen context, and question prompt. The client streams through `ai-proxy`; response validation, recovery, and deterministic fallbacks remain active if the provider fails.

## Latency budget

| Stage | Release target |
|---|---:|
| Audio chunk | 80-300 ms |
| First live transcript text | <= 800 ms p95 after eligible speech |
| Final transcript after end of turn | <= 1.5 s p95 local; <= 3 s cloud rescue |
| AI first visible token | <= 1.5 s p95 |
| First complete useful answer | <= 4 s p95 |

Measure these stages separately. A low model TTFT cannot compensate for a long VAD hangover, stalled final transcription, or incorrect speaker arbitration.

## Failure behavior

- System capture unavailable: show a visible degraded mic-only warning; never claim remote speaker attribution.
- OpenRouter unavailable: trigger provider circuit-breaker and retry through fallback model (`deepseek/deepseek-v4-flash`) when safe.
- Usage reservation or auth unavailable: fail closed for billing, except the existing restricted plan-read fail-open behavior.
- Mid-stream provider error: terminate the stream as an error so fallback/recovery runs; never silently mark an empty stream complete.
