# Security and Privacy

## Data boundaries

- Provider keys are server-only Supabase secrets. Desktop and web clients receive no OpenRouter, Deepgram, Soniox, AssemblyAI, or service-role key.
- Supabase access tokens and plan checks gate every billable proxy request.
- AI usage is reserved atomically before the provider call and refunded on proxy failure.
- Audio remains local unless the user selects cloud transcription or a bounded cloud-rescue path is triggered.
- OpenRouter routing denies providers that declare data collection.

## Meeting consent

The app must show an unambiguous capture state and explain whether microphone, system audio, cloud transcription, recording, or report storage is active. Users are responsible for meeting-platform rules and local law, but the product must still provide:

- explicit start/stop controls;
- participant-notice guidance before capture;
- visible degraded-mode warnings;
- retention/delete controls for transcripts and reports;
- no claim of named speaker identity without diarization evidence.

## macOS permissions

The app requests microphone, screen recording, speech recognition, and local-network access with purpose strings in `Sources/MeetingFlow/Info.plist`. Distribution uses App Sandbox, hardened runtime, outbound networking, inbound local-companion networking, microphone/audio input, and scoped file entitlements from `Sources/MeetingFlow/Resources/MeetingFlow.entitlements`.

## Secret handling

Use Supabase secret management for `OPENROUTER_API_KEY`, `DEEPGRAM_API_KEY`, and `SONIOX_API_KEY`. Never place them in source, migrations, app preferences, logs, crash reports, benchmark output, or committed `.env` files. Rotate any key pasted into a chat or shared terminal after validation.

## Proxy controls

The proxy validates authentication, model allowlists, prompt/audio/image sizes, per-user rate limits, credit reservations, and provider status. Logs contain request type, model, timing, and token counts—not prompt or transcript content.
