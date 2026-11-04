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
        var verifiedBy = ""

        var solution: CodeSolution {
            var solution = CodeSolution(
                code: code, language: "Python", explanation: explanation,
                timeComplexity: time, spaceComplexity: space, approach: approach
            )
            solution.checks = checks
            solution.edgeCases = edgeCases
            solution.changes = changes
            solution.verifiedBy = verifiedBy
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
        XCTAssertEqual(full.badges.map(\.label), ["Time", "Memory", "Examples"])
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

    /// Label, value and tone: the words the panel shows, without the tooltip.
    private func shown(_ badges: [SolutionSections.Badge]) -> [String] {
        badges.map { "\($0.label)|\($0.value)|\($0.tone)" }
    }

    func testTheComplexityBadgesAppearOnlyForTheOnesThatWereGiven() {
        XCTAssertEqual(shown(sections(Fixture(time: "O(n)")).badges), ["Time|O(n)|time"])
        XCTAssertEqual(shown(sections(Fixture(space: "O(1)")).badges), ["Memory|O(1)|space"])
    }

    func testEveryBadgeExplainsItselfInPlainWords() {
        let all = sections(Fixture(time: "O(n)", space: "O(1)", checks: ["a ✓"])).badges
        XCTAssertEqual(all.count, 3)
        XCTAssertTrue(all.allSatisfy { !$0.help.isEmpty }, "a badge nobody can read needs a tooltip")
        XCTAssertTrue(all[0].help.contains("time"), all[0].help)
        XCTAssertTrue(all[1].help.contains("memory"), all[1].help)
    }

    func testTheExamplesBadgeCountsTheChecksThatPassed() {
        let allPass = sections(Fixture(checks: ["a ✓", "b ✓"])).badges
        XCTAssertEqual(shown(allPass), ["Examples|2/2 by AI|traced"])

        let oneFails = sections(Fixture(checks: ["a ✓", "b ✗"])).badges
        XCTAssertEqual(shown(oneFails), ["Examples|1/2 by AI|traced"])

        let noneSaid = sections(Fixture(checks: ["traced a to 3"])).badges
        XCTAssertEqual(shown(noneSaid), ["Examples|0/1 by AI|traced"],
                       "a line that does not say it matched is not counted as a pass")
    }

    func testExamplesThatWereRunSaySoAndTheOthersStayNeutral() {
        let ran = sections(Fixture(checks: ["✓ f(1) → 3", "✗ f(2) → got 5, expected 4"], verifiedBy: "Ran with Python 3.12.4"))
        XCTAssertEqual(shown(ran.badges), ["Examples|1/2 passed|someFail"])
        XCTAssertEqual(ran.toolchain, "Python 3.12.4")
        XCTAssertEqual(ran.examples.map(\.outcome), [.passed, .failed])
        XCTAssertEqual(ran.examples[1].got, "5")
        XCTAssertEqual(ran.examples[1].expected, "4")
        XCTAssertEqual(ran.failedExampleCount, 1)

        let allGood = sections(Fixture(checks: ["✓ f(1) → 3"], verifiedBy: "Ran with Node 22.1.0"))
        XCTAssertEqual(shown(allGood.badges), ["Examples|1/1 passed|allPass"])

        let traced = sections(Fixture(checks: ["f(1) → 3 ✓"]))
        XCTAssertNil(traced.verifiedBy)
        XCTAssertNil(traced.toolchain)
        XCTAssertTrue(traced.examples.isEmpty, "a hand trace has no run results to split")
        XCTAssertEqual(traced.badges.first?.tone, .traced, "green is reserved for code that actually ran")
    }

    func testBadgesComeInTheOrderTimeMemoryExamples() {
        let all = sections(Fixture(time: "O(n)", space: "O(1)", checks: ["a ✓"])).badges
        XCTAssertEqual(all.map(\.label), ["Time", "Memory", "Examples"])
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
