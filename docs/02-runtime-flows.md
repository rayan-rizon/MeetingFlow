# Meeting Flow Runtime Flows

## Purpose

This document describes the main runtime paths implemented in the current codebase. It replaces older API-spec prose that mixed implemented behavior with speculative backend design.

## 1. Authentication and Session Flow

### macOS

1. `SupabaseService` restores any stored session from Keychain at startup.
2. If tokens are valid, the current user is loaded and published to the app.
3. If the access token has expired, the service attempts a refresh before clearing state.
4. Google sign-in uses the `meetingflow://auth/callback` custom URL flow via `ASWebAuthenticationSession`.

### Windows

1. `SupabaseService` restores access and refresh tokens from Windows Credential Manager.
2. OAuth initiation stores a pending `state` value before opening the browser.
3. Callback handling rejects responses that do not match the stored pending `state`.

### Resulting app behavior

- Auth state changes trigger downstream reloads for profiles, sessions, response cache scope, subscription data, and Mobile Sync availability.
- Signed-out mode is supported, but billable or authenticated cloud flows require a valid Supabase session.

## 2. Audio Capture and STT Flow

### Inputs

- Microphone input represents the candidate.
- System audio input represents the interviewer or remote speaker.

### Coordination

1. Platform capture services emit float sample buffers.
2. `STTService` tracks speech activity, energy, attribution, and turn assembly for each source.
3. The service suppresses or re-labels microphone content when active system audio indicates speaker bleed-through.
4. Partial and final transcriptions update separate candidate and speaker transcript state before turns are committed.

### Local transcription path

- Local engines are part of the normal runtime, not just a fallback.
- macOS includes WhisperKit-backed transcription and Apple speech components.
- The Windows app includes local Whisper-based services and platform audio support.

### Cloud transcription path

1. When authenticated and within subscription limits, the app can send audio to the Supabase `ai-proxy`.
2. The proxy forwards OpenAI transcription requests using the configured transcription model.
3. The app bounds audio window length before upload and tracks usage against the current plan.

## 3. Response Generation Flow

1. A detected or committed turn becomes prompt input.
2. Conversation context, active profile data, and system instructions are assembled locally.
3. `GeminiAPIClient` sends a proxied request through Supabase using the selected Gemini model.
4. The response streams back over SSE and updates the UI token by token.
5. The response pipeline records usage, cache entries, and session data as appropriate.

### Important current behavior

- The app uses Gemini 2.5 and 3.0 model families in the current enums/config.
- Model selection can be adapted or clamped based on subscription state and runtime policy.
- The client does not talk directly to Gemini with an embedded API key; the current live path is proxy-based.

## 4. Subscription and Usage Gating

1. `SubscriptionService` fetches plan rows, current subscription state, and usage summary from Supabase.
2. Allowed models and RPM limits are derived from the active plan.
3. Before billable cloud work, the app checks whether the request should be allowed.
4. Local optimistic minute accounting is used until server usage refresh catches up.
5. Cached subscription data can be used during short offline windows instead of immediately dropping to free-tier assumptions.

## 5. Session, Profile, and Cache Flow

- Profiles are loaded per scoped account and drive prompt personalization.
- Session history is persisted as lightweight index data plus per-session files on macOS, with equivalent app-data persistence on Windows.
- Response caching is also user-scoped, so signing in and out changes the active local data scope.

## 6. Mobile Sync Flow

1. The user enables Mobile Sync in settings.
2. `LocalWebServer` starts on a random local port and generates a pairing secret.
3. The app serves a bundled HTML companion page and a WebSocket endpoint.
4. Phone/browser clients must present the pairing token from the generated URL.
5. Live response events are pushed to connected local devices over WebSocket.

## 7. Failure and Fallback Behavior

- If cloud STT or Gemini calls fail, the app can fall back to cheaper models, queue retryable work, or continue operating with local-only features depending on the subsystem.
- If auth is missing, cloud transcription and subscription-backed AI features are blocked rather than silently downgraded to an unauthenticated remote path.
- If the network is unavailable, cached subscription data may keep the app usable for a grace period, but the hosted services remain the authority for account and usage truth.
