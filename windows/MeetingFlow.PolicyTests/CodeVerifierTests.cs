using MeetingFlow.WinUI.Services;
using Xunit;
using Core = uniffi.meeting_flow_core;

namespace MeetingFlow.PolicyTests;

/// <summary>
/// The Windows runner for solution examples, against the real Rust library and a
/// real interpreter (the same cases as macOS CodeVerifierTests). A machine
/// without Python or Node leaves the checks unverified, exactly as the app does,
/// so those cases pass vacuously there and say so.
/// </summary>
public sealed class CodeVerifierTests
{
    private static Core.CodeSolution Solution(string language, string code, params string[] tests)
    {
        var response = $"APPROACH: a\nCODE:\n```{language.ToLowerInvariant()}\n{code}\n```\nTESTS:\n{string.Join("\n", tests.Select(t => "- " + t))}\nCHECKS:\n- Example 1: ✓ (the model's own trace)\nEXPLANATION: x";
        return Core.MeetingFlowCoreMethods.ParseCodeSolutionResponse(response, language);
    }

    private const string TwoSum = "class Solution:\n    def twoSum(self, nums, target):\n        seen = {}\n        for i, n in enumerate(nums):\n            if target - n in seen:\n                return [seen[target - n], i]\n            seen[n] = i\n";

    [Fact]
    public async Task TheTestsSectionSurvivesParsing()
    {
        var solution = Solution("Python", TwoSum, "Solution().twoSum([3,3], 6) ==> [0, 1]");
        Assert.Equal(new[] { "Solution().twoSum([3,3], 6) ==> [0, 1]" }, solution.tests);
        Assert.Equal("", solution.verifiedBy);
        await Task.CompletedTask;
    }

    [Fact]
    public async Task ACorrectPythonSolutionIsRunAndCounted()
    {
        var verified = await CodeVerifier.VerifyAsync(Solution("Python", TwoSum,
            "Solution().twoSum([2,7,11,15], 9) ==> [0, 1]", "Solution().twoSum([3,3], 6) ==> [0, 1]"));
        if (verified.verifiedBy.Length == 0) return; // no Python 3 here
        Assert.StartsWith("Ran with Python 3", verified.verifiedBy);
        Assert.Equal(2, verified.checks.Count);
        Assert.Equal(2u, Core.MeetingFlowCoreMethods.CodeSolutionPassingCheckCount(verified));
    }

    [Fact]
    public async Task AWrongPythonSolutionIsCaughtWithBothValues()
    {
        var verified = await CodeVerifier.VerifyAsync(Solution("Python", "def f(x):\n    return x + 5\n", "f(1) ==> 3"));
        if (verified.verifiedBy.Length == 0) return;
        Assert.Equal(new[] { "✗ f(1) → got 6, expected 3" }, verified.checks);
        Assert.Equal(0u, Core.MeetingFlowCoreMethods.CodeSolutionPassingCheckCount(verified));
    }

    [Fact]
    public async Task AnEndlessLoopIsStoppedAndReported()
    {
        var started = DateTime.UtcNow;
        var verified = await CodeVerifier.VerifyAsync(Solution("Python", "def f(x):\n    while True:\n        pass\n", "f(1) ==> 1"));
        if (verified.verifiedBy.Length == 0) return;
        Assert.True(DateTime.UtcNow - started < TimeSpan.FromSeconds(10));
        Assert.Contains(verified.checks, c => c.Contains("Timed out"));
    }

    [Fact]
    public async Task CodeThatReachesOutsideIsNeverRun()
    {
        var marker = Path.Combine(Path.GetTempPath(), "mf-should-not-exist-cs");
        if (File.Exists(marker)) File.Delete(marker);
        var hostile = $"import os\ndef f(x):\n    open(r'{marker}', 'w').write('x')\n    return 1\n";
        var result = await CodeVerifier.VerifyAsync(Solution("Python", hostile, "f(1) ==> 1"));
        Assert.Equal("", result.verifiedBy);
        Assert.False(File.Exists(marker));
    }

    [Fact]
    public async Task AJavaScriptSolutionIsRunToo()
    {
        var verified = await CodeVerifier.VerifyAsync(Solution("JavaScript", "function add(a, b) { return a + b; }",
            "add(1, 2) ==> 3", "add(1, 2) ==> 4"));
        if (verified.verifiedBy.Length == 0) return; // no Node here
        Assert.StartsWith("Ran with Node", verified.verifiedBy);
        Assert.Equal(1u, Core.MeetingFlowCoreMethods.CodeSolutionPassingCheckCount(verified));
        Assert.StartsWith("✗", verified.checks[1]);
    }

    [Fact]
    public async Task ALanguageWithoutAnInterpreterKeepsTheModelsOwnChecks()
    {
        var java = Solution("Java", "class A {}", "new A() ==> 1");
        var result = await CodeVerifier.VerifyAsync(java);
        Assert.Equal("", result.verifiedBy);
        Assert.Equal(java.checks, result.checks);
    }

    [Fact]
    public void AnEmptyScreenReadingIsWorthOneRetryAndTheRetryPromptKeepsTheContract()
    {
        var refusal = Core.MeetingFlowCoreMethods.ParseScreenInsightResponse("I'm sorry, but I can't help with that.");
        Assert.True(Core.MeetingFlowCoreMethods.ScreenReadNeedsRetry(refusal));
        var read = Core.MeetingFlowCoreMethods.ParseScreenInsightResponse("KIND: chart\nHEADLINE: Signups fell\nPOINTS:\n- 860 in week 14");
        Assert.False(Core.MeetingFlowCoreMethods.ScreenReadNeedsRetry(read));
        var retry = Core.MeetingFlowCoreMethods.BuildScreenInsightRetryPrompt(1);
        Assert.StartsWith("A first attempt", retry);
        Assert.EndsWith(Core.MeetingFlowCoreMethods.BuildScreenInsightPromptFor(1), retry);
    }

    [Fact]
    public async Task ARunIsSplitIntoCallGotAndExpectedForThePanel()
    {
        var (verified, note) = await CodeVerifier.CheckAsync(Solution("Python", "def f(x):\n    return x + 5\n", "f(1) ==> 3", "f(0) ==> 5"));
        if (verified.verifiedBy.Length == 0) return;
        Assert.Null(note);
        var results = Core.MeetingFlowCoreMethods.CodeSolutionExampleResults(verified);
        Assert.Equal(2, results.Count);
        Assert.Equal(Core.ExampleOutcome.Failed, results[0].outcome);
        Assert.Equal("6", results[0].got);
        Assert.Equal("3", results[0].expected);
        Assert.Equal(Core.ExampleOutcome.Passed, results[1].outcome);
    }

    [Fact]
    public void TheMissingInterpreterMessageIsSharedWithMac()
    {
        Assert.Equal("Not run — install Python 3 to check examples", Core.MeetingFlowCoreMethods.VerificationMissingInterpreterMessage("python"));
        Assert.Equal("Not run — install Node.js to check examples", Core.MeetingFlowCoreMethods.VerificationMissingInterpreterMessage("node"));
    }
}
