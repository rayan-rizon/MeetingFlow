using System.Text.Json;
using MeetingFlow.WinUI.Services;
using uniffi.meeting_flow_core;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class AnswerStreamRecoveryParityTests
{
    [Fact]
    public async Task RecoveryRunsTheMacOSOrderedLadder()
    {
        using var json = JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "answer-stream-recovery.json")));
        foreach (var scenario in json.RootElement.EnumerateArray())
        {
            var lifecycle = new AnswerLifecycle(); var id = Guid.NewGuid(); lifecycle.Begin(id);
            int ordinary = 0, retry = 0;
            var result = await lifecycle.RecoverAsync(id, new(
                new(scenario.GetProperty("text").GetString()!, scenario.GetProperty("clean").GetBoolean(),
                    scenario.GetProperty("timeout").GetBoolean(), scenario.GetProperty("degenerate").GetBoolean(),
                    scenario.TryGetProperty("shown", out var shown) && shown.GetBoolean()), 12,
                () => { ordinary++; return Task.FromResult(scenario.GetProperty("ordinary").GetString()); },
                () => { retry++; return Task.FromResult(scenario.GetProperty("retry").GetString()); },
                scenario.TryGetProperty("minWords", out var minWords) ? (uint)minWords.GetInt32() : 0));
            Assert.Equal(scenario.GetProperty("expected").GetString(), result?.Text);
            Assert.Equal(scenario.GetProperty("ordinaryCalls").GetInt32(), ordinary);
            Assert.Equal(scenario.GetProperty("retryCalls").GetInt32(), retry);
            if (retry > 0)
                Assert.Null(await lifecycle.RetryAsync(id, () => throw new Exception("recovery must spend the shared retry")));
        }
    }

    [Fact]
    public async Task OutputLimitRecoversCodeOnceEvenAfterACompleteSentence()
    {
        int requests = 0;
        const string complete = "```python\ndef total(values):\n    return sum(values)\n```";
        var recovery = new AnswerStreamRecovery(8, () =>
        {
            requests++;
            return Task.FromResult<string?>(complete);
        }, () => throw new InvalidOperationException("must use the bounded recovery only"));

        var finish = MeetingFlowCoreMethods.ParseSseChunk("""{"candidates":[],"finishReason":"length"}""");
        Assert.Equal("length", finish?.finishReason);
        var result = await recovery.RecoverAsync(
            new("I would add the values together.", true, false, false, true, finish!.finishReason),
            requiresCode: true);

        Assert.Equal(complete, result?.Text);
        Assert.Equal(1, requests);
    }
}
