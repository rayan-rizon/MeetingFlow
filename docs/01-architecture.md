# Meeting Flow Architecture

## Overview

Meeting Flow is a multi-client desktop application with three major layers:

1. Native application shells for macOS and Windows.
2. Shared domain/runtime pieces in Rust plus generated bindings.
3. External services for auth, subscriptions, AI proxying, and cloud transcription access.

The codebase is not a pure shared-core app. Both desktop clients still own substantial platform-native behavior for windows, audio capture, persistence, and UI state.

## Repository Split

### macOS app

- `Sources/MeetingFlow/Core/` contains app bootstrapping, infrastructure, security, and shared app models.
- `Sources/MeetingFlow/Services/` contains AI, STT, response, auth, subscription, audio, and capture services.
- `Sources/MeetingFlow/UI/` contains the SwiftUI/AppKit presentation layer.

### Windows app

- `windows/MeetingFlow.WinUI/` contains the primary WinUI 3 shell, services, views, and view models.
- `windows/MeetingFlow.Windows/` contains the WPF fallback shell.
- `windows/MeetingFlow.Core/` contains shared Windows-side support code referenced by the app and tests.
- `windows/MeetingFlow.Tests/` covers Windows integration and service-level tests.

### Shared Rust core

- `shared/crates/core/` contains Rust modules for config, context handling, Gemini client logic, question classification, rate limiting, and VAD.
- `shared/bindings/swift/` and `shared/bindings/csharp/` hold generated bindings consumed by the platform clients.

## Runtime Shape

```text
Desktop shell
  -> platform audio capture
  -> STT orchestration
  -> prompt/context assembly
  -> Gemini response generation through Supabase proxy
  -> response presentation in overlay/control surfaces
  -> local persistence, subscription-aware limits, optional phone companion sync
```

## macOS Lifecycle

- Entry starts in `Sources/MeetingFlow/Core/App/main.swift`.
- `AppDelegate` sets up the main menu, status bar controller, auth state subscriptions, the unified main window, and startup services.
- The app runs as an AppKit-first shell because it needs explicit window behavior, tray-style control, and non-standard overlay management.
- Core singleton services include `STTService`, `ResponseManager`, `SubscriptionService`, `ProfileManager`, `SessionStore`, `LocalWebServer`, and `SupabaseService`.

## Windows Lifecycle

- Entry starts in `windows/MeetingFlow.WinUI/App.xaml.cs` (and similarly for the WPF fallback).
- The Windows app composes runtime services, creates tray/menu infrastructure, sets up hotkeys, shows onboarding when needed, and starts the overlay window.
- The Windows shell owns platform-specific implementations for credential storage, audio capture, overlay management, and theming while following the same broad product model as macOS.

## Shared Core Role and Limits

The Rust core is real and shipped, but it is not the single source of truth for all runtime behavior.

- Shared core currently covers reusable domain logic such as context handling, model enums, rate limiting, Gemini client support, and VAD primitives.
- Generated bindings are present for both Swift and C# consumers.
- The platform apps still keep significant native implementations for request flow orchestration, persistence, UI presentation, and OS integrations.
- On macOS, `RustCoreCoordinator` exists as a bridge/facade, but the live app still routes major behavior through native services such as `GeminiAPIClient`, `STTService`, and `ResponseManager`.

## Major Subsystems

### Audio and STT

- Dual-source capture supports microphone and system audio paths.
- `STTService` manages per-source turn assembly, speech detection, attribution, and transcription coordination.
- Local transcription is handled by Whisper-based and Apple speech components on macOS, with corresponding local services on Windows.
- Cloud transcription uses the OpenAI transcription model through the Supabase `ai-proxy` edge endpoint when the user is authenticated and allowed to spend usage.

### AI response generation

- `ResponseManager` owns interview response generation and session-level orchestration.
- `GeminiAPIClient` streams responses over SSE through the Supabase proxy rather than exposing third-party AI keys in the client.
- Model choice is constrained by subscription state, app config, adaptive selection, and fallback policy.

### Auth and subscriptions

- `SupabaseService` manages sign-in, session restoration, and authenticated API requests.
- `SubscriptionService` loads plans, current subscription state, usage summaries, and model allowances.
- Subscription state directly affects rate limits, model availability, and billable request gating.

### Local persistence

- Tokens live in OS credential stores.
- Profiles, cache data, and session history are scoped per authenticated account rather than stored in one global bucket.
- Session and profile persistence are file-backed on macOS; equivalent app-data storage is used on Windows.

### Mobile Sync

- `LocalWebServer` serves the bundled browser companion page and upgrades local WebSocket connections.
- This feature is local-network only and intended to mirror live AI hints to another device on the same network.

## Practical Boundaries

- Meeting Flow depends on hosted services for login, subscription truth, and cloud AI access.
- The desktop apps still need platform-native maintenance because the shared Rust layer does not replace UI and OS integrations.
- Documentation for speculative platform expansion has been intentionally removed from the maintained docs set; this file describes only the current implementation shape.
