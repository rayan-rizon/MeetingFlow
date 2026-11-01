import Foundation

/// What the Solution tab shows for a solution, and what it leaves out, decided
/// from the solution alone: a part left blank is not shown, and a solution with
/// no approach and no code says so instead of showing an empty tab.
struct SolutionSections {
    struct Badge: Equatable {
        enum Tone: Equatable {
            case time, space
            /// Every example the model traced matched.
            case allPass
            case someFail
        }

        let label: String
        let value: String
        let tone: Tone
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
        edgeCases = solution.edgeCases
        explanation = solution.explanation.nilIfEmpty
        isEmpty = solution.approach.isEmpty && solution.code.isEmpty && !isStreaming
    }

    /// Whether the "checked on the examples / edge cases" block has anything to list.
    var showsChecks: Bool { !checks.isEmpty || !edgeCases.isEmpty }

    private static func badges(for solution: CodeSolution) -> [Badge] {
        var badges: [Badge] = []
        if !solution.timeComplexity.isEmpty {
            badges.append(Badge(label: "TIME", value: solution.timeComplexity, tone: .time))
        }
        if !solution.spaceComplexity.isEmpty {
            badges.append(Badge(label: "SPACE", value: solution.spaceComplexity, tone: .space))
        }
        if !solution.checks.isEmpty {
            let passing = solution.passingCheckCount
            badges.append(Badge(
                label: "EXAMPLES",
                value: "\(passing)/\(solution.checks.count) pass",
                tone: passing == solution.checks.count ? .allPass : .someFail
            ))
        }
        return badges
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
