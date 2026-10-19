using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public class AutoUpdateServiceTests
{
    [Fact]
    public async Task NoUpdateDoesNotScheduleInstallation()
    {
        var backend = new Backend { UpdateAvailable = false };
        using var service = new AutoUpdateService(backend, _ => { });
        await service.CheckAsync();
        Assert.StartsWith("Up to date", service.Status);
        service.ApplyOnExit();
        Assert.Equal(0, backend.Applies);
    }

    [Fact]
    public async Task SuccessfulCheckRecordsWhenItFinished()
    {
        var backend = new Backend { UpdateAvailable = false };
        using var service = new AutoUpdateService(backend, _ => { });
        Assert.Null(service.LastCheckedAt);
        await service.CheckAsync();
        Assert.NotNull(service.LastCheckedAt);
        Assert.False(service.IsChecking);
    }

    [Fact]
    public void FailedInstallDoesNotPreventNormalShutdown()
    {
        var backend = new Backend { HasPendingUpdate = true, ApplyFailure = new IOException("Locked") };
        var messages = new List<string>();
        using var service = new AutoUpdateService(backend, messages.Add);
        service.ApplyOnExit();
        Assert.Single(messages);
    }

    [Fact]
    public async Task UninstalledBuildNeverChecksOrApplies()
    {
        var backend = new Backend { IsInstalled = false, HasPendingUpdate = true };
        using var service = new AutoUpdateService(backend, _ => { });
        service.Start();
        await service.CheckAsync();
        service.ApplyOnExit();
        Assert.Equal(0, backend.Checks);
        Assert.Equal(0, backend.Applies);
    }

    [Fact]
    public async Task DownloadWaitsForQuitAndDoesNotRelaunch()
    {
        var backend = new Backend();
        using var service = new AutoUpdateService(backend, _ => { });
        await service.CheckAsync();
        Assert.True(service.HasPendingUpdate);
        Assert.Equal(0, backend.Applies);
        service.ApplyOnExit();
        Assert.Equal(1, backend.Applies);
        Assert.False(backend.Restart);
    }

    [Fact]
    public void PendingUpdateSurvivesOfflineLaunchAndCanRestartExplicitly()
    {
        var backend = new Backend { HasPendingUpdate = true };
        using var service = new AutoUpdateService(backend, _ => { });
        service.ApplyOnExit(restart: true);
        Assert.Equal(1, backend.Applies);
        Assert.True(backend.Restart);
    }

    [Fact]
    public async Task FailedCheckCanRetry()
    {
        var backend = new Backend { Failure = new IOException("Offline") };
        var messages = new List<string>();
        using var service = new AutoUpdateService(backend, messages.Add);
        await service.CheckAsync();
        Assert.Single(messages);
        backend.Failure = null;
        await service.CheckAsync();
        Assert.Equal(2, backend.Checks);
        Assert.True(service.HasPendingUpdate);
    }

    [Fact]
    public async Task ConcurrentChecksAreSkippedAndQuitCancelsDownload()
    {
        var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var backend = new Backend
        {
            Download = async token =>
            {
                started.SetResult();
                await Task.Delay(Timeout.Infinite, token);
            }
        };
        using var service = new AutoUpdateService(backend, _ => { });
        var check = service.CheckAsync();
        await started.Task;
        await service.CheckAsync();
        Assert.Equal(1, backend.Checks);
        service.ApplyOnExit();
        await check;
        Assert.Equal(0, backend.Applies);
        await service.CheckAsync();
        Assert.Equal(1, backend.Checks);
    }

    [Fact]
    public async Task StartChecksAutomaticallyAndOnlyStartsOneLoop()
    {
        var checkedOnce = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var backend = new Backend { Download = _ => { checkedOnce.TrySetResult(); return Task.CompletedTask; } };
        using var service = new AutoUpdateService(backend, _ => { });
        service.Start();
        service.Start();
        await checkedOnce.Task.WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal(1, backend.Checks);
    }

    private sealed class Backend : IAppUpdateBackend
    {
        public bool IsInstalled { get; set; } = true;
        public bool HasPendingUpdate { get; set; }
        public int Checks { get; private set; }
        public int Applies { get; private set; }
        public bool Restart { get; private set; }
        public Exception? Failure { get; set; }
        public Exception? ApplyFailure { get; set; }
        public bool UpdateAvailable { get; set; } = true;
        public Func<CancellationToken, Task>? Download { get; set; }

        public async Task DownloadLatestAsync(CancellationToken cancellationToken)
        {
            Checks++;
            if (Failure is not null) throw Failure;
            if (Download is not null) await Download(cancellationToken);
            HasPendingUpdate = UpdateAvailable;
        }

        public void ApplyOnExit(bool restart)
        {
            if (ApplyFailure is not null) throw ApplyFailure;
            Applies++;
            Restart = restart;
        }
    }
}
