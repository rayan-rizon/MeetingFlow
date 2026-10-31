import XCTest
@testable import MeetingFlow

/// The carousel on its own: which alternatives are held, which one is showing, and the life of
/// the request that fills it. A scripted writer stands in for the model, so ordering questions
/// (a reset while a request is out, a failure, an empty result) are plain assertions.
@MainActor
final class AlternativesCarouselStateTests: XCTestCase {
    private let primary = AIResponse(text: "The primary answer.", questionText: "Q", model: .gpt6Luna, questionCategory: .behavioral)
    private var one: AIResponse { AIResponse(text: "Alternative one", questionText: "Q", model: .gpt6Luna, questionCategory: .behavioral) }
    private var two: AIResponse { AIResponse(text: "Alternative two", questionText: "Q", model: .gpt6Luna, questionCategory: .behavioral) }

    private struct Boom: Error {}

    /// A writer that waits until released, so a test can act while the request is out.
    @MainActor private final class Gate {
        private var continuation: CheckedContinuation<Void, Never>?
        private(set) var isWaiting = false
        func wait() async {
            isWaiting = true
            await withCheckedContinuation { continuation = $0 }
        }
        func release() { continuation?.resume(); continuation = nil }
    }

    private func settle(_ carousel: AlternativesCarousel) async {
        await carousel.currentRequest?.value
    }

    // MARK: - Request life

    func testARequestIsGeneratingUntilItsAnswersLand() async {
        let carousel = AlternativesCarousel()
        carousel.request(writer: { [one, two] in [one, two] }, onLoaded: {})

        XCTAssertTrue(carousel.isGenerating)
        await settle(carousel)

        XCTAssertFalse(carousel.isGenerating)
        XCTAssertEqual(carousel.alternatives.map(\.text), ["Alternative one", "Alternative two"])
        XCTAssertEqual(carousel.selectedIndex, 0)
        XCTAssertNil(carousel.errorMessage)
    }

    func testLoadedAnswersAreAnnouncedOnce() async {
        let carousel = AlternativesCarousel()
        var loaded = 0
        carousel.request(writer: { [one] in [one] }, onLoaded: { loaded += 1 })
        await settle(carousel)
        XCTAssertEqual(loaded, 1)
    }

    func testNoDistinctAnswersIsSaidOutLoud() async {
        let carousel = AlternativesCarousel()
        var loaded = 0
        carousel.request(writer: { [] }, onLoaded: { loaded += 1 })
        await settle(carousel)

        XCTAssertEqual(carousel.errorMessage, "No distinct alternatives available.")
        XCTAssertTrue(carousel.alternatives.isEmpty)
        XCTAssertFalse(carousel.isGenerating)
        XCTAssertEqual(loaded, 0)
    }

    func testAFailedRequestSaysSoAndLeavesTheCarouselEmpty() async {
        let carousel = AlternativesCarousel()
        carousel.request(writer: { throw Boom() }, onLoaded: {})
        await settle(carousel)

        XCTAssertEqual(carousel.errorMessage, "Couldn't load variants right now.")
        XCTAssertTrue(carousel.alternatives.isEmpty)
        XCTAssertFalse(carousel.isGenerating)
    }

    func testARequestForAnAlreadyFilledCarouselIsIgnored() async {
        let carousel = AlternativesCarousel()
        carousel.restore(alternatives: [one])
        var asked = 0
        carousel.request(writer: { asked += 1; return [] }, onLoaded: {})
        await settle(carousel)

        XCTAssertEqual(asked, 0)
        XCTAssertFalse(carousel.isGenerating)
    }

    func testANewRequestClearsTheOldErrorWhileItIsOut() async {
        let carousel = AlternativesCarousel()
        carousel.restore(error: "Couldn't load variants right now.")
        carousel.request(writer: { [one] in [one] }, onLoaded: {})
        XCTAssertNil(carousel.errorMessage)
        await settle(carousel)
    }

    func testAResetWhileARequestIsOutDiscardsWhatItBrings() async {
        let carousel = AlternativesCarousel()
        let gate = Gate()
        var loaded = 0
        carousel.request(writer: { [one] in await gate.wait(); return [one] }, onLoaded: { loaded += 1 })
        let request = carousel.currentRequest
        while !gate.isWaiting { await Task.yield() }

        carousel.reset()
        XCTAssertFalse(carousel.isGenerating, "the next question's screen must not show a spinner for the last one")
        gate.release()
        await request?.value

        XCTAssertTrue(carousel.alternatives.isEmpty)
        XCTAssertNil(carousel.errorMessage)
        XCTAssertEqual(loaded, 0)
    }

    func testASupersededRequestCannotOverwriteTheNewerOne() async {
        let carousel = AlternativesCarousel()
        let gate = Gate()
        carousel.request(writer: { [one] in await gate.wait(); return [one] }, onLoaded: {})
        let first = carousel.currentRequest
        while !gate.isWaiting { await Task.yield() }

        carousel.reset()
        carousel.request(writer: { [two] in [two] }, onLoaded: {})
        await settle(carousel)
        gate.release()
        await first?.value

        XCTAssertEqual(carousel.alternatives.map(\.text), ["Alternative two"])
    }

    func testResettingTheSessionAlsoForgetsHowManyWereRequested() {
        let carousel = AlternativesCarousel()
        carousel.noteRequest()
        carousel.noteRequest()
        XCTAssertEqual(carousel.requestsThisSession, 2)

        carousel.reset()
        XCTAssertEqual(carousel.requestsThisSession, 2, "a new question does not reset the session count")
        carousel.resetSession()
        XCTAssertEqual(carousel.requestsThisSession, 0)
    }

    // MARK: - Navigation

    func testTheCarouselCyclesThroughThePrimaryAndEveryAlternativeAndWraps() {
        let carousel = AlternativesCarousel()
        carousel.restore(alternatives: [one, two])

        XCTAssertTrue(carousel.cycleNext()); XCTAssertEqual(carousel.selectedIndex, 1)
        XCTAssertTrue(carousel.cycleNext()); XCTAssertEqual(carousel.selectedIndex, 2)
        XCTAssertTrue(carousel.cycleNext()); XCTAssertEqual(carousel.selectedIndex, 0)
        XCTAssertTrue(carousel.cyclePrevious()); XCTAssertEqual(carousel.selectedIndex, 2)
        XCTAssertTrue(carousel.cyclePrevious()); XCTAssertEqual(carousel.selectedIndex, 1)
    }

    func testAnEmptyCarouselHasNowhereToGo() {
        let carousel = AlternativesCarousel()
        XCTAssertFalse(carousel.cycleNext())
        XCTAssertFalse(carousel.cyclePrevious())
        XCTAssertEqual(carousel.selectedIndex, 0)
    }

    func testTheSelectedAnswerIsThePrimaryOrTheChosenAlternative() {
        let carousel = AlternativesCarousel()
        carousel.restore(alternatives: [one, two])

        XCTAssertEqual(carousel.selectedResponse(primary: primary)?.text, "The primary answer.")
        carousel.cycleNext()
        XCTAssertEqual(carousel.selectedResponse(primary: primary)?.text, "Alternative one")
        carousel.cycleNext()
        XCTAssertEqual(carousel.selectedResponse(primary: primary)?.text, "Alternative two")
    }

    func testAnOutOfRangeSelectionShowsNothingRatherThanTheWrongAnswer() {
        let carousel = AlternativesCarousel()
        carousel.restore(alternatives: [one], selectedIndex: 5)
        XCTAssertNil(carousel.selectedResponse(primary: primary))
    }

    func testReturningToThePrimaryResetsTheSelection() {
        let carousel = AlternativesCarousel()
        carousel.restore(alternatives: [one], selectedIndex: 1)
        carousel.showPrimary()
        XCTAssertEqual(carousel.selectedIndex, 0)
        XCTAssertEqual(carousel.alternatives.count, 1, "the alternatives stay; only the selection moves")
    }

    // MARK: - The model's reply

    func testTheBatchPromptAsksForTwoResponsesSeparatedByDashes() {
        let prompt = AlternativeBatch.prompt(base: "BASE PROMPT")
        XCTAssertTrue(prompt.hasPrefix("BASE PROMPT"))
        XCTAssertTrue(prompt.contains("separated by ---"))
        XCTAssertTrue(prompt.contains("Do not number them"))
    }

    func testTwoDistinctAnswersAreBothKept() {
        let a = "My instinct is to protect people before I protect the deployment, so I would tell the team exactly what I see."
        let b = "I try to make this boring before it happens, so the pipeline pauses itself and returns to the previous release."
        let kept = AlternativeBatch.distinct(in: "\(a)\n---\n\(b)", comparedWith: "A completely unrelated primary answer about something else entirely.")
        XCTAssertEqual(kept, [a, b])
    }

    func testTheOnScreenAnswerIsNeverOfferedBack() {
        let primary = "When a deploy starts failing health checks I stop the rollout, roll back the failed batch and tell the team."
        let other = "I would rather make failure boring: automatic rollback, a canary stage, and a pipeline that pauses itself."
        let kept = AlternativeBatch.distinct(in: "\(primary)\n---\n\(other)", comparedWith: primary)
        XCTAssertEqual(kept, [other])
    }

    func testAShortPrimaryIsNotUsedAsAYardstick() {
        let kept = AlternativeBatch.distinct(
            in: "A reasonably long first alternative answer here.\n---\nA second and different alternative answer that is long enough.",
            comparedWith: "Short.")
        XCTAssertEqual(kept.count, 2)
    }
}
