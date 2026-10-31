import XCTest
@testable import MeetingFlow

/// The user prompt has one source: the shared core's `ContextManager`. Every live
/// prompt already comes from it, so a prompt asked for without a policy must too,
/// and Swift must keep no second assembler a core-only edit would skip.
@MainActor
final class UserPromptSourceTests: XCTestCase {

    func testAPromptNeedsNoPolicyToCarryTheResponseMode() {
        let manager = ConversationContextManager.shared
        manager.clear()
        defer { manager.clear() }
        let turn = ConversationTurn(
            speaker: .interviewer,
            text: "How does a hash map work?",
            confidence: 0.95,
            questionCategory: .technical,
            utteranceIntent: .question
        )

        let prompt = manager.buildPrompt(for: turn)

        XCTAssertTrue(prompt.contains("CURRENT RESPONSE MODE:"), "the core always states the response mode; a policy-less prompt skipped it")
        XCTAssertTrue(prompt.contains("How does a hash map work?"))
    }

    func testMacKeepsNoSecondCopyOfTheUserPromptBuilder() throws {
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/MeetingFlow/Services/AI/ConversationContextManager.swift"),
            encoding: .utf8
        )
        for builder in [
            "buildHistorySection", "assembleHistorySections", "buildAdaptiveSection", "buildPinnedSection",
            "buildScreenContextSection", "punctuateUtterance", "promptLeadIn", "promptReplyCue",
        ] {
            XCTAssertFalse(source.contains("func \(builder)("), "Swift still defines its own \(builder); the core owns the user prompt")
        }
    }
}
