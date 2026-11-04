import XCTest
@testable import MeetingFlow

@MainActor
final class ResponseTestHarnessAdmissionTests: XCTestCase {
    func testExplicitEvaluationUsesItsInjectedTransportInOnRequestMode() throws {
        let key = ReplyMode.defaultsKey
        let savedMode = UserDefaults.standard.object(forKey: key)
        let profiles = ProfileManager.shared
        let original = profiles.activeProfile.id
        let profile = UserProfile(profileName: "Harness admission fixture", meetingType: .meeting, length: .concise,
            extraContext: "The staged rollback test took exactly 72 seconds.")
        let billing = BillableSubscription()
        let context = ConversationContextManager.shared
        let history = context.history
        defer {
            UserDefaults.standard.set(savedMode, forKey: key)
            profiles.setActiveProfile(id: original)
            profiles.deleteProfile(id: profile.id)
            context.restoreHistory(history)
            billing.restore()
        }
        UserDefaults.standard.set(ReplyMode.onRequest.rawValue, forKey: key)
        context.clear()
        let text = "The staged rollback test took exactly 72 seconds. That is the measured duration from the supplied test record."
        let transport = ScriptedAnswerTransport(streams: [[.token(text), .completed(cleanly: true, usage: nil, ttftMs: 1)]])
        let manager = ResponseManager(transport: transport)
        let harness = ResponseTestHarness(responseManager: manager, requestTimeoutSeconds: 0.5, maxRetries: 1, minRequestIntervalSeconds: 0)
        let completed = expectation(description: "Explicit evaluation completes")
        var result: ResponseTestResult?
        harness.executeTest(profile: profile, question: "How long did the staged rollback test take?",
                            questionCategory: .technical, modelOverride: .gpt6Luna) { value, _ in
            result = value
            completed.fulfill()
        }
        wait(for: [completed], timeout: 3)
        XCTAssertEqual(transport.count(.stream), 1)
        XCTAssertEqual(result?.response, text)
        XCTAssertEqual(ReplyMode.current, .onRequest, "Evaluation must preserve the user's reply preference")
    }
}
