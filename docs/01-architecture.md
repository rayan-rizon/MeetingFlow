# Architecture

Meeting Flow is a desktop-first interview and meeting copilot with native capture on macOS and Windows, shared deterministic business logic in Rust, and authenticated cloud AI access through Supabase.

```mermaid
flowchart LR
  Mic["Microphone capture"] --> MicVAD["Mic VAD and STT"]
  Call["System/loopback audio"] --> CallVAD["System VAD and STT"]
  MicVAD --> Arbiter["Source attribution and turn arbitration"]
  CallVAD --> Arbiter
  Arbiter --> Context["Conversation context"]
  Context --> Response["Response manager"]
  Context --> Vector["Reference document vector lookup"]
  Response --> Proxy["Supabase AI proxy"]
  Proxy --> Primary["OpenRouter / GPT-6 Luna (Primary)"]
  Proxy --> Fallback["OpenRouter / DeepSeek V4 Flash (Fallback)"]
  Context --> Report["Session report and local history"]
```

## Ownership

- `Sources/MeetingFlow/`: macOS SwiftUI/AppKit app and ScreenCaptureKit/CoreAudio capture.
- `windows/MeetingFlow.WinUI/`: primary Windows client and WASAPI loopback capture.
- `shared/crates/core/`: platform-neutral decision logic exposed through UniFFI.
- `supabase/functions/ai-proxy/`: authentication, plan enforcement, usage reservation, provider secrets, and AI transport.
- `web/`: Next.js auth, billing, dashboard, and public product surface.

## Speaker model

The release-grade contract is source attribution, not named diarization:

- microphone channel = `candidate` / “You”;
- system or loopback channel = `interviewer` / “Other participant”.

When both channels hear the same remote speech, the system-audio transcript is authoritative. Candidate commits are held for a bounded reconciliation window and late system finals repair any already-published duplicate. Identifying multiple remote people by name requires a diarization provider plus explicit consent and identity-mapping UX; it is not inferred from a mixed call-output channel.

## Model routing

The primary response model is `openai/gpt-6-luna` via OpenRouter. Requests stream through the Supabase proxy with provider routing sorted by latency and data-collection providers denied. Model reasoning is disabled for live coaching so the response budget cannot be consumed without visible output. `deepseek/deepseek-v4-flash` serves as the automatic circuit-breaker fallback. (Gemini models were retired across the product on 2026-09-24; the proxy maps legacy requests to OpenRouter).

The [macOS ↔ Windows parity specification](macos-windows-parity.md) is the ownership ledger for shared versus native code.
