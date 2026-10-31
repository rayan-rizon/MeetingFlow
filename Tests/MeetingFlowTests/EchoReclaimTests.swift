import XCTest
@testable import MeetingFlow

/// A speaker's lane that is a few seconds behind the mic delivers their words
/// after the mic's copy of them has been committed as the user's turn. Text
/// alone cannot reclaim a copy that is only part of a longer speaker turn (a
/// fragment of it is just as often the user repeating the question back), so
/// only mic turns the mic heard the speaker during are reconsidered.
final class EchoReclaimTests: XCTestCase {
    private let speakerLines = [
        "Hi, what's your name?",
        "What are you doing right now?",
        "I think you should quit now.",
        "You need to think before answer.",
    ]

    // MARK: Decision

    func testAMicLineThatIsOnlyThePartOfTheSpeakersTurnIsDropped() {
        XCTAssertEqual(
            STTService.echoReclaim("Hi, what's your name?", speakerTexts: [speakerLines.joined(separator: " ")]),
            .remove
        )
    }

    func testAMicLineOfTheSpeakersWholeTurnIsDropped() {
        XCTAssertEqual(
            STTService.echoReclaim(speakerLines.joined(separator: " "), speakerTexts: speakerLines),
            .remove
        )
    }

    /// Image 6 of the 2026-10-31 report: the user's own words with the whole
    /// echo spliced in after them.
    func testTheUsersOwnWordsSurviveTheEchoSplicedIntoTheirLine() {
        let line = "Can you hear me? What are Hi, what's your name? What are you doing right now? I think you should quit now. You need to think before answer."
        XCTAssertEqual(
            STTService.echoReclaim(line, speakerTexts: speakerLines),
            .trim("Can you hear me?")
        )
    }

    func testAReplyThatSaysSomethingOfItsOwnIsKept() {
        XCTAssertEqual(
            STTService.echoReclaim("Okay, I will do that.", speakerTexts: speakerLines),
            .keep
        )
        XCTAssertEqual(
            STTService.echoReclaim("Yes, I can hear you.", speakerTexts: ["Can you hear me okay?"]),
            .keep
        )
    }

    // MARK: A late speaker final reaches the transcript

    @MainActor
    private func withService(_ body: (STTService) -> Void) {
        let service = STTService.shared
        let wasRunning = service.isSystemAudioServiceRunning
        ConversationContextManager.shared.clear()
        service.attribution.reset()
        service.attribution.isCapturingSpeaker = true
        service.isSystemAudioServiceRunning = true
        defer {
            ConversationContextManager.shared.clear()
            service.attribution.reset()
            service.echoSuspectTurnIDs.removeAll()
            service.isSystemAudioServiceRunning = wasRunning
        }
        body(service)
    }

    @MainActor
    private func youTurn(_ text: String, ago: TimeInterval = 2) -> ConversationTurn {
        ConversationTurn(
            speaker: .candidate,
            text: text,
            timestamp: Date().addingTimeInterval(-ago),
            confidence: 0.9,
            detectedLanguage: "en",
            questionCategory: .unknown,
            utteranceIntent: .unknown,
            transcriptSource: .microphone
        )
    }

    @MainActor
    func testLateSpeakerFinalRemovesTheMicCopyAlreadyCommittedAsYou() {
        withService { service in
            let echo = youTurn("Hi, what's your name?")
            ConversationContextManager.shared.addTurn(echo)
            service.echoSuspectTurnIDs.insert(echo.id)

            service.recordSystemFinalTranscription(speakerLines.joined(separator: " "), capturedAt: Date())

            XCTAssertTrue(ConversationContextManager.shared.history.filter { $0.speaker == .candidate }.isEmpty)
        }
    }

    @MainActor
    func testLateSpeakerFinalTakesTheEchoOutOfALineKeepingTheUsersWords() {
        withService { service in
            let mixed = youTurn("Can you hear me? What are Hi, what's your name? What are you doing right now? I think you should quit now.")
            ConversationContextManager.shared.addTurn(mixed)
            service.echoSuspectTurnIDs.insert(mixed.id)

            for line in speakerLines { service.recordSystemFinalTranscription(line, capturedAt: Date()) }

            let yours = ConversationContextManager.shared.history.filter { $0.speaker == .candidate }
            XCTAssertEqual(yours.map(\.text), ["Can you hear me?"])
        }
    }

    @MainActor
    func testATurnTheMicNeverHeardTheSpeakerDuringIsLeftAlone() {
        withService { service in
            let repeated = youTurn("Hi, what's your name?")
            ConversationContextManager.shared.addTurn(repeated)
            // Not marked: no overlap was heard, so this is the user repeating the question.
            service.recordSystemFinalTranscription(speakerLines.joined(separator: " "), capturedAt: Date())
            XCTAssertEqual(ConversationContextManager.shared.history.filter { $0.speaker == .candidate }.count, 1)
        }
    }
}
