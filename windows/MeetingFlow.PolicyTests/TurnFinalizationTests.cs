using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class TurnFinalizationTests
{
    private static TaskCompletionSource Gate() => new(TaskCreationOptions.RunContinuationsAsynchronously);

    [Fact]
    public async Task HeadsStayVisibleAndWorkRunsInCaptureOrder()
    {
        var finals = new TurnFinalization();
        var started = Gate(); var release = Gate();
        var observed = new List<string>();
        var first = finals.Submit(1, "first head", async _ =>
        {
            observed.Add("first started"); started.SetResult();
            await release.Task;
            observed.Add("first applied");
        }, () => observed.Add("first retired"));
        var second = finals.Submit(2, "second head", _ =>
        {
            observed.Add("second applied"); return Task.CompletedTask;
        }, () => { });
        await started.Task.WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal(2, finals.PendingCount);
        Assert.Equal(new[] { "first head", "second head" }, finals.PendingHeads);
        Assert.Equal(new[] { "first started" }, observed);
        release.SetResult();
        await Task.WhenAll(first, second).WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal(new[] { "first started", "first applied", "first retired", "second applied" }, observed);
        Assert.Equal(0, finals.PendingCount);
        Assert.Empty(finals.PendingHeads);
    }

    [Fact]
    public async Task ResetRejectsLateWorkWithoutBlockingOrRetiringTheNewFinal()
    {
        var finals = new TurnFinalization();
        var started = Gate(); var release = Gate();
        var delivered = new List<string>();
        var old = finals.Submit(1, "old", async ticket =>
        {
            started.SetResult(); await release.Task;
            if (finals.IsCurrent(ticket)) delivered.Add("old");
        }, () => delivered.Add("old retired"));
        await started.Task.WaitAsync(TimeSpan.FromSeconds(5));
        finals.Reset();
        var newStarted = Gate(); var newRelease = Gate();
        var current = finals.Submit(1, "new", async ticket =>
        {
            if (finals.IsCurrent(ticket)) delivered.Add("new");
            newStarted.SetResult(); await newRelease.Task;
        }, () => delivered.Add("new retired"));
        await newStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));
        release.SetResult(); await old.WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal(1, finals.PendingCount);
        Assert.Equal(new[] { "new" }, finals.PendingHeads);
        newRelease.SetResult(); await current.WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal(new[] { "new", "new retired" }, delivered);
        Assert.Equal(0, finals.PendingCount);
    }

    [Fact]
    public async Task OtherLaneContinuesWhileMicrophoneFinalWaits()
    {
        var mic = new TurnFinalization(); var speaker = new TurnFinalization();
        var started = Gate(); var release = Gate();
        var held = mic.Submit(1, null, async _ => { started.SetResult(); await release.Task; }, () => { });
        await started.Task.WaitAsync(TimeSpan.FromSeconds(5));
        bool heard = false;
        await speaker.Submit(1, null, _ => { heard = true; return Task.CompletedTask; }, () => { });
        Assert.True(heard); Assert.Equal(1, mic.PendingCount);
        release.SetResult(); await held;
    }

    [Fact]
    public void DuplicateOrRetiredFinalCannotDrainAnotherFinalsPendingCount()
    {
        var turn = new TurnFinalization();
        long first = turn.BeginFinal(); long second = turn.BeginFinal();
        turn.CompleteFinal(first, new("first", .9f, "en"));
        turn.CompleteFinal(first, new("duplicate", .9f, "en"));
        Assert.Equal(1, turn.PendingFinalCount);
        Assert.Equal("first", turn.ConfirmedText);
        turn.Reset();
        long current = turn.BeginFinal();
        turn.CompleteFinal(second, new("old", .9f, "en"));
        Assert.Equal(1, turn.PendingFinalCount);
        turn.CompleteFinal(current, new("new", .9f, "en"));
        Assert.Equal("new", turn.RequestCommit().Text);
    }

    [Fact]
    public void AttributionWaitStartsOnlyWhenReadyAndDoesNotDrainTheVisibleText()
    {
        var turn = new TurnFinalization();
        turn.Confirm(new("I built the service.", .9f, "en"));
        long pending = turn.BeginFinal();
        var now = DateTime.UnixEpoch;
        var observed = new List<double>();
        bool Hold(CommitAttempt attempt, TimeSpan elapsed)
        {
            Assert.Equal("I built the service.", attempt.Text);
            observed.Add(elapsed.TotalSeconds);
            return elapsed.TotalSeconds < 2;
        }
        Assert.False(turn.RequestCommit(holdForAttribution: Hold, now: now).HasText);
        Assert.Empty(observed);
        turn.CompleteFinal(pending, new("", .9f, "en"));
        Assert.False(turn.RequestCommit(holdForAttribution: Hold, now: now.AddSeconds(5)).HasText);
        Assert.Equal("I built the service.", turn.ConfirmedText);
        Assert.True(turn.AttributionPending);
        Assert.Equal("I built the service.", turn.RequestCommit(holdForAttribution: Hold, now: now.AddSeconds(15)).Text);
        Assert.Equal(new double[] { 0, 10 }, observed);
        Assert.False(turn.AttributionPending);
        Assert.False(turn.RequestCommit().HasText);
    }

    [Fact]
    public async Task CrossLaneAttributionAndFinalApplicationCannotInvertLocks()
    {
        var lanes = new TurnFinalization.Lanes();
        async Task Exercise(TurnFinalization own, TurnFinalization other)
        {
            await Task.Run(() =>
            {
                for (int i = 0; i < 500; i++)
                {
                    own.Confirm(new("reply", .9f, "en"));
                    var result = own.RequestCommit(holdForAttribution: (_, _) =>
                    {
                        Thread.Yield();
                        _ = other.PendingFinalCount;
                        return false;
                    });
                    Assert.Equal("reply", result.Text);
                }
            });
        }
        await Task.WhenAll(Exercise(lanes.Candidate, lanes.Speaker), Exercise(lanes.Speaker, lanes.Candidate))
            .WaitAsync(TimeSpan.FromSeconds(15));
    }

    [Fact]
    public void FinalJudgementAndConfirmationRunTogetherInCaptureOrder()
    {
        var turn = new TurnFinalization();
        long first = turn.BeginFinal(), second = turn.BeginFinal();
        var observed = new List<string>();
        string? Apply(FinalTranscriptResult final)
        {
            observed.Add(final.Text);
            turn.Confirm(final with { Text = final.Text.ToUpperInvariant() });
            return final.Text.ToUpperInvariant();
        }
        Assert.Equal("", turn.ApplyFinal(second, new("second", .9f, "en"), Apply).NewlyConfirmedText);
        Assert.Empty(observed);
        Assert.Equal("FIRST SECOND", turn.ApplyFinal(first, new("first", .9f, "en"), Apply).NewlyConfirmedText);
        Assert.Equal(new[] { "first", "second" }, observed);
        Assert.Equal("FIRST SECOND", turn.RequestCommit().Text);
    }
}
