import Foundation

extension STTService {
    func turnAssembly(for source: AudioSource) -> TurnAssembly {
        source == .microphone ? micTurn : systemTurn
    }

    func partialTranscript(for source: AudioSource) -> String {
        source == .microphone ? partialTranscript : speakerPartialTranscript
    }

    func beginCloudRequest(for source: AudioSource) {
        let turn = turnAssembly(for: source)
        turn.cloudInFlightCount += 1
        refreshCloudTranscribing()
    }

    func endCloudRequest(for source: AudioSource) {
        let turn = turnAssembly(for: source)
        turn.cloudInFlightCount = max(0, turn.cloudInFlightCount - 1)
        refreshCloudTranscribing()
    }

    func refreshCloudTranscribing() {
        isCloudTranscribing = Self.isAnyCloudTranscriptionInFlight(.init(
            micCount: micTurn.cloudInFlightCount,
            systemCount: systemTurn.cloudInFlightCount
        ))
        isMicCloudTranscribing = micTurn.cloudInFlightCount > 0
        isSystemCloudTranscribing = systemTurn.cloudInFlightCount > 0
    }
}
