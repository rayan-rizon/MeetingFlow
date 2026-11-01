import XCTest
@testable import MeetingFlow

/// What the Solution tab shows for a solution, and what it leaves out.
///
/// These rules sat in the middle of a 79-line view builder as a dozen `if`s, so
/// the only way to check one was to render the panel.
final class SolutionSectionsTests: XCTestCase {

    /// A solution with only the parts a test names; the rest are blank.
    private struct Fixture {
        var approach = ""
        var code = ""
        var explanation = ""
        var time = ""
        var space = ""
        var checks: [String] = []
        var edgeCases: [String] = []
        var changes = ""

        var solution: CodeSolution {
            var solution = CodeSolution(
                code: code, language: "Python", explanation: explanation,
                timeComplexity: time, spaceComplexity: space, approach: approach
            )
            solution.checks = checks
            solution.edgeCases = edgeCases
            solution.changes = changes
            return solution
        }
    }

    private func sections(_ fixture: Fixture, streaming: Bool = false) -> SolutionSections {
        SolutionSections(fixture.solution, isStreaming: streaming)
    }

    // MARK: What is shown

    func testAFullSolutionShowsEverythingItHas() {
        let full = sections(Fixture(
            approach: "Hash the complements.", code: "return x", explanation: "One pass.",
            time: "O(n)", space: "O(n)", checks: ["[2,7] → [0,1] ✓"], edgeCases: ["empty input"], changes: "Fixed the loop."
        ))

        XCTAssertEqual(full.approach, "Hash the complements.")
        XCTAssertEqual(full.changes, "Fixed the loop.")
        XCTAssertEqual(full.code, "return x")
        XCTAssertEqual(full.checks, ["[2,7] → [0,1] ✓"])
        XCTAssertEqual(full.edgeCases, ["empty input"])
        XCTAssertEqual(full.explanation, "One pass.")
        XCTAssertEqual(full.badges.map(\.label), ["TIME", "SPACE", "EXAMPLES"])
        XCTAssertTrue(full.showsChecks)
        XCTAssertFalse(full.isEmpty)
    }

    func testTheModelCarriesWhatTheCodeNeedsToBeShown() {
        let streaming = sections(Fixture(code: "x"), streaming: true)
        XCTAssertEqual(streaming.language, "Python")
        XCTAssertTrue(streaming.isStreaming)
        XCTAssertFalse(sections(Fixture(code: "x")).isStreaming)
    }

    func testAPartLeftBlankIsLeftOut() {
        let onlyCode = sections(Fixture(code: "return x"))

        XCTAssertNil(onlyCode.approach)
        XCTAssertNil(onlyCode.changes)
        XCTAssertNil(onlyCode.explanation)
        XCTAssertEqual(onlyCode.code, "return x")
        XCTAssertEqual(onlyCode.badges, [])
        XCTAssertFalse(onlyCode.showsChecks)
    }

    // MARK: Badges

    func testTheComplexityBadgesAppearOnlyForTheOnesThatWereGiven() {
        XCTAssertEqual(sections(Fixture(time: "O(n)")).badges, [.init(label: "TIME", value: "O(n)", tone: .time)])
        XCTAssertEqual(sections(Fixture(space: "O(1)")).badges, [.init(label: "SPACE", value: "O(1)", tone: .space)])
    }

    func testTheExamplesBadgeCountsTheChecksThatPassed() {
        let allPass = sections(Fixture(checks: ["a ✓", "b ✓"])).badges
        XCTAssertEqual(allPass, [.init(label: "EXAMPLES", value: "2/2 pass", tone: .allPass)])

        let oneFails = sections(Fixture(checks: ["a ✓", "b ✗"])).badges
        XCTAssertEqual(oneFails, [.init(label: "EXAMPLES", value: "1/2 pass", tone: .someFail)])

        let noneSaid = sections(Fixture(checks: ["traced a to 3"])).badges
        XCTAssertEqual(noneSaid, [.init(label: "EXAMPLES", value: "0/1 pass", tone: .someFail)],
                       "a line that does not say it matched is not counted as a pass")
    }

    func testBadgesComeInTheOrderTimeSpaceExamples() {
        let all = sections(Fixture(time: "O(n)", space: "O(1)", checks: ["a ✓"])).badges
        XCTAssertEqual(all.map(\.label), ["TIME", "SPACE", "EXAMPLES"])
    }

    // MARK: Checks and edge cases

    func testTheChecksBlockShowsForEitherOfItsTwoLists() {
        XCTAssertTrue(sections(Fixture(checks: ["a ✓"])).showsChecks)
        XCTAssertTrue(sections(Fixture(edgeCases: ["empty"])).showsChecks)
        XCTAssertFalse(sections(Fixture()).showsChecks)
    }

    // MARK: Nothing to solve

    func testWithNeitherAnApproachNorCodeThereIsNothingToSolve() {
        XCTAssertTrue(sections(Fixture()).isEmpty)
        XCTAssertTrue(sections(Fixture(explanation: "Only prose.", time: "O(n)")).isEmpty,
                      "an explanation alone does not make it a solution")
    }

    func testAnApproachOrCodeIsEnoughToHaveSomethingToSolve() {
        XCTAssertFalse(sections(Fixture(approach: "Sort first.")).isEmpty)
        XCTAssertFalse(sections(Fixture(code: "x")).isEmpty)
    }

    func testWhileTheSolutionIsStillStreamingItIsNotYetEmpty() {
        XCTAssertFalse(sections(Fixture(), streaming: true).isEmpty)
    }
}
