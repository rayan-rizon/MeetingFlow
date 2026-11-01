import XCTest
@testable import MeetingFlow
import MeetingFlowCore

/// The merged capture pipeline: one overlay, a stack, history, follow-ups and
/// the coding upgrades (streamed solutions, checks, fixes, typing mode).
@MainActor
final class UnifiedCaptureTests: XCTestCase {

    private var vm: ScreenCaptureViewModel { .shared }

    override func setUp() async throws {
        UserDefaults.standard.removeObject(forKey: CodingLanguagePreference.defaultsKey)
    }

    override func tearDown() async throws {
        UserDefaults.standard.removeObject(forKey: CodingLanguagePreference.defaultsKey)
        vm.dismiss()
    }

    // MARK: - Solutions

    func testASolvedProblemShowsItsChecksAndOffersTheCodingFollowUps() {
        vm.debugSeedSample(kind: "code", typing: false, withNote: false)
        let solution = try? XCTUnwrap(vm.solution)
        XCTAssertEqual(solution?.checks.count, 2)
        XCTAssertEqual(solution?.passingCheckCount, 2)
        XCTAssertEqual(solution?.edgeCases.count, 3)
        XCTAssertTrue(solution?.code.hasPrefix("class Solution:") ?? false)
        XCTAssertEqual(vm.selectedTab, .solution)
        XCTAssertEqual(vm.followUpActions.first, .optimize)
        XCTAssertTrue(vm.followUpActions.contains(.dryRun))
        XCTAssertFalse(vm.isDebugging)
    }

    func testABugFixMarksTheLinesThatChanged() {
        vm.debugSeedSample(kind: "fix", typing: false, withNote: false)
        XCTAssertTrue(vm.isDebugging, "an error with its code on screen is a fix, not a fresh problem")
        XCTAssertEqual(vm.visibleTabs, [.screen, .solution])
        // `for value in values:` and `total += value` are new; the rest is the user's code.
        XCTAssertEqual(vm.changedSolutionLines, [3, 4])
        XCTAssertFalse(vm.solution?.changes.isEmpty ?? true)
    }

    func testChartsDiagramsAndReportsAreReadAsTheirOwnKindsWithMeetingFollowUps() {
        for (sample, kind) in [("chart", MeetingFlow.ScreenKind.chart), ("diagram", .diagram), ("report", .report)] {
            vm.debugSeedSample(kind: sample, typing: false, withNote: false)
            XCTAssertEqual(vm.screenAnalysis?.kind, kind)
            XCTAssertEqual(vm.visibleTabs, [.screen], "\(sample) must not offer an empty Solution tab")
            XCTAssertFalse(vm.screenAnalysis?.say.isEmpty ?? true, "\(sample) should carry something to say")
            XCTAssertEqual(vm.followUpActions.first, .talkingPoints)
            XCTAssertFalse(vm.followUpActions.contains(where: \.producesCode))
        }
        vm.debugSeedSample(kind: "diagram", typing: false, withNote: false)
        XCTAssertEqual(vm.screenAnalysis?.keyPoints.count, 5, "a five-step flow must not be cut at four")
    }

    // MARK: - History

    func testPagingBackShowsTheEarlierCaptureWithoutReReadingIt() {
        vm.debugSeedSample(kind: "chart", typing: false, withNote: false)
        vm.debugSeedSample(kind: "code", typing: false, withNote: false)
        XCTAssertEqual(vm.screenAnalysis?.kind, .code)
        XCTAssertTrue(vm.hasPreviousCapture)

        vm.showPreviousCapture()
        XCTAssertEqual(vm.screenAnalysis?.kind, .chart)
        XCTAssertNil(vm.solution)
        XCTAssertEqual(vm.selectedTab, .screen, "a chart has no Solution tab to stay on")

        vm.showNextCapture()
        XCTAssertEqual(vm.screenAnalysis?.kind, .code)
        XCTAssertNotNil(vm.solution)
    }

    func testHistoryIsBounded() {
        for _ in 0..<(ScreenCaptureViewModel.maximumRecords + 3) {
            vm.debugSeedSample(kind: "report", typing: false, withNote: false)
        }
        XCTAssertEqual(vm.records.count, ScreenCaptureViewModel.maximumRecords)
        XCTAssertEqual(vm.currentIndex, ScreenCaptureViewModel.maximumRecords - 1)
    }

    // MARK: - Typing mode

    func testTypingModeStepsLinesAndStopsAtTheEnds() {
        vm.debugSeedSample(kind: "fix", typing: true, withNote: false)
        XCTAssertTrue(vm.isTypingMode)
        let lineCount = vm.solution?.code.components(separatedBy: "\n").count ?? 0
        vm.typingLine = 0
        vm.scroll(by: -1)
        XCTAssertEqual(vm.typingLine, 0)
        for _ in 0..<20 { vm.scroll(by: 1) }
        XCTAssertEqual(vm.typingLine, lineCount - 1)
    }

    func testTypingModeNeedsASolution() {
        vm.debugSeedSample(kind: "chart", typing: false, withNote: false)
        vm.toggleTypingMode()
        XCTAssertFalse(vm.isTypingMode)
    }

    // MARK: - Language

    func testAutoFollowsTheScreenAndAPreferenceOverridesIt() {
        vm.debugSeedSample(kind: "code", typing: false, withNote: false)
        XCTAssertEqual(vm.solutionLanguage, "Python")
        CodingLanguagePreference.current = "Java"
        XCTAssertEqual(vm.solutionLanguage, "Java")
        vm.debugSeedSample(kind: "fix", typing: false, withNote: false)
        XCTAssertEqual(vm.solutionLanguage, "Python", "a fix stays in the code's own language")
    }

    // MARK: - Stack

    func testTheStackCombinesShotsIntoOneNumberedSheet() throws {
        let image = try XCTUnwrap(Self.solidImage(width: 300, height: 120))
        let sheet = try XCTUnwrap(AreaCaptureService.combinedImage([image, image, image]))
        XCTAssertEqual(sheet.width, 300 + 48)
        XCTAssertEqual(sheet.height, 120 * 3 + 24 * 4)
    }

    func testTheStackedPromptTellsTheModelToReadThemAsOne() {
        XCTAssertTrue(MeetingFlowCore.buildScreenInsightPromptFor(imageCount: 3).contains("read them as one"))
        XCTAssertEqual(MeetingFlowCore.buildScreenInsightPromptFor(imageCount: 1), MeetingFlowCore.buildScreenInsightPrompt())
    }

    // MARK: - Billing

    func testRequestsAreGatedWhenThePlanHasNoVision() {
        // With no plan loaded (tests never sign in) the plan has no vision, so
        // nothing billable may be sent — the reason must say why.
        guard !SubscriptionService.shared.canUseVision else { return }
        XCTAssertNotNil(CaptureBilling.blockReason(for: .vision))
        XCTAssertNotNil(CaptureBilling.blockReason(for: .text))
    }

    func testFollowUpNotesReserveLessThanSolutions() {
        let note = MeetingFlowCore.captureFollowUpMaxOutputTokens(action: .talkingPoints)
        let code = MeetingFlowCore.captureFollowUpMaxOutputTokens(action: .optimize)
        XCTAssertLessThan(note, code)
        XCTAssertLessThanOrEqual(Int(code), CodeAnalysisService.solutionMaxOutputTokens)
        // The proxy clamps at 2,048 — asking for more would only reserve more.
        XCTAssertLessThanOrEqual(CodeAnalysisService.visionMaxOutputTokens, 2_048)
    }

    // MARK: - Lexer

    func testTheLexerColoursWithoutLosingAnyText() {
        let lines = ["def f(x):  # comment", "    return \"a\" + 'b' * 3", "/* not python */"]
        let highlighted = CodeLexer(language: CodeLanguage(name: "Python")).highlight(CodeLines(lines: lines))
        XCTAssertEqual(highlighted.map { String($0.characters) }, lines)
        let sql = CodeLexer(language: CodeLanguage(name: "SQL")).highlight(CodeLines(lines: ["SELECT name FROM users -- all"]))
        XCTAssertEqual(String(sql[0].characters), "SELECT name FROM users -- all")
        // Blank lines still render a row.
        XCTAssertEqual(String(CodeLexer(language: CodeLanguage(name: "go")).highlight(CodeLines(lines: [""]))[0].characters), " ")
    }

    // MARK: - Helpers

    private static func solidImage(width: Int, height: Int) -> CGImage? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
