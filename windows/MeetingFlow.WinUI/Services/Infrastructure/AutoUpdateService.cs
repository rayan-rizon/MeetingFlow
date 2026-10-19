namespace MeetingFlow.WinUI.Services;

internal interface IAppUpdateBackend
{
    bool IsInstalled { get; }
    bool HasPendingUpdate { get; }
    /// <summary>Version of the downloaded update waiting for a restart, when known.</summary>
    string? PendingVersion => null;
    Task DownloadLatestAsync(CancellationToken cancellationToken);
    void ApplyOnExit(bool restart);
}

internal sealed class AutoUpdateService : IDisposable
{
    private readonly IAppUpdateBackend _backend;
    private readonly Action<string> _log;
    private readonly CancellationTokenSource _stop = new();
    private readonly SemaphoreSlim _check = new(1, 1);
    private Task? _loop;
    private volatile bool _stopping;

    public AutoUpdateService(IAppUpdateBackend backend, Action<string> log)
    {
        _backend = backend;
        _log = log;
        Status = backend.IsInstalled ? "Check for updates..." : "Updates require the installer";
    }

    public string Status { get; private set; }
    public bool IsEnabled => _backend.IsInstalled;
    public bool HasPendingUpdate => _backend.HasPendingUpdate;
    public string? PendingVersion => _backend.PendingVersion;
    public bool IsChecking { get; private set; }
    /// <summary>When the last check finished without an error.</summary>
    public DateTimeOffset? LastCheckedAt { get; private set; }
    public event Action? StatusChanged;

    public void Start()
    {
        if (!IsEnabled || _stopping || _loop is not null) return;
        _loop = Task.Run(RunAsync);
    }

    private async Task RunAsync()
    {
        using var timer = new PeriodicTimer(TimeSpan.FromHours(4));
        try
        {
            do { await CheckAsync().ConfigureAwait(false); }
            while (await timer.WaitForNextTickAsync(_stop.Token).ConfigureAwait(false));
        }
        catch (OperationCanceledException) when (_stop.IsCancellationRequested) { }
    }

    public async Task CheckAsync()
    {
        if (!IsEnabled || _stopping || !await _check.WaitAsync(0).ConfigureAwait(false)) return;
        try
        {
            IsChecking = true;
            SetStatus("Checking for updates...");
            await _backend.DownloadLatestAsync(_stop.Token).ConfigureAwait(false);
            LastCheckedAt = DateTimeOffset.Now;
            if (!_stopping)
                SetStatus(HasPendingUpdate ? "Update ready — restart (or install on quit)" : "Up to date — check again");
        }
        catch (OperationCanceledException) when (_stop.IsCancellationRequested) { }
        catch (Exception ex)
        {
            _log($"Update check failed (will retry): {ex.Message}");
            if (!_stopping) SetStatus("Update failed. " + ErrorPresentation.Message(ex, "Your installed app is still available. Check for updates again, or download the installer from meetingflow.app."));
        }
        finally
        {
            IsChecking = false;
            _check.Release();
            if (!_stopping) StatusChanged?.Invoke();
        }
    }

    public void ApplyOnExit(bool restart = false)
    {
        Dispose();
        // Never apply a package while another check/download owns the update lock.
        if (!_check.Wait(0)) return;
        try
        {
            if (IsEnabled && HasPendingUpdate) _backend.ApplyOnExit(restart);
        }
        catch (Exception ex) { _log($"Could not apply update on exit: {ex.Message}"); }
        finally { _check.Release(); }
    }

    private void SetStatus(string status)
    {
        Status = status;
        StatusChanged?.Invoke();
    }

    public void Dispose()
    {
        _stopping = true;
        _stop.Cancel();
    }
}
