# Meeting Flow Security and Privacy

## Scope

This document covers the current client-side security and privacy controls that are visible in the repository. It does not attempt to document server-side policies that are not present in this codebase.

## Credential Storage

### macOS

- Sensitive values are stored in Keychain through `KeychainService`.
- Stored items use the `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` accessibility class.
- Auth tokens are persisted under the app keychain service rather than in `UserDefaults`.

### Windows

- Sensitive values are stored in Windows Credential Manager via `CredentialService`.
- Supabase access tokens, refresh tokens, and pending OAuth state are kept out of normal config files.

## Auth and Proxy Boundaries

- The client stores Supabase session credentials locally and uses them for authenticated backend access.
- Cloud AI calls are routed through the Supabase `ai-proxy` endpoint.
- The client code does not rely on embedding a Gemini or OpenAI API key for the current live request path.
- Windows OAuth explicitly validates a pending `state` value before accepting callback tokens.

## Local Data Scoping

- Local persistence is scoped by authenticated user ID using a sanitized per-account directory structure.
- Signed-out usage is isolated into its own `signed_out` scope.
- On macOS, session history, profile data, and related persisted artifacts live under app support account directories rather than one global shared folder.
- Wipe/reset flows remove scoped local state and reset the app back to the signed-out scope.

## Data Handling

- The STT pipeline works on in-memory audio buffers; session persistence is text/session metadata, not raw audio capture archives.
- The app persists interview sessions, summaries, profiles, caches, and companion state only as needed for product behavior.
- Cloud transcription requests are bounded before upload to reduce oversized payloads and unnecessary exposure.

## Logging

### macOS

- `AppLogger` uses unified logging categories.
- Logging helpers explicitly avoid recording conversation text, API keys, or raw request bodies.

### Windows

- `AppLogger` writes categorized entries to debug output and a rotating log file in app data.
- The implementation is structured around operational logging rather than transcript dumping.

## Local Network Surface

- Mobile Sync runs through `LocalWebServer`, which binds to a random local port and serves the bundled companion page.
- Access is protected by a generated pairing secret embedded in the local URL and checked before serving the page or upgrading WebSocket connections.
- The feature is designed for same-network use; it is not an internet-facing hosted service.

## Platform Permissions and Entitlements

### macOS

The app entitlements currently include:

- App Sandbox
- outbound network client access
- inbound local network server access
- microphone/audio-input access
- screen capture access
- user-selected read-only file access

These are declared in `Sources/MeetingFlow/Resources/MeetingFlow.entitlements`.

### Windows

- Security posture is shaped by the WinUI 3/.NET desktop model plus Windows credential storage and normal OS permission surfaces for capture/networking.
- The repository does not currently include a separate maintained Windows security policy document beyond what is visible in code.

## Operational Notes for Contributors

- Do not move auth or API credentials into source-controlled config.
- Treat generated companion URLs as sensitive during active sessions because they include the pairing token needed for local access.
- When documenting or debugging, prefer service names, trace IDs, and status information over transcript or credential data.
