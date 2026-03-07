import XCTest
@testable import MeetingFlow

final class STTHardeningTests: XCTestCase {

    func testSpeakerOverridePersistsThroughCommitRouting() {
        let speaker = STTService.inferredSpeaker(
            text: "let's talk about caching",
            category: .technical,
            systemAudioEnabled: true,
            source: .microphone,
            speakerOverride: .interviewer
        )

        XCTAssertEqual(speaker, .interviewer)
    }

    func testTurnAssemblyRollbackRemovesDuplicateMicSegment() {
        let turn = TurnAssembly(source: .microphone)
        turn.appendConfirmedText("Tell me about yourself")
        turn.appendConfirmedText("Tell me about yourself")

        turn.removeTrailingSegment("Tell me about yourself")

        XCTAssertEqual(turn.confirmedText, "Tell me about yourself")
    }

    func testTurnAssemblyRollbackRemovesDuplicateSystemSegment() {
        let turn = TurnAssembly(source: .systemAudio)
        turn.appendConfirmedText("Design a scalable API")
        turn.appendConfirmedText("Design a scalable API")

        turn.removeTrailingSegment("Design a scalable API")

        XCTAssertEqual(turn.confirmedText, "Design a scalable API")
    }

    func testCloudInFlightDerivedFromPerSourceCounters() {
        XCTAssertTrue(STTService.isAnyCloudTranscriptionInFlight(micCount: 1, systemCount: 0))
        XCTAssertTrue(STTService.isAnyCloudTranscriptionInFlight(micCount: 0, systemCount: 1))
        XCTAssertTrue(STTService.isAnyCloudTranscriptionInFlight(micCount: 1, systemCount: 1))
        XCTAssertFalse(STTService.isAnyCloudTranscriptionInFlight(micCount: 0, systemCount: 0))
    }

    func testCommitDelayUsesPostTranscriptionWindowWhenTextConfirmed() {
        let delay = STTService.commitDelay(engine: .whisper, hasConfirmedText: true)
        XCTAssertEqual(delay, AppConfig.postTranscriptionCommitDelay, accuracy: 0.001)
    }

    func testCommitDelayUsesCloudWindowBeforeFinalText() {
        let delay = STTService.commitDelay(engine: .gpt4oMiniTranscribe, hasConfirmedText: false)
        XCTAssertEqual(delay, AppConfig.cloudTurnCommitDelay, accuracy: 0.001)
    }

    func testSelectedWhisperModelPreferenceWins() {
        let defaults = UserDefaults(suiteName: #function)!
        defer { defaults.removePersistentDomain(forName: #function) }

        defaults.set(WhisperModelSize.small.rawValue, forKey: WhisperModelResolver.preferenceKey)

        let resolved = WhisperModelResolver.resolvedModel(userDefaults: defaults)
        XCTAssertEqual(resolved, .small)
    }

    func testSingleSourceDeclarativeSpeechRemainsCandidate() {
        let speaker = STTService.inferredSpeaker(
            text: "I led the migration last quarter and reduced latency by 40 percent",
            category: .technical,
            systemAudioEnabled: false,
            source: .microphone,
            speakerOverride: nil
        )

        XCTAssertEqual(speaker, .candidate)
    }

    func testMicBleedThroughRuleRequiresRecentSystemActivity() {
        XCTAssertFalse(
            STTService.shouldRelabelMicAsInterviewer(
                systemAudioEnabled: true,
                recentSystemActivity: false,
                textSimilarity: 0.8,
                micRMS: 0.01,
                systemAudioLevel: 0.03,
                confidence: 0.4
            )
        )
    }

    func testMicBleedThroughRuleTriggersOnOverlapAndLowConfidence() {
        XCTAssertTrue(
            STTService.shouldRelabelMicAsInterviewer(
                systemAudioEnabled: true,
                recentSystemActivity: true,
                textSimilarity: 0.2,
                micRMS: 0.003,
                systemAudioLevel: 0.03,
                confidence: 0.30
            )
        )
    }

    func testMicCommitSuppressionTriggersForLiveSystemOverlap() {
        XCTAssertTrue(
            STTService.shouldSuppressMicDuplicateInterviewer(
                micText: "middle section",
                systemTexts: ["Middle section", "and fruit?"],
                systemAudioEnabled: true,
                recentSystemActivity: true
            )
        )
    }

    func testMicCommitSuppressionRequiresSystemActivity() {
        XCTAssertFalse(
            STTService.shouldSuppressMicDuplicateInterviewer(
                micText: "middle section",
                systemTexts: ["Middle section"],
                systemAudioEnabled: true,
                recentSystemActivity: false
            )
        )
    }

    func testGptMiniTranscribeUsesJsonResponseFormat() {
        XCTAssertEqual(
            OpenAITranscriptionEngine.responseFormat(for: OpenAITranscriptionEngine.transcriptionModel),
            "json"
        )
    }

    func testLegacyWhisperStyleModelsCanStillUseVerboseJson() {
        XCTAssertEqual(
            OpenAITranscriptionEngine.responseFormat(for: "whisper-1"),
            "verbose_json"
        )
    }
}
