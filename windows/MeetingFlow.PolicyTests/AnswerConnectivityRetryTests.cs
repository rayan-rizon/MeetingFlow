using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class AnswerConnectivityRetryTests
{
    private static readonly DateTimeOffset Now = new(2026, 11, 3, 12, 0, 0, TimeSpan.Zero);

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void RetiredOrSupersededFailureCannotDispatchOnReconnect(bool superseded)
    {
        var lifecycle = new AnswerLifecycle();
        var retry = new AnswerConnectivityRetry<string>();
        var id = Guid.NewGuid();
        lifecycle.Begin(id);
        retry.Record(id, "old question", Now);
        if (superseded) lifecycle.Begin(Guid.NewGuid()); else lifecycle.Invalidate();
        Assert.Null(retry.TakeIfCurrent(lifecycle, Now.AddSeconds(1)));
    }

    [Fact]
    public void ChangedEvidenceCannotBeRetried()
    {
        bool valid = true;
        var lifecycle = new AnswerLifecycle();
        var retry = new AnswerConnectivityRetry<string>();
        var id = Guid.NewGuid();
        lifecycle.Begin(id, new("question", () => valid));
        retry.Record(id, "question", Now);
        valid = false;
        Assert.Null(retry.TakeIfCurrent(lifecycle, Now.AddSeconds(1)));
    }

    [Fact]
    public void CurrentFailureIsConsumedOnceWithinTheExistingRetryWindow()
    {
        var lifecycle = new AnswerLifecycle();
        var retry = new AnswerConnectivityRetry<string>();
        var id = Guid.NewGuid();
        lifecycle.Begin(id);
        retry.Record(id, "current question", Now);
        Assert.Equal("current question", retry.TakeIfCurrent(lifecycle, Now.AddSeconds(30)));
        Assert.Null(retry.TakeIfCurrent(lifecycle, Now.AddSeconds(30)));
        retry.Record(id, "expired question", Now);
        Assert.Null(retry.TakeIfCurrent(lifecycle, Now.AddSeconds(31)));
    }

    [Fact]
    public void SuccessfulOrNonConnectivityOutcomeClearsAutomaticRetry()
    {
        var lifecycle = new AnswerLifecycle();
        var retry = new AnswerConnectivityRetry<string>();
        var id = Guid.NewGuid();
        lifecycle.Begin(id);
        retry.Record(id, "question", Now);
        retry.Clear();
        Assert.Null(retry.TakeIfCurrent(lifecycle, Now));
        retry.Record(id, "question", Now);
        retry.Record(id, "rejected question", null);
        Assert.Null(retry.TakeIfCurrent(lifecycle, Now));
    }
}
