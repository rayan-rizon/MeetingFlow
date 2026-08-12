import XCTest
@testable import MeetingFlow

/// The other person's voice reaches both capture lanes: directly over system
/// loopback, and as bleed into the microphone. With Flux each lane is an
/// independent socket that ends its turn on its own schedule, so both produce a
/// transcript of the same sentence — slightly different, because they heard
/// slightly different audio — and both were committed and answered.
final class SpeakerDuplicateTests: XCTestCase {

    /// Verbatim from a real session: the same speaker sentence as transcribed by
    /// the loopback lane and by microphone bleed. They differ ("down. Below
    /// because" vs "down down below because"), which is why an equality check
    /// would not catch this and similarity is used instead.
    private let loopbackCopy = """
    Friday. Let's see exactly and stay tuned to know exactly when this is gonna be up to date. \
    But there are a few new features, but a quick little tidbit, I'm gonna link this charger \
    down. Below because it has a built in fan.
    """

    private let micBleedCopy = """
    Friday. Let's see exactly and stay tuned to know exactly when this is gonna be up to date. \
    But there are a few new features, but a quick little tidbit, I'm gonna link this charger \
    down down below because it has a built in fan.
    """

    /// The de-duplication gate keys on word-overlap similarity. If these two fall
    /// below the threshold the duplicate reaches the transcript, so the margin
    /// matters, not just the boolean.
    func testTwoLanesTranscribingOneSentenceScoreAsDuplicates() {
        let similarity = STTService.textSimilarity(.init(lhs: loopbackCopy, rhs: micBleedCopy))

        XCTAssertGreaterThanOrEqual(
            similarity,
            0.50,
            "Must clear the duplicate threshold — this pair shipped to a user's transcript twice"
        )
        XCTAssertGreaterThan(similarity, 0.85, "Near-identical copies should score far above the threshold")
    }

    /// The guard must not be so loose that two genuinely different turns collapse
    /// into one. Suppressing real speech is worse than showing it twice.
    func testGenuinelyDifferentTurnsAreNotTreatedAsDuplicates() {
        let unrelated = "What's your plan for this weekend? You give it some time?"
        XCTAssertLessThan(
            STTService.textSimilarity(.init(lhs: loopbackCopy, rhs: unrelated)),
            0.50
        )
    }

    /// Short back-channel utterances are the risky case: "Yeah." and "Yeah?" from
    /// two different speakers must still be allowed through as separate turns
    /// only when they are genuinely far apart in content.
    func testSimilarityIsSymmetric() {
        let forward = STTService.textSimilarity(.init(lhs: loopbackCopy, rhs: micBleedCopy))
        let backward = STTService.textSimilarity(.init(lhs: micBleedCopy, rhs: loopbackCopy))
        XCTAssertEqual(forward, backward, accuracy: 0.0001)
    }
}
