using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class AnswerLifecycleTests
{
    [Fact]
    public async Task SupersededAnswerCannotRetryOrBorrowTheNewCacheContext()
    {
        var lifecycle = new AnswerLifecycle();
        var old = Guid.NewGuid(); var current = Guid.NewGuid();
        lifecycle.Begin(old, new("old", () => true));
        lifecycle.Begin(current, new("new", () => true));
        Assert.Null(await lifecycle.RetryAsync(old, () => throw new Exception("stale paid request")));
        Assert.Null(lifecycle.ContextKey(old));
        Assert.Equal("new", lifecycle.ContextKey(current));
    }

    [Fact]
    public async Task RecoveryAndRefinementShareOneRetryButNewAnswerGetsItsOwnBudget()
    {
        var lifecycle = new AnswerLifecycle();
        var first = Guid.NewGuid(); var next = Guid.NewGuid();
        lifecycle.Begin(first);
        Assert.Equal("recovered", await lifecycle.RetryAsync(first, () => Task.FromResult<string?>("recovered")));
        Assert.Null(await lifecycle.RetryAsync(first, () => throw new Exception("second paid retry")));
        lifecycle.Begin(next);
        Assert.Equal("fresh", await lifecycle.RetryAsync(next, () => Task.FromResult<string?>("fresh")));
    }

    [Fact]
    public async Task RetryFinishingAfterSupersessionDoesNotSpendNewBudget()
    {
        var lifecycle = new AnswerLifecycle();
        var old = Guid.NewGuid(); var next = Guid.NewGuid();
        lifecycle.Begin(old);
        Assert.Null(await lifecycle.RetryAsync(old, () => {
            lifecycle.Begin(next);
            return Task.FromResult<string?>("obsolete answer");
        }));
        Assert.Equal("current answer", await lifecycle.RetryAsync(next, () => Task.FromResult<string?>("current answer")));
    }

    [Fact]
    public async Task ChangedEvidenceRejectsDeliveryCacheRetryAndRefresh()
    {
        var lifecycle = new AnswerLifecycle();
        var id = Guid.NewGuid(); bool valid = true;
        lifecycle.Begin(id, new("original", () => valid));
        valid = false;
        Assert.False(lifecycle.IsCurrent(id));
        Assert.False(lifecycle.Refresh(id, new("changed", () => true)));
        Assert.Null(lifecycle.ContextKey(id));
        Assert.Null(await lifecycle.RetryAsync(id, () => throw new Exception("invalid evidence")));
    }

    [Fact]
    public async Task RefreshDoesNotReplenishRetryAndInvalidationRetiresDelivery()
    {
        var lifecycle = new AnswerLifecycle(); var id = Guid.NewGuid();
        lifecycle.Begin(id);
        await lifecycle.RetryAsync(id, () => Task.FromResult<string?>("first"));
        Assert.True(lifecycle.Refresh(id, new("refreshed", () => true)));
        Assert.Null(await lifecycle.RetryAsync(id, () => throw new Exception("reset budget")));
        lifecycle.Invalidate();
        Assert.False(lifecycle.IsCurrent(id));
    }
    [Fact]
    public void OnlyCurrentCompleteConfidentReusableAnswersCanBeCached()
    {
        var lifecycle = new AnswerLifecycle(); var id = Guid.NewGuid(); lifecycle.Begin(id);
        Assert.True(lifecycle.CanCache(id, new(0.85f, false, true)));
        Assert.False(lifecycle.CanCache(id, new(0.59f, false, true)));
        Assert.False(lifecycle.CanCache(id, new(0.85f, true, true)));
        Assert.False(lifecycle.CanCache(id, new(0.85f, false, false)));
        lifecycle.Invalidate();
        Assert.False(lifecycle.CanCache(id, new(0.85f, false, true)));
    }

}
