using System.Diagnostics;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public class ReferenceQueryEmbedderTests
{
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
        var first = embedder.VectorAsync("Where is data stored?");
        var second = embedder.VectorAsync("  WHERE is data stored?  ");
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
        var clock = Stopwatch.StartNew();
        var result = await embedder.VectorAsync("Travel costs", TimeSpan.FromMilliseconds(30));
        Assert.Null(result);
        Assert.True(clock.Elapsed < TimeSpan.FromMilliseconds(200));
        source.SetResult("late-vector");
        Assert.Equal("late-vector", await embedder.VectorAsync("Travel costs"));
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
        Assert.Equal("new-vector", await embedder.VectorAsync("Account policy"));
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
        Assert.Null(await embedder.VectorAsync("Data location"));
        Assert.Equal(0, calls);
        indexed = true;
        Assert.Null(await embedder.VectorAsync("Data location"));
        Assert.Equal("recovered-vector", await embedder.VectorAsync("Data location"));
    }
    [Fact]
    public async Task CancellingWaiterDoesNotCancelSharedEmbedding()
    {
        var source = new TaskCompletionSource<string?>(TaskCreationOptions.RunContinuationsAsynchronously);
        var embedder = new ReferenceQueryEmbedder(() => true, (_, _) => source.Task);
        using var cancellation = new CancellationTokenSource();
        var waiter = embedder.VectorAsync("Security policy", TimeSpan.FromSeconds(1), cancellation.Token);
        var clock = Stopwatch.StartNew();
        cancellation.Cancel();
        var result = await waiter;
        var elapsed = clock.Elapsed;
        source.SetResult("retained-vector");
        Assert.Null(result);
        Assert.Equal("retained-vector", await embedder.VectorAsync("Security policy"));
        Assert.True(elapsed < TimeSpan.FromMilliseconds(150), $"Wait took {elapsed}");
    }

}
