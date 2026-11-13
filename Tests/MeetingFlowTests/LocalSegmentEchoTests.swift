import XCTest
@testable import MeetingFlow

/// 2026-11-02 live replay, Smart Saver with laptop speakers: on the local
/// (Whisper) microphone path the speaker's echo was judged by its words alone.
/// "Distribute it systems and Kafka" matched no speaker line, opened the
/// user's next answer and merged two replies; a talk-over came back as "What
/// happened when the primary database and third, can I add one thing first?".
/// The audio says which part was echo.
@MainActor
final class LocalSegmentEchoTests: XCTestCase {
    private var service: STTService { STTService.shared }
    private var wasRunning = false
    /// When the speaker began, 20s ago.
    private let began = Date().addingTimeInterval(-20)

    override func setUp() async throws {
        wasRunning = service.isSystemAudioServiceRunning
        service.attribution.reset()
        service.isSystemAudioServiceRunning = true
        service.attribution.isCapturingSpeaker = true
    }

    override func tearDown() async throws {
        service.attribution.reset()
        service.isSystemAudioServiceRunning = wasRunning
    }

    private func at(_ seconds: TimeInterval) -> Date { began.addingTimeInterval(seconds) }

    /// The speaker talks from `from` to `to`. With `echo` the mic hears them
    /// at a steady fifth of their level (laptop speakers); without, nothing
    /// (headphones). The user's own voice runs over `own`. Chunks are reported
    /// in the app's order: voice detector, then level.
    private func play(from: TimeInterval, to: TimeInterval, own: ClosedRange<TimeInterval>? = nil, echo: Bool = true) {
        var t = from
        while t < to {
            // Speech rises and falls; the echo follows it, a mic behind headphones does not.
            let level: Float = 0.06 + 0.06 * Float(abs(sin(t * 2.3)))
            service.attribution.hearSpeakerChunk(rms: level, at: at(t))
            service.attribution.hearVoiceDecision(on: .systemAudio, isSpeech: true, at: at(t))
            let ownVoice = own?.contains(t) ?? false
            let heard = ownVoice || echo
            service.attribution.hearVoiceDecision(on: .microphone, isSpeech: heard, at: at(t + 0.05))
            service.attribution.hearMicChunk(rms: ownVoice ? 0.12 : (echo ? level / 5 : 0.001), isSpeech: heard, at: at(t + 0.05))
            t += AppConfig.audioChunkDuration
        }
    }

    /// The meeting's first question, heard through laptop speakers: the mic
    /// learns the echo level from it.
    private func firstQuestionThroughSpeakers() {
        play(from: 0, to: 3)
        XCTAssertNotNil(service.attribution.echoLevelKnownAt)
    }

    private func segment(from: TimeInterval, to: TimeInterval) -> FinalSegment {
        let samples = [Float](repeating: 0.01, count: Int((to - from) * AppConfig.audioSampleRate))
        return FinalSegment(samples: samples, generation: 1, fallbackText: "echo and reply", capturedAt: at(to))
    }

    func testASegmentHeardOnlyDuringTheSpeakerIsEchoWhateverItSays() {
        firstQuestionThroughSpeakers()
        play(from: 6, to: 10)
        XCTAssertTrue(service.micSegmentIsEchoOnly(at(6.5)...at(9.5)))
    }

    func testOneChunkOfTheUsersNextSentenceAtTheEdgeDoesNotMakeEchoTheirs() {
        // Live replay: the echo segment's tail caught the start of "Mostly Kafka…".
        firstQuestionThroughSpeakers()
        play(from: 6, to: 10)
        service.attribution.hearVoiceDecision(on: .microphone, isSpeech: true, at: at(10.95))
        service.attribution.hearMicChunk(rms: 0.12, isSpeech: true, at: at(10.95))
        XCTAssertTrue(service.micSegmentIsEchoOnly(at(6.5)...at(11)))
    }

    func testASegmentWithTheUsersVoiceIsNotEcho() {
        firstQuestionThroughSpeakers()
        play(from: 6, to: 12, own: 8...11)
        XCTAssertFalse(service.micSegmentIsEchoOnly(at(6.5)...at(11.5)))
    }

    func testASegmentClearOfTheSpeakerIsNotEcho() {
        firstQuestionThroughSpeakers()
        XCTAssertFalse(service.micSegmentIsEchoOnly(at(8)...at(10)))
    }

    func testWithoutTheSpeakersLaneNothingIsEcho() {
        firstQuestionThroughSpeakers()
        play(from: 6, to: 10)
        service.isSystemAudioServiceRunning = false
        XCTAssertFalse(service.micSegmentIsEchoOnly(at(6.5)...at(9.5)))
    }

    // MARK: Headphones

    /// Live replay regression: with headphones the reply talked over the
    /// speaker was the first mic sound under them, was learned as "the echo
    /// level", and the whole reply was dropped as echo.
    func testWithHeadphonesAReplyTalkedOverTheSpeakerIsTheUsers() {
        play(from: 0, to: 3, echo: false)
        play(from: 6, to: 11, own: 8.5...10.5, echo: false)
        XCTAssertFalse(service.micSegmentIsEchoOnly(at(8.5)...at(10.9)))
        XCTAssertTrue(service.attribution.micHadOwnVoice(in: at(8.5)...at(10.9)))
    }

    func testWithHeadphonesEveryLaterTalkOverIsTheUsersToo() {
        play(from: 0, to: 6, own: 3.5...5, echo: false)
        play(from: 10, to: 16, own: 12.5...14.5, echo: false)
        play(from: 20, to: 26, own: 22.5...24.5, echo: false)
        XCTAssertNil(service.attribution.echoLevelKnownAt, "no echo was ever heard")
        XCTAssertFalse(service.micSegmentIsEchoOnly(at(22.5)...at(24.9)))
    }

    // MARK: Cutting leading echo

    func testEchoBeforeTheUsersVoiceIsCutFromTheSegment() {
        // Echo from 6s; the user talks over the speaker from 8.5s.
        firstQuestionThroughSpeakers()
        play(from: 6, to: 11, own: 8.5...11)
        let trimmed = service.trimmingLeadingSpeakerEcho(segment(from: 6, to: 11))
        let kept = Double(trimmed.samples.count) / AppConfig.audioSampleRate
        // Kept from one chunk plus the onset lead before the first own-voice chunk.
        XCTAssertEqual(kept, 11 - (8.55 - AppConfig.audioChunkDuration - AttributionArbiter.voiceOnsetLead), accuracy: 0.31)
        XCTAssertEqual(trimmed.fallbackText, "", "the live guess covered the echo too")
        XCTAssertEqual(trimmed.capturedAt, at(11))
    }

    func testASegmentThatOpensWithTheUsersVoiceIsLeftWhole() {
        firstQuestionThroughSpeakers()
        play(from: 6, to: 11, own: 6...11)
        let original = segment(from: 6, to: 11)
        XCTAssertEqual(service.trimmingLeadingSpeakerEcho(original).samples.count, original.samples.count)
    }

    func testAnEchoOnlySegmentIsLeftForTheFinalToDrop() {
        firstQuestionThroughSpeakers()
        play(from: 6, to: 11)
        let original = segment(from: 6, to: 11)
        let trimmed = service.trimmingLeadingSpeakerEcho(original)
        XCTAssertEqual(trimmed.samples.count, original.samples.count)
        XCTAssertEqual(trimmed.fallbackText, original.fallbackText)
    }

    func testWithHeadphonesNothingIsCut() {
        play(from: 0, to: 3, echo: false)
        play(from: 6, to: 11, own: 8.5...11, echo: false)
        let original = segment(from: 6, to: 11)
        XCTAssertEqual(service.trimmingLeadingSpeakerEcho(original).samples.count, original.samples.count)
    }
}

/// The words a mixed segment opens with that the speaker had just said.
final class LeadingSpeakerRunTests: XCTestCase {
    private let question = "What happened when the primary database and the replica both went down at the same time?"

    func testTheSpeakersOpeningWordsAreCutFromATalkOver() {
        XCTAssertEqual(
            STTService.textWithoutLeadingSpeakerRun("What happened when the primary database and third, can I add one thing first?",
                                                    speakerTexts: [question]),
            "third, can I add one thing first?")
    }

    func testAFewSharedWordsAreNotARun() {
        XCTAssertNil(STTService.textWithoutLeadingSpeakerRun("What happened was a failover.", speakerTexts: [question]))
    }

    func testALineOpeningWithTheUsersOwnWordsIsLeftAlone() {
        XCTAssertNil(STTService.textWithoutLeadingSpeakerRun("Sorry, what happened when the primary database failed?",
                                                             speakerTexts: [question]))
    }

    func testNothingIsCutWhenTooLittleIsLeft() {
        XCTAssertNil(STTService.textWithoutLeadingSpeakerRun("What happened when the primary database and the replica okay",
                                                             speakerTexts: [question]))
    }
}

/// Telling headphones from laptop speakers by what the mic hears while the
/// speaker talks.
final class HeadphoneEchoLevelTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 50_000)
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    private func level(_ t: TimeInterval) -> Float { 0.06 + 0.06 * Float(abs(sin(t * 2.3))) }

    private func speakerTalks(_ arbiter: inout AttributionArbiter, from: TimeInterval, to: TimeInterval,
                              mic: (TimeInterval) -> (rms: Float, speech: Bool)) {
        var t = from
        while t < to {
            arbiter.hearSpeakerChunk(rms: level(t), at: at(t))
            arbiter.hearVoiceDecision(on: .systemAudio, isSpeech: true, at: at(t))
            let heard = mic(t)
            arbiter.hearVoiceDecision(on: .microphone, isSpeech: heard.speech, at: at(t + 0.05))
            arbiter.hearMicChunk(rms: heard.rms, isSpeech: heard.speech, at: at(t + 0.05))
            t += AppConfig.audioChunkDuration
        }
    }

    func testAFaintEchoThatFollowsTheSpeakerMeansTheRoomEchoes() {
        var arbiter = AttributionArbiter()
        arbiter.isCapturingSpeaker = true
        // Real laptop speakers: the echo reached the built-in mic at a
        // fiftieth of the tap's level, too soft for the detector at first.
        speakerTalks(&arbiter, from: 0, to: 4) { t in (self.level(t) / 50, t >= 3.4) }
        speakerTalks(&arbiter, from: 4, to: 7) { t in (self.level(t) / 50, true) }
        XCTAssertEqual(arbiter.roomEchoes, true)
        XCTAssertFalse(arbiter.micHadOwnVoice(since: at(3)))
        XCTAssertNotNil(arbiter.echoLevelKnownAt)
    }

    func testAMicThatDoesNotFollowTheSpeakerMeansHeadphones() {
        var arbiter = AttributionArbiter()
        arbiter.isCapturingSpeaker = true
        // Room noise behind headphones, then the user talks over the speaker.
        speakerTalks(&arbiter, from: 0, to: 6) { t in t >= 3.5 ? (0.12, true) : (0.003, false) }
        XCTAssertEqual(arbiter.roomEchoes, false)
        XCTAssertTrue(arbiter.micHadOwnVoice(since: at(3.4)))
        XCTAssertNil(arbiter.echoLevelKnownAt)
    }

    /// 2026-11-02, volume 44: the first window read as headphones and stayed so.
    func testALaterWindowThatFollowsTheSpeakerOverturnsHeadphones() {
        var arbiter = AttributionArbiter()
        arbiter.isCapturingSpeaker = true
        speakerTalks(&arbiter, from: 0, to: 4) { t in t >= 3.5 ? (0.12, true) : (0.003, false) }
        XCTAssertEqual(arbiter.roomEchoes, false)
        speakerTalks(&arbiter, from: 4, to: 10) { t in (self.level(t) / 20, true) }
        XCTAssertEqual(arbiter.roomEchoes, true)
    }

    /// Every echo replay on 2026-11-13 read its first window as headphones and
    /// the next as echo: one window must not switch echo cancellation off.
    func testEchoCancellationHearsHeadphonesOnlyAfterSeveralFlatWindows() {
        var arbiter = AttributionArbiter()
        arbiter.isCapturingSpeaker = true
        XCTAssertNil(arbiter.echoVerdictForCancellation)
        speakerTalks(&arbiter, from: 0, to: 3.3) { _ in (0.003, false) }
        XCTAssertEqual(arbiter.roomEchoes, false)
        XCTAssertNil(arbiter.echoVerdictForCancellation, "one flat window is not yet headphones")
        speakerTalks(&arbiter, from: 3.3, to: 9.6) { _ in (0.003, false) }
        XCTAssertEqual(arbiter.echoVerdictForCancellation, false)
        speakerTalks(&arbiter, from: 9.6, to: 13) { t in (self.level(t) / 20, true) }
        XCTAssertEqual(arbiter.echoVerdictForCancellation, true, "a window that follows the speaker brings it back")
    }

    func testTheMicTranscribingTheSpeakerConfirmsTheRoomEchoes() {
        var arbiter = AttributionArbiter()
        arbiter.isCapturingSpeaker = true
        speakerTalks(&arbiter, from: 0, to: 4) { t in t >= 3.5 ? (0.12, true) : (0.003, false) }
        XCTAssertEqual(arbiter.roomEchoes, false)
        arbiter.confirmRoomEchoes()
        XCTAssertEqual(arbiter.roomEchoes, true)
        // A flat window later does not take it back.
        speakerTalks(&arbiter, from: 4, to: 8) { _ in (0.12, true) }
        XCTAssertEqual(arbiter.roomEchoes, true)
    }

    func testASteadySpeakerLevelDecidesNothing() {
        XCTAssertNil(AttributionArbiter.levelCorrelation(Array(repeating: (0.1, 0.02), count: 10)))
        XCTAssertEqual(AttributionArbiter.levelCorrelation([(0.1, 0.01), (0.2, 0.01), (0.05, 0.01)]), 0)
    }
}
