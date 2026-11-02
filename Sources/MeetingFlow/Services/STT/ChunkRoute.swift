import Foundation

/// Where one audio chunk goes. The questions are answered here, apart from the
/// work that follows from each answer, so the capture path reads as a list of
/// destinations and every rule can be checked without running it.
enum ChunkRoute: Equatable {
    /// Suppressed as speaker bleed. The stream still has to stay continuous for
    /// Flux, which the silence pump covers.
    case dropAsBleed
    /// A connected Deepgram stream owns segmentation end to end.
    case streamToSocket
    /// Batch path: the voice detector heard speech, so it is buffered.
    case speech
    /// Batch path: the voice detector heard none, so a segment may end.
    case silence

    /// Whether a chunk reaches the pipeline at all.
    ///
    /// The mute and transcription questions are asked only when the microphone
    /// is still in play: `isMicrophoneMutedInCall()` expires a lapsed report as
    /// it answers, and nothing should change for a chunk that is not read.
    static func admits(
        source: AudioSource,
        isPaused: Bool,
        microphoneTranscribed: @autoclosure () -> Bool,
        microphoneMutedInCall: @autoclosure () -> Bool
    ) -> Bool {
        // Paused: no engine, no batch upload, no VAD-driven lane reopen.
        guard !isPaused else { return false }
        guard source == .microphone else { return true }
        // Speaker-only transcript: the microphone never reaches an engine.
        // Muted in the call: nothing said reaches the meeting, so nothing is billed.
        return microphoneTranscribed() && !microphoneMutedInCall()
    }

    /// The destination of an admitted chunk.
    ///
    /// A live socket needs every frame, including quiet double-talk and silence.
    /// Energy-only bleed gating is reserved for the batch path.
    static func of(
        droppedAsBleed: @autoclosure () -> Bool,
        streams: @autoclosure () -> Bool,
        isSpeech: Bool
    ) -> ChunkRoute {
        if streams() { return .streamToSocket }
        if droppedAsBleed() { return .dropAsBleed }
        return isSpeech ? .speech : .silence
    }
}
