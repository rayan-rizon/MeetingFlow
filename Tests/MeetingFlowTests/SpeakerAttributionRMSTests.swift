import XCTest
@testable import MeetingFlow

/// Speaker attribution decides whether microphone audio is the candidate talking
/// or the other person bleeding into the mic. Every rule it uses compares the
/// microphone's loudness against the system lane's.
///
/// `turn.lastSegmentRMS` carries that loudness, and it was written in exactly one
/// place — `finishSpeechSegment` — which the Flux path bypasses entirely. It
/// therefore stayed at zero for the whole meeting, and these tests show what a
/// zero does to each rule that reads it.
final class SpeakerAttributionRMSTests: XCTestCase {

    /// RMS of ordinary speech into a Mac mic, well above `vadThreshold` (0.010).
    private let realSpeechRMS: Float = 0.05
    /// The other person is quiet while the candidate answers.
    private let quietSystemRMS: Float = 0.001

    // MARK: - The regression

    /// With the measurement missing, the microphone always looked silent next to
    /// the speaker, so a low-confidence turn was relabelled as the other person.
    /// This is the "my own speech showed up under Speaker" symptom. Loudness can
    /// no longer relabel words the speaker never said, so even a zero reading
    /// keeps the candidate's turn.
    func testZeroRMSNoLongerMisreadsCandidateSpeechAsBleed() {
        XCTAssertFalse(
            STTService.shouldRelabelMicAsInterviewer(context: .init(
                systemAudioEnabled: true,
                recentSystemActivity: true,
                textSimilarity: 0.0,          // nothing like what the speaker said
                micRMS: 0,                    // the old bug
                systemAudioLevel: quietSystemRMS,
                confidence: 0.40
            ))
        )
    }

    /// And it made the candidate's turn wait out the attribution hold — up to
    /// four seconds — before committing. This is the "candidate transcript is
    /// slower" symptom, from the same single cause.
    func testZeroRMSIsNeverConsideredDominantSoTheTurnIsHeld() {
        XCTAssertFalse(
            STTService.isMicClearlyDominantForAttribution(.init(
                micLevel: 0,
                systemAudioLevel: quietSystemRMS
            ))
        )
    }

    // MARK: - Fixed behaviour

    /// Real speech, with the other side quiet, is the candidate — regardless of
    /// how the recogniser scored its own confidence.
    func testRealMicrophoneSpeechIsNotRelabelledAsTheSpeaker() {
        for confidence in [Float(0.30), 0.49, 0.75, 0.99] {
            XCTAssertFalse(
                STTService.shouldRelabelMicAsInterviewer(context: .init(
                    systemAudioEnabled: true,
                    recentSystemActivity: true,
                    textSimilarity: 0.0,
                    micRMS: realSpeechRMS,
                    systemAudioLevel: quietSystemRMS,
                    confidence: confidence
                )),
                "Candidate speech at confidence \(confidence) must stay attributed to the candidate"
            )
        }
    }

    func testRealMicrophoneSpeechCountsAsDominantSoTheTurnCommitsImmediately() {
        XCTAssertTrue(
            STTService.isMicClearlyDominantForAttribution(.init(
                micLevel: realSpeechRMS,
                systemAudioLevel: quietSystemRMS
            ))
        )
    }

    // MARK: - Genuine bleed must still be caught

    /// The fix must not blind the detector: quiet mic pickup of a loud speaker,
    /// saying the same words, is still bleed.
    func testLoudSpeakerBleedIntoAQuietMicIsStillRelabelled() {
        XCTAssertTrue(
            STTService.shouldRelabelMicAsInterviewer(context: .init(
                systemAudioEnabled: true,
                recentSystemActivity: true,
                textSimilarity: 0.95,       // echoes the speaker's words
                micRMS: 0.004,              // faint pickup
                systemAudioLevel: 0.08,     // speaker is loud
                confidence: 0.40
            ))
        )
    }

    func testFaintMicPickupIsNotTreatedAsDominant() {
        XCTAssertFalse(
            STTService.isMicClearlyDominantForAttribution(.init(
                micLevel: 0.004,
                systemAudioLevel: 0.08
            ))
        )
    }

    /// Nothing is relabelled when the app is not capturing the other side at all.
    func testWithoutSystemAudioNothingIsEverRelabelled() {
        XCTAssertFalse(
            STTService.shouldRelabelMicAsInterviewer(context: .init(
                systemAudioEnabled: false,
                recentSystemActivity: false,
                textSimilarity: 0.99,
                micRMS: 0,
                systemAudioLevel: 0,
                confidence: 0.1
            ))
        )
    }
}
