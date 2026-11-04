import XCTest
@testable import MeetingFlow
import MeetingFlowCore

/// Screen readings and code solutions reach the model through `AnswerTransport`, so the
/// billing gate, the image request and the streamed solution can be proven without one.
@MainActor
final class CodeAnalysisTransportTests: XCTestCase {
    private var billing: BillableSubscription!

    override func setUp() async throws {
        billing = BillableSubscription()
        // Each test is its own first capture, not the second one inside a cooldown.
        SubscriptionService.shared.resetCaptureCooldown()
    }

    override func tearDown() async throws {
        billing.restore()
    }

    private let twoSum = CodeAnalysisResult(
        containsCode: true, screenContext: "Two sum on a whiteboard",
        problemStatement: "Find two numbers that add up to the target", extractedCode: "",
        language: "Python", problemType: MeetingFlow.CodeProblemType.algorithm, constraints: "")

    func testAScreenReadingIsOneImageRequestAndTheReplyIsParsed() async throws {
        let reply = "KIND: code\nHEADLINE: Two sum on a whiteboard\nPROBLEM: Find two numbers that add up to the target\nLANGUAGE: Python"
        let transport = ScriptedAnswerTransport(imageReply: reply)
        let service = CodeAnalysisService(transport: transport)

        let reading = try await service.analyzeScreenshot(imageBase64: "AAAA", imageCount: 2, precomputedSignature: nil)

        XCTAssertEqual(reading.headline, "Two sum on a whiteboard")
        XCTAssertEqual(transport.count(.image), 1)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.prompt, MeetingFlowCore.buildScreenInsightPromptFor(imageCount: 2), "stacked shots are read as one")
        XCTAssertEqual(request.imageBase64, "AAAA")
        XCTAssertEqual(request.maxOutputTokens, CodeAnalysisService.visionMaxOutputTokens)
    }

    func testAnEmptyReadingIsAskedForOnceMoreWithAPromptThatSaysWhatWentWrong() async throws {
        let good = "KIND: chart\nHEADLINE: Signups fell after the pricing change\nPOINTS:\n- 860 in week 14"
        let transport = ScriptedAnswerTransport(imageReplies: ["I'm sorry, but I can't help with that.", good])
        let service = CodeAnalysisService(transport: transport)
        var told = 0

        let reading = try await service.analyzeScreenshot(imageBase64: "AAAA", precomputedSignature: nil, onRetry: { told += 1 })

        XCTAssertEqual(reading.headline, "Signups fell after the pricing change")
        XCTAssertEqual(transport.count(.image), 2)
        XCTAssertEqual(transport.requests.last?.prompt, MeetingFlowCore.buildScreenInsightRetryPrompt(imageCount: 1))
        XCTAssertEqual(told, 1, "the panel says it is trying again")
    }

    func testASecondEmptyReadingStopsThereInsteadOfLooping() async throws {
        let transport = ScriptedAnswerTransport(imageReply: "I can't help with that.")
        let service = CodeAnalysisService(transport: transport)

        let reading = try await service.analyzeScreenshot(imageBase64: "AAAA", precomputedSignature: nil)

        XCTAssertFalse(reading.hasInsight)
        XCTAssertEqual(transport.count(.image), 2, "one retry, never more")
    }

    func testAGoodFirstReadingIsNeverRetried() async throws {
        let transport = ScriptedAnswerTransport(imageReply: "KIND: code\nHEADLINE: Two sum\nPROBLEM: Find two numbers\nLANGUAGE: Python")
        let service = CodeAnalysisService(transport: transport)
        _ = try await service.analyzeScreenshot(imageBase64: "AAAA", precomputedSignature: nil)
        XCTAssertEqual(transport.count(.image), 1)
    }

    func testNothingIsSentWhileThePlanCannotUseVision() async {
        billing.close()
        let transport = ScriptedAnswerTransport()
        let service = CodeAnalysisService(transport: transport)

        do {
            _ = try await service.analyzeScreenshot(imageBase64: "AAAA", precomputedSignature: nil)
            XCTFail("a request with no plan must be refused")
        } catch CodeAnalysisService.CaptureRequestError.blocked {
            // expected: the reason is shown to the user
        } catch {
            XCTFail("unexpected error: \(error)")
        }
        XCTAssertTrue(transport.requests.isEmpty, "the billing gate comes before the network")
    }

    func testASolutionStreamsOnTheUsersModelWithoutAdaptiveSwitching() async throws {
        let tokens = ["```python\n", "def two_sum(nums, target):\n", "    seen = {}\n", "```"]
        let transport = ScriptedAnswerTransport(streams: [
            tokens.map { .token($0) } + [.completed(cleanly: true, usage: nil, ttftMs: 50)],
        ])
        let service = CodeAnalysisService(transport: transport)
        var partials = 0

        let solution = try await service.streamSolution(for: twoSum, language: "Python") { _ in partials += 1 }

        XCTAssertEqual(solution, CodeAnalysisService.parseSolution(tokens.joined(), language: "Python"))
        XCTAssertGreaterThanOrEqual(partials, 1, "the code grows on screen while it streams")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.kind, .stream)
        XCTAssertEqual(request.model, SubscriptionService.shared.selectedAnswerModel, "a solution follows the model the user picked")
        XCTAssertEqual(request.useAdaptiveModel, false, "a code answer is never silently moved to a cheaper model")
        XCTAssertEqual(request.maxOutputTokens, CodeAnalysisService.solutionMaxOutputTokens)
    }

    func testAFailedStreamSurfacesTheErrorInsteadOfAPartialSolution() async {
        struct Boom: Error {}
        let transport = ScriptedAnswerTransport(streamError: Boom())
        let service = CodeAnalysisService(transport: transport)

        do {
            _ = try await service.streamSolution(for: twoSum, language: "Python") { _ in }
            XCTFail("the stream failed; the caller must hear about it")
        } catch is Boom {
            // expected
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }
}
