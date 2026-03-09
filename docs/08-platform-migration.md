# Platform Migration Guide — Meeting Flow

## Migration Philosophy

The core business logic originally developed purely in macOS natively (Swift) has subsequently been expanded to a client-server architecture. This decoupled the compute logic, allowing native development of thin-client platforms connecting to a shared cloud (Supabase/OpenAI). 

Currently, the primary operating targets are complete:
- **macOS** Native App.
- **Windows** Native Desktop App (WPF/.NET 8).

---

## Future Platform Roadmap

| Platform | Status | Architectural Target |
|---|---|---|
| macOS App (SwiftUI) | **Completed** | Full native integration, floating overlays. |
| Windows App (WPF) | **Completed** | Transparent floating WPF window, WASAPI loops. |
| Chrome Extension (JS/WASM) | Phase 2+ | Content script overlays inside meet/zoom tabs. |
| Mobile Companion (iOS/Android) | Phase 3 | Reviewing session transcripts via cloud sync natively on phones. |

---

## Chrome Extension Migration Details

An extension would bypass hardware complexities related to cross-OS virtual microphone wiring by reading directly from `MediaStreamTrack` processors connected directly to the user's Web Browser DOM execution inside of Zoom, Teams, and Google Meet dynamically.

### STT in Chrome Extension
Instead of calling the `ai-proxy` with large WAV binaries, we could use native Chrome engine STT locally or compress to ultra-light FLAC streaming over WebSockets via the `ai-proxy`.

### Manifest Defaults
Extension requires simple permissions:
- `scripting`: DOM injection into Meet.
- `storage`: Token states for Supabase JWT matching the standalone desktop clients.
