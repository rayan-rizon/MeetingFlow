# Development Phases — Meeting Flow

---

## Phase 1: Core Foundation (Completed)
- ✅ Standard macOS UI
- ✅ Base microphone / audio detection integrations
- ✅ Local UI / UX validation

## Phase 2: Cloud Modernization & Windows Expansion (Completed)
- ✅ Supabase Database, Auth, Edge Function initialization.
- ✅ Moved to `gpt-4o-mini-transcribe` proxy instead of entirely local STT.
- ✅ Integrated advanced Stripe subscription tiers.
- ✅ Replicated core architecture to Windows using C#/.NET 8 WPF.

## Phase 3: Hardware Expansion & Multi-Stream Capture (In Progress)
- [ ] Improve real-world System Audio detection on macOS (virtual cables vs CoreAudio direct inputs).
- [ ] Improve noise filtering and Diarization (Interview vs Interviewee separation).
- [ ] Advanced UI controls on Windows regarding screen tracking.

## Phase 4: Market Ready Polish & Security Checklists
- [ ] Complete App Sandbox entitlements for both major platforms.
- [ ] Notarization / MSIX Store implementations.
- [ ] Full integration testing over Edge Function payloads.

## Phase 5: Additional Ecosystem Expansions
- [ ] Chrome Extension.
- [ ] Mobile companion apps (reviewing insights remotely using Supabase Auth shared accounts).
- [ ] Real-time websocket AI transcription proxies.
