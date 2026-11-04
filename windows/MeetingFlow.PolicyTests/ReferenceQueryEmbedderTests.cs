using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public class ReferenceQueryEmbedderTests
{
    private static readonly TimeSpan CompletionBudget = TimeSpan.FromSeconds(5);
    [Fact]
    public async Task CachedPrefetchAndConcurrentWaitersReuseOneRequest()
    {
        int calls = 0;
        var source = new TaskCompletionSource<string?>(TaskCreationOptions.RunContinuationsAsynchronously);
        var embedder = new ReferenceQueryEmbedder(() => true, (_, _) =>
        {
            Interlocked.Increment(ref calls);
            return source.Task;
        });
        var first = embedder.VectorAsync("Where is data stored?", CompletionBudget);
        var second = embedder.VectorAsync("  WHERE is data stored?  ", CompletionBudget);
        source.SetResult("shared-vector");
        Assert.Equal(new[] { "shared-vector", "shared-vector" }, await Task.WhenAll(first, second));
        embedder.Prefetch("where is data stored?");
        await Task.Delay(100);
        Assert.Equal(1, calls);
    }

    [Fact]
    public async Task DeadlineReturnsWhileNetworkContinuesAndLateVectorIsCached()
    {
        var source = new TaskCompletionSource<string?>(TaskCreationOptions.RunContinuationsAsynchronously);
        var embedder = new ReferenceQueryEmbedder(() => true, (_, _) => source.Task);
        var waiter = embedder.VectorAsync("Travel costs", TimeSpan.FromMilliseconds(30));
        Assert.Same(waiter, await Task.WhenAny(waiter, Task.Delay(TimeSpan.FromSeconds(5))));
        Assert.Null(await waiter);
        Assert.False(source.Task.IsCompleted, "the deadline must return before the network finishes");
        source.SetResult("late-vector");
        Assert.Equal("late-vector", await embedder.VectorAsync("Travel costs", CompletionBudget));
        Assert.Equal("late-vector", embedder.CachedVector("Travel costs"));
    }

    [Fact]
    public async Task ResetRejectsOldNetworkResultAndRetainsNewSessionResult()
    {
        var source = new TaskCompletionSource<string?>(TaskCreationOptions.RunContinuationsAsynchronously);
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        int calls = 0;
        var embedder = new ReferenceQueryEmbedder(() => true, (_, _) =>
        {
            if (Interlocked.Increment(ref calls) != 1) return Task.FromResult<string?>("new-vector");
            entered.SetResult();
            return source.Task;
        });
        embedder.Prefetch("Account policy");
        await entered.Task;
        embedder.Reset();
        source.SetResult("old-vector");
        Assert.Equal("new-vector", await embedder.VectorAsync("Account policy", CompletionBudget));
        await Task.Delay(30);
        Assert.Equal("new-vector", embedder.CachedVector("Account policy"));
    }

    [Fact]
    public async Task MissingIndexSkipsNetworkAndFailureCanBeRetried()
    {
        int calls = 0;
        bool indexed = false;
        var embedder = new ReferenceQueryEmbedder(() => indexed, (_, _) =>
        {
            if (Interlocked.Increment(ref calls) == 1) throw new IOException("offline");
            return Task.FromResult<string?>("recovered-vector");
        });
        Assert.Null(await embedder.VectorAsync("Data location", CompletionBudget));
        Assert.Equal(0, calls);
        indexed = true;
        Assert.Null(await embedder.VectorAsync("Data location", CompletionBudget));
        Assert.Equal("recovered-vector", await embedder.VectorAsync("Data location", CompletionBudget));
    }
    [Fact]
    public async Task CancellingWaiterDoesNotCancelSharedEmbedding()
    {
        var source = new TaskCompletionSource<string?>(TaskCreationOptions.RunContinuationsAsynchronously);
        var embedder = new ReferenceQueryEmbedder(() => true, (_, _) => source.Task);
        using var cancellation = new CancellationTokenSource();
        var waiter = embedder.VectorAsync("Security policy", TimeSpan.FromMinutes(1), cancellation.Token);
        cancellation.Cancel();
        Assert.Same(waiter, await Task.WhenAny(waiter, Task.Delay(TimeSpan.FromSeconds(5))));
        Assert.Null(await waiter);
        Assert.False(source.Task.IsCompleted, "cancelling a waiter must preserve its shared request");
        source.SetResult("retained-vector");
        Assert.Equal("retained-vector", await embedder.VectorAsync("Security policy", CompletionBudget));
    }

}
