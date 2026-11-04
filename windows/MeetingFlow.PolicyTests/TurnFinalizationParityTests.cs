using System.Text.Json;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class TurnFinalizationParityTests
{
    [Fact]
    public void SameFinalizationTimelinesAsMacOS()
    {
        using var cases = JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "turn-finalization.json")));
        foreach (var scenario in cases.RootElement.EnumerateArray())
        {
            var turn = new TurnFinalization();
            turn.Confirm(new(scenario.GetProperty("text").GetString()!, .9f, "en"));
            long? pending = null;
            foreach (var step in scenario.GetProperty("steps").EnumerateArray())
            {
                UpdatePending(turn, step, ref pending);
                turn.SetSpeechActive(step.GetProperty("speech").GetBoolean());
                var result = Commit(turn, step);
                string state = State(turn, result);
                string text = result.HasText ? result.Text : turn.ConfirmedText;
                Assert.Equal(step.GetProperty("expected").GetString(), state);
                Assert.Equal(step.GetProperty("text").GetString(), text);
            }
        }
    }
    private static void UpdatePending(TurnFinalization turn, JsonElement step, ref long? pending)
    {
        if (step.GetProperty("pending").GetInt32() > 0 && pending is null) pending = turn.BeginFinal();
        if (step.GetProperty("pending").GetInt32() == 0 && pending is { } id)
        {
            turn.CompleteFinal(id, new("", .9f, "en")); pending = null;
        }
    }

    private static CommitAttempt Commit(TurnFinalization turn, JsonElement step)
    {
        bool Hold(CommitAttempt _, TimeSpan elapsed) => SpeakerAttributionPolicy.ShouldHoldCandidateAttribution(
            new(true, true, false, false, true, false, true, false, elapsed.TotalSeconds));
        return turn.RequestCommit(new() { DetectorOnlySpeech = step.GetProperty("detectorOnly").GetBoolean() },
            holdForAttribution: step.GetProperty("attribution").GetBoolean() ? Hold : null,
            now: DateTime.UnixEpoch.AddSeconds(step.GetProperty("at").GetDouble()));
    }

    private static string State(TurnFinalization turn, CommitAttempt result)
    {
        if (result.HasText) return "commit";
        if (turn.AttributionPending) return "hold";
        return result.WasDeferred ? "wait" : "empty";
    }

}
