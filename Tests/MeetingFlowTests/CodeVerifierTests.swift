import XCTest
@testable import MeetingFlow
import MeetingFlowCore

/// The examples on a solution are run for real, in a child process, and the
/// outcome decides what the Examples badge says. These need `python3`/`node`;
/// a Mac without one skips them, exactly as the app leaves the checks unverified.
final class CodeVerifierTests: XCTestCase {
    private func solution(_ language: String, _ code: String, tests: [String]) -> MeetingFlow.CodeSolution {
        MeetingFlow.CodeSolution(code: code, language: language, explanation: "", timeComplexity: "O(n)", spaceComplexity: "O(n)",
                     approach: "", edgeCases: [], checks: ["Example 1: ✓ (model's own trace)"], changes: "", tests: tests)
    }

    private let twoSum = "class Solution:\n    def twoSum(self, nums, target):\n        seen = {}\n        for i, n in enumerate(nums):\n            if target - n in seen:\n                return [seen[target - n], i]\n            seen[n] = i\n"

    func testACorrectSolutionIsRunAndTheBadgeCountsWhatRan() async throws {
        let verified = await CodeVerifier.verify(solution("Python", twoSum, tests: ["Solution().twoSum([2,7,11,15], 9) ==> [0, 1]", "Solution().twoSum([3,3], 6) ==> [0, 1]"]))
        try XCTSkipIf(verified.verifiedBy.isEmpty, "no python3 on this machine")
        XCTAssertTrue(verified.verifiedBy.hasPrefix("Ran with Python 3"), verified.verifiedBy)
        XCTAssertEqual(verified.checks.count, 2)
        XCTAssertEqual(verified.passingCheckCount, 2)
    }

    func testAWrongSolutionIsCaughtAndShowsBothValues() async throws {
        let wrong = "def f(x):\n    return x + 5\n"
        let verified = await CodeVerifier.verify(solution("Python", wrong, tests: ["f(1) ==> 3"]))
        try XCTSkipIf(verified.verifiedBy.isEmpty, "no python3 on this machine")
        XCTAssertEqual(verified.checks, ["✗ f(1) → got 6, expected 3"])
        XCTAssertEqual(verified.passingCheckCount, 0)
    }

    func testAnEndlessLoopIsStoppedWithinTheTimeLimit() async throws {
        let started = Date()
        let verified = await CodeVerifier.verify(solution("Python", "def f(x):\n    while True:\n        pass\n", tests: ["f(1) ==> 1"]))
        try XCTSkipIf(verified.verifiedBy.isEmpty, "no python3 on this machine")
        XCTAssertLessThan(Date().timeIntervalSince(started), 9)
        XCTAssertTrue(verified.checks.contains { $0.contains("Timed out") }, "\(verified.checks)")
    }

    func testCodeThatReachesOutsideIsNeverRun() async {
        let hostile = "import os\ndef f(x):\n    os.system('touch /tmp/mf-should-not-exist')\n    return 1\n"
        let marker = "/tmp/mf-should-not-exist"
        try? FileManager.default.removeItem(atPath: marker)
        let result = await CodeVerifier.verify(solution("Python", hostile, tests: ["f(1) ==> 1"]))
        XCTAssertTrue(result.verifiedBy.isEmpty, "refused code is left unverified")
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker))
    }

    func testAJavaScriptSolutionIsRunToo() async throws {
        let code = "function add(a, b) { return a + b; }\n"
        let verified = await CodeVerifier.verify(solution("JavaScript", code, tests: ["add(1, 2) ==> 3", "add(1, 2) ==> 4"]))
        try XCTSkipIf(verified.verifiedBy.isEmpty, "no node on this machine")
        XCTAssertEqual(verified.passingCheckCount, 1)
        XCTAssertTrue(verified.checks[1].hasPrefix("✗"))
    }

    func testALanguageWithoutAnInterpreterKeepsTheModelsOwnChecks() async {
        let java = solution("Java", "class A {}", tests: ["new A() ==> 1"])
        let result = await CodeVerifier.verify(java)
        XCTAssertEqual(result, java)
    }

    func testTurningTheSettingOffSkipsTheRun() async {
        let saved = CodeVerifier.isEnabled
        defer { CodeVerifier.isEnabled = saved }
        CodeVerifier.isEnabled = false
        let original = solution("Python", twoSum, tests: ["Solution().twoSum([3,3], 6) ==> [0, 1]"])
        let result = await CodeVerifier.verify(original)
        XCTAssertEqual(result, original)
    }
}
