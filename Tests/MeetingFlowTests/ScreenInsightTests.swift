import XCTest
@testable import MeetingFlow
import MeetingFlowCore

/// Covers the screen-capture pipeline after it stopped being a coding-problem
/// pipeline: the kind taxonomy, what the panel and the report show for a
/// non-code screen, and the two places where a billable call is decided.
@MainActor
final class ScreenInsightTests: XCTestCase {

    // MARK: - Fixtures

    private func analyse(_ response: String) -> MeetingFlow.ScreenAnalysis {
        MeetingFlowCore.parseScreenInsightResponse(response: response).toSwift()
    }

    private let slideResponse = """
    KIND: slide
    HEADLINE: Q3 revenue grew 40% on enterprise expansion
    POINTS:
    - Q3 revenue $4.2M, up from $3.0M in Q2
    - Enterprise seats grew 62%, self-serve flat
    ASK: Was that growth new logos or expansion in existing accounts?
    WATCH: Self-serve being flat is never mentioned on the slide
    """

    private let solvableCodeResponse = """
    KIND: code
    HEADLINE: Two-sum problem open in the editor
    POINTS:
    - Array length up to 10^4
    ASK: none
    WATCH: none
    TYPE: algorithm
    PROBLEM: Find two numbers in an array that sum to a target.
    LANGUAGE: Python
    CONSTRAINTS: 2 <= nums.length <= 10^4
    CODE:
    def two_sum(nums, target):
        pass
    """

    // MARK: - Kind taxonomy reaches Swift intact

    func testSlideIsReadAsASlideNotAsAbsentCode() {
        let analysis = analyse(slideResponse)
        XCTAssertEqual(analysis.kind, .slide)
        XCTAssertEqual(analysis.keyPoints.count, 2)
        XCTAssertTrue(analysis.keyPoints[0].contains("$4.2M"))
        XCTAssertFalse(analysis.ask.isEmpty)
        XCTAssertTrue(analysis.hasInsight)
    }

    func testEveryKindCarriesALabelAndAnIconAcrossTheBridge() {
        for kind in MeetingFlow.ScreenKind.allCases {
            XCTAssertFalse(kind.displayName.isEmpty, "\(kind) has no label")
            XCTAssertFalse(kind.icon.isEmpty, "\(kind) has no icon")
        }
    }

    // MARK: - Where money gets spent

    func testASlideNeverTriggersTheSecondBillableCall() {
        XCTAssertFalse(analyse(slideResponse).warrantsSolutionCall)
    }

    func testASolvableCodeScreenDoesTriggerIt() {
        XCTAssertTrue(analyse(solvableCodeResponse).warrantsSolutionCall)
    }

    func testCodeWithNoQuestionAttachedDoesNotSpendASolutionCall() {
        // Someone walking the room through a source file. There is code, there
        // is no problem posed, and the old gate would have paid for a full
        // solution request to be told "none".
        let analysis = analyse("""
        KIND: code
        HEADLINE: Auth middleware being walked through
        POINTS:
        - Token refresh runs on every request
        ASK: none
        WATCH: none
        TYPE: general
        PROBLEM: none
        LANGUAGE: Go
        CONSTRAINTS: none
        CODE:
        func Refresh(t Token) error { return nil }
        """)
        XCTAssertTrue(analysis.code.containsCode)
        XCTAssertFalse(analysis.warrantsSolutionCall)
    }

    // MARK: - Panel affordances

    func testSolutionTabIsOfferedOnlyWhenThereIsSomethingToSolve() {
        let vm = ScreenCaptureViewModel.shared

        vm.screenAnalysis = analyse(slideResponse)
        XCTAssertEqual(vm.visibleTabs, [.screen], "a slide must not show an always-empty Solution tab")

        vm.screenAnalysis = analyse(solvableCodeResponse)
        XCTAssertEqual(vm.visibleTabs, [.screen, .solution])

        vm.screenAnalysis = nil
    }

    func testAnalysisResultIsNilForNonCodeScreens() {
        let vm = ScreenCaptureViewModel.shared
        vm.screenAnalysis = analyse(slideResponse)
        XCTAssertNil(vm.analysisResult, "code-shaped views must not render for a slide")
        vm.screenAnalysis = nil
    }

    // MARK: - Status copy

    func testStatusReportsWhatWasReadRatherThanAGenericDone() {
        XCTAssertEqual(
            ScreenCaptureViewModel.completionStatus(for: analyse(slideResponse)),
            "Slide read"
        )
        XCTAssertEqual(
            ScreenCaptureViewModel.completionStatus(for: analyse(solvableCodeResponse)),
            "Answer ready"
        )
    }

    func testAnUnreadableScreenDoesNotReportSuccess() {
        // The failure that used to be invisible: a blank or illegible window
        // came back looking exactly like a screen the model understood.
        let blank = analyse("KIND: other\nHEADLINE: none\nPOINTS:\nASK: none\nWATCH: none")
        XCTAssertFalse(blank.hasInsight)
        XCTAssertEqual(ScreenCaptureViewModel.completionStatus(for: blank), "Couldn't read that")
    }

    // MARK: - Session report

    func testReportRecordsWhatTheScreenSaidForANonCodeCapture() {
        let text = ScreenCaptureViewModel.reportText(for: analyse(slideResponse))
        XCTAssertTrue(text.contains("Q3 revenue grew 40%"))
        XCTAssertTrue(text.contains("$4.2M"))
        XCTAssertTrue(text.contains("Watch:"))
    }

    func testReportPrefersTheProblemStatementForACodeCapture() {
        let text = ScreenCaptureViewModel.reportText(for: analyse(solvableCodeResponse))
        XCTAssertEqual(text, "Find two numbers in an array that sum to a target.")
    }

    // MARK: - Context handed to the answer model

    func testScreenContextCarriesTheNumbersNotJustADescription() {
        let context = analyse(slideResponse).screenContext
        // The answer model should be able to quote the figures rather than say
        // that a revenue chart is on screen.
        XCTAssertTrue(context.contains("$4.2M"))
        XCTAssertTrue(context.contains("62%"))
    }

    func testScreenContextPromptNoLongerAssumesAnInterview() {
        let cm = ConversationContextManager.shared
        cm.clear()
        cm.invalidateSystemPromptCache()
        cm.screenContext = "Q3 revenue $4.2M, up from $3.0M"

        let turn = ConversationTurn(
            speaker: .interviewer,
            text: "How did Q3 go?",
            confidence: 0.95,
            questionCategory: .behavioral,
            utteranceIntent: .question
        )
        let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: ProfileManager.shared.activeProfile)
        let prompt = cm.buildPrompt(for: turn, policy: policy)

        XCTAssertTrue(prompt.contains("SHARED SCREEN"))
        XCTAssertFalse(
            prompt.contains("The interviewer is currently showing"),
            "the shared-screen section is used in every meeting type, not only interviews"
        )
        cm.screenContext = ""
        cm.clear()
    }
}
