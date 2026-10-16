using MeetingFlow.WinUI.Services;
using Xunit;
[assembly: CollectionBehavior(DisableTestParallelization = true)]
namespace MeetingFlow.RecoveryTests;
public sealed class RecoveryIntegrationTests : IDisposable
{
    private readonly string _directory = Path.Combine(Path.GetTempPath(), "mf-recovery-" + Guid.NewGuid());
    public RecoveryIntegrationTests() => Directory.CreateDirectory(_directory);
    public void Dispose() { Directory.Delete(_directory, true); MemoryPressureHandler.Shared.CurrentLevel = MemoryPressureLevel.Normal; WhisperState.Shared.Phase = OfflineModelPhase.Idle; WhisperState.Shared.FailureMessage = ""; }
    [Fact]
    public async Task UnloadTwiceDoesNotRetainLocks()
    {
        using var service = new WhisperService(_directory);
        await service.UnloadAsync().WaitAsync(TimeSpan.FromSeconds(2));
        await service.UnloadAsync().WaitAsync(TimeSpan.FromSeconds(2));
    }
    [Fact]
    public async Task ResourceFailurePersistsAndAutomaticRetryDoesNotSpamWarnings()
    {
        using var service = new WhisperService(_directory);
        MemoryPressureHandler.Shared.CurrentLevel = MemoryPressureLevel.Critical;
        WhisperState.Shared.Phase = OfflineModelPhase.Idle;
        await Assert.ThrowsAsync<UserFacingException>(() => service.InitializeAsync());
        Assert.False(WhisperState.Shared.IsDownloading);
        Assert.False(WhisperState.Shared.IsModelReady);
        Assert.True(WhisperState.Shared.HasFailure);
        Assert.Contains("memory", WhisperState.Shared.FailureMessage);
        int warnings = EventBus.Shared.Warnings;
        await Assert.ThrowsAsync<UserFacingException>(() => service.InitializeAsync());
        Assert.Equal(warnings, EventBus.Shared.Warnings);
        await Assert.ThrowsAsync<UserFacingException>(() => service.InitializeAsync(retry: true));
        Assert.Equal(warnings + 1, EventBus.Shared.Warnings);
    }
    [Theory]
    [InlineData(false)][InlineData(true)]
    public async Task CompleteAndSeekableResumedDownloadsPreserveBytes(bool resume)
    {
        var data = Enumerable.Range(0,4096).Select(n => (byte)n).ToArray();
        var path = Path.Combine(_directory, "model.bin");
        if(resume) File.WriteAllBytes(path + ".tmp", data[..100]);
        await WhisperService.StoreModelStreamAsync(new MemoryStream(data), path);
        Assert.Equal(data, File.ReadAllBytes(path));
        Assert.False(File.Exists(path + ".tmp"));
    }
    [Fact]
    public async Task NonSeekableRetryReplacesPartialBytes()
    {
        var data = Enumerable.Range(0,4096).Select(n => (byte)n).ToArray();
        var path = Path.Combine(_directory, "model.bin");
        File.WriteAllBytes(path + ".tmp", data[..100]);
        await WhisperService.StoreModelStreamAsync(new NonSeekable(data),path);
        Assert.Equal(data, File.ReadAllBytes(path));
    }
    [Theory]
    [InlineData(false)][InlineData(true)]
    public async Task EmptyOrTruncatedDownloadsAreNotPromoted(bool truncated)
    {
        var path = Path.Combine(_directory, "model.bin");
        using Stream source = truncated ? new TruncatedStream(new byte[64]) : new MemoryStream();
        await Assert.ThrowsAsync<IOException>(() => WhisperService.StoreModelStreamAsync(source, path));
        Assert.False(File.Exists(path));
    }
    private class NonSeekable(byte[] bytes) : MemoryStream(bytes) { public override bool CanSeek => false; }
    private class TruncatedStream(byte[] bytes) : MemoryStream(bytes) { public override long Length => base.Length + 100; }
}
