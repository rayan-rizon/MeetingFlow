# Cross-Platform Parity Ledger

Tracks which business logic lives in the shared Rust core (`shared/crates/core`,
UniFFI 0.28) versus duplicated or platform-only code. **Rule: new business logic
lands in the Rust core first; Swift/C# get thin façades.** Update this file in the
same PR that adds or ports a feature on either platform.

Sync workflow: `shared/build-swift-bindings.sh` (macOS) · `windows/scripts/sync-rust-core.ps1`
(Windows, rebuilds `meeting_flow_core.dll` + regenerates the C# binding).

## ✅ In the shared Rust core (single source of truth)

| Module | Rust source | Swift façade | C# façade |
|---|---|---|---|
| CircuitBreaker | `circuit_breaker.rs` | `Core/Infrastructure/CircuitBreaker.swift` | `Services/Infrastructure/CircuitBreaker.cs` |
| RateLimitManager | `rate_limiter.rs` | `Core/Infrastructure/RateLimitManager.swift` | `Services/Infrastructure/RateLimitManager.cs` |
| DeadLetterQueue | `dead_letter_queue.rs` | `Core/Infrastructure/DeadLetterQueue.swift` | `Services/Infrastructure/DeadLetterQueue.cs` |
| ResponseCache (key/eviction) | `response_cache.rs` | `Services/Response/ResponseCache.swift` | `Services/AI/ResponseCache.cs` |
| ResponseQualityValidator (core checks) | `response_quality/` | `Services/Response/ResponseQualityValidator*.swift` | `Services/AI/ResponseQualityValidator.cs` |
| ResponseOutputSanitizer | `response_sanitizer.rs` | `Services/Response/ResponseOutputSanitizer.swift` | via WindowsResponseManager |
| QuestionClassifier | `question_classifier.rs` | `Services/STT/QuestionClassifier.swift` | `Services/AI/QuestionClassifier.cs` |
| VAD threshold logic | `vad.rs` | `Services/Audio/VADProcessor.swift` | `Services/Audio/VADProcessor.cs` |
| ConversationContextManager | `context_manager/` | `Services/AI/ConversationContextManager.swift` | `Services/AI/ConversationContextManager.cs` |
| GeminiClient (SSE parse, retry) | `gemini_client.rs` | `Services/AI/GeminiAPIClient.swift` | `Services/AI/WindowsResponseManager.cs` |
| AdaptiveModelSelector | `adaptive_model_selector.rs` | `Services/AI/AdaptiveModelSelector.swift` | `Services/AI/AdaptiveModelSelector.cs` |
| SystemPromptCache *(2026-07-12)* | `system_prompt_cache.rs` | `Services/AI/SystemPromptCache.swift` | `Services/AI/SystemPromptCache.cs` |
| TranscriptionEnvelope (canonical record) *(2026-07-12)* | `models.rs` | `RustCore/TypeConversions.swift` | `Services/CoreMappings.cs` |
| AdaptiveResponsePolicy *(2026-07-13)* | `adaptive_response_policy.rs` | `Services/AI/AdaptiveResponsePolicy.swift` | `Services/AI/AdaptiveResponsePolicy.cs` |
| ResumeParsingService *(2026-07-14)* | `resume_parsing.rs` | `Services/AI/ResumeParsingService.swift` | `Services/Session/ResumeParsingService.cs` |
| CodeAnalysisService (prompts+parsers) *(2026-07-14)* | `code_analysis.rs` | `Services/AI/CodeAnalysisService.swift` | `Services/Session/CodeAnalysisService.cs` |
| SpeechConfidenceAnalyzer *(2026-07-14)* | `speech_confidence.rs` | `Services/STT/SpeechConfidenceAnalyzer.swift` | `Services/AI/SpeechConfidenceAnalyzer.cs` |
| FollowUpContextSnapshot/Analyzer *(2026-07-14)* | `follow_up_context.rs` | `Services/AI/FollowUpContextSnapshot.swift` | via FollowUpPredictor.cs |
| FollowUpPredictor *(2026-07-14)* | `follow_up_predictor.rs` | `Services/AI/FollowUpPredictor.swift` | `Services/AI/FollowUpPredictor.cs` |
| PrefetchManager (prompts+parsers) *(2026-07-14)* | `prefetch_prompts.rs` | `Services/Response/PrefetchManager.swift` | via `WindowsResponseManager` silence path |
| LanguageDetectionService *(2026-07-14)* | `language_detection.rs` | via binding (unwired) | `Services/AI/LanguageDetectionService.cs` |
| MeetingTypeNormalizer *(2026-07-14)* | `meeting_type_normalizer.rs` | via binding (unwired) | `Services/AI/MeetingTypeNormalizer.cs` |
| ResponseAnalyzer (strategic signals) *(2026-07-14)* | `response_analyzer.rs` | via binding (unwired) | `Services/AI/ResponseAnalyzer.cs` |
| ResponseTextProcessor *(2026-07-14)* | `response_text_processor.rs` | `Services/Response/ResponseTextProcessor.swift` | via `WindowsResponseManager` |
| ResponseStreamingBudget *(2026-07-14)* | `response_streaming_budget.rs` | `Services/Response/ResponseStreamingBudget.swift` | via `WindowsResponseManager` |
| ResponseAlternativeParser *(2026-07-14)* | `response_alternatives.rs` | `Services/Response/ResponseAlternativeParser.swift` | via `WindowsResponseManager` |
| ResponseQualityRetryCoordinator (decisions) *(2026-07-14)* | `response_retry.rs` | `Services/Response/ResponseQualityRetryCoordinator.swift` | via `WindowsResponseManager` |
| TurnAssembly (state machine) *(2026-07-14)* | `turn_assembly.rs` | `Services/STT/TurnAssembly.swift` (native runtime state) | `Services/Audio/TranscriptTurnCoordinator.cs` (native ordered runtime state) |
| Transcript post-processing *(2026-08-18)* | `transcript_post_processing.rs` | `Services/STT/STTService+TranscriptPostProcessing.swift` | `Services/Audio/WindowsSpeechPipeline.cs` |

## 🔄 Remaining porting queue

**Empty — all queued logic is in the shared core** (Tier-2 pipeline completed
2026-07-14). `ResponseStreamConsumer` and `ResponseDeliveryNormalizer`
orchestration stays native by design (async stream plumbing + platform
`AIResponse` type); their decision logic is fully composed from core functions
(finalize/fit/validator). Windows adopted the runtime Tier-2 response decisions
on 2026-08-18. The obsolete template/fallback-answer API was removed from the
regenerated C# bindings because macOS now withholds unverified fallback prose.
The shared TurnAssembly binding remains outside the shipping path because
macOS keeps its richer platform turn state native too.

## 🚫 Stays native by design (never port)

macOS: SystemAudioCaptureService (CoreAudio/ScreenCaptureKit), KeychainService,
ProcessDisguiser, StealthWindowModifier, hotkeys, all SwiftUI.
Windows: SystemAudioService (WASAPI loopback), CredentialService (DPAPI),
WindowStealthManager (DWM), HotkeyService, UrlSchemeRegistrar, all WinUI/XAML.
Both: OAuth browser flows + token storage in SupabaseService (HTTP/session-refresh
logic is a future split candidate), Whisper engine host bindings, and the
ordered Deepgram Flux WebSocket transport (shared relay/protocol contract,
platform-native socket implementation).

The detailed behavioral contract and remaining Windows-host release gates live
in `docs/plans/2026-08-18-macos-windows-native-parity-design.md`.
