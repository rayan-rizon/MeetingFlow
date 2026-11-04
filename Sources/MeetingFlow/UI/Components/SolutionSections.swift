import Foundation
import MeetingFlowCore

/// What the Solution tab shows for a solution, and what it leaves out, decided
/// from the solution alone: a part left blank is not shown, and a solution with
/// no approach and no code says so instead of showing an empty tab.
struct SolutionSections {
    struct Badge: Equatable {
        enum Tone: Equatable {
            case time, space
            /// Every example matched, when it was run.
            case allPass
            case someFail
            /// The model's own hand trace: neutral, because nothing ran.
            case traced
        }

        let label: String
        let value: String
        let tone: Tone
        /// What the badge means, in plain words, for the tooltip and VoiceOver.
        var help: String = ""
    }

    /// What to say out loud: it leads the tab.
    let approach: String?
    let badges: [Badge]
    /// For a bug fix: what changed in the user's code.
    let changes: String?
    let code: String?
    /// The language the code is written in, for its highlighting.
    let language: String
    /// Still arriving from the model: the code shows a caret and an empty solution is not final.
    let isStreaming: Bool
    let checks: [String]
    /// What ran the examples ("Ran with Python 3.12.4"), or nil when the checks
    /// are only the model's own hand trace.
    let verifiedBy: String?
    /// Each example that was run, split into call / got / expected. Empty when nothing ran.
    let examples: [MeetingFlowCore.ExampleResult]
    let edgeCases: [String]
    let explanation: String?
    /// Neither an approach nor code, and nothing still streaming in.
    let isEmpty: Bool

    init(_ solution: CodeSolution, isStreaming: Bool) {
        approach = solution.approach.nilIfEmpty
        badges = Self.badges(for: solution)
        changes = solution.changes.nilIfEmpty
        code = solution.code.nilIfEmpty
        language = solution.language
        self.isStreaming = isStreaming
        checks = solution.checks
        verifiedBy = solution.verifiedBy.nilIfEmpty
        examples = MeetingFlowCore.codeSolutionExampleResults(solution: solution.toRust())
        edgeCases = solution.edgeCases
        explanation = solution.explanation.nilIfEmpty
        isEmpty = solution.approach.isEmpty && solution.code.isEmpty && !isStreaming
    }

    /// Whether the "checked on the examples / edge cases" block has anything to list.
    var showsChecks: Bool { !checks.isEmpty || !edgeCases.isEmpty }

    /// What ran the examples, without the lead-in: "Python 3.12.4".
    var toolchain: String? {
        verifiedBy?.replacingOccurrences(of: "Ran with ", with: "")
    }

    /// Examples that did not come out right (a wrong value, an error, or a run
    /// that went wrong). A reordered result is a warning, not a failure.
    var failedExampleCount: Int {
        examples.filter { $0.outcome == .failed || $0.outcome == .problem }.count
    }

    private static func badges(for solution: CodeSolution) -> [Badge] {
        var badges: [Badge] = []
        if !solution.timeComplexity.isEmpty {
            badges.append(Badge(
                label: "Time", value: solution.timeComplexity, tone: .time,
                help: "Time complexity: how the running time grows as the input size n grows"))
        }
        if !solution.spaceComplexity.isEmpty {
            badges.append(Badge(
                label: "Memory", value: solution.spaceComplexity, tone: .space,
                help: "Space complexity: how much extra memory the code uses as the input size n grows"))
        }
        if !solution.checks.isEmpty {
            let passing = solution.passingCheckCount
            let total = solution.checks.count
            // Plain words for what ran; "by AI" and a neutral colour for what
            // only the model says. Green must mean the code produced the right answer.
            if solution.verifiedBy.isEmpty {
                badges.append(Badge(
                    label: "Examples", value: "\(passing)/\(total) by AI", tone: .traced,
                    help: "The AI worked through these examples by hand. The code was not run."))
            } else {
                badges.append(Badge(
                    label: "Examples", value: "\(passing)/\(total) passed",
                    tone: passing == total ? .allPass : .someFail,
                    help: passing == total
                        ? "The code was run on the examples from the screen and every one matched."
                        : "The code was run on the examples from the screen and some did not match."))
            }
        }
        return badges
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
