import Foundation

// MARK: - Muted in the call app

extension STTService {
    /// How long one "muted" report keeps the microphone closed. The monitor
    /// reports every second; a few missed checks are tolerated, a stopped
    /// monitor is not.
    static let callMuteReportValidity: TimeInterval = 4

    /// Report the user's mute state from the call app (or the system input).
    /// Only the microphone lane is affected; the speaker lane keeps running.
    func setMicrophoneMutedInCall(_ muted: Bool, now: Date = Date()) {
        guard isListening, !isPaused, muted else {
            callMuteExpiresAt = nil
            if isMicrophonePausedForCallMute {
                isMicrophonePausedForCallMute = false
                AppLogger.stt.info("🎙 Unmuted in the call — microphone lane reopens on speech")
            }
            return
        }
        callMuteExpiresAt = now.addingTimeInterval(Self.callMuteReportValidity)
        guard !isMicrophonePausedForCallMute else { return }
        isMicrophonePausedForCallMute = true
        suspendMicrophoneLaneForCallMute()
    }

    /// Whether microphone audio is dropped right now. A lapsed report fails
    /// open: the microphone comes back rather than staying closed on stale data.
    func isMicrophoneMutedInCall(now: Date = Date()) -> Bool {
        guard isMicrophonePausedForCallMute else { return false }
        guard let expires = callMuteExpiresAt, expires > now else {
            callMuteExpiresAt = nil
            isMicrophonePausedForCallMute = false
            AppLogger.stt.info("🎙 Mute report lapsed — microphone back on")
            return false
        }
        return true
    }
}
