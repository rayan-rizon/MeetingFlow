using Velopack;

namespace MeetingFlow.WinUI.Services;

internal sealed class VelopackUpdateBackend : IAppUpdateBackend
{
    private readonly UpdateManager _manager = new(
        "https://downloads.meetingflowapp.com/windows/",
        new UpdateOptions { ExplicitChannel = "win-x64", AllowVersionDowngrade = false });

    public bool IsInstalled => _manager.IsInstalled;
    public bool HasPendingUpdate => _manager.UpdatePendingRestart is not null;
    public string? PendingVersion => _manager.UpdatePendingRestart?.Version?.ToString();

    public async Task DownloadLatestAsync(CancellationToken cancellationToken)
    {
        var update = await _manager.CheckForUpdatesAsync().ConfigureAwait(false);
        cancellationToken.ThrowIfCancellationRequested();
        if (update is not null)
            await _manager.DownloadUpdatesAsync(update, cancelToken: cancellationToken).ConfigureAwait(false);
    }

    public void ApplyOnExit(bool restart) =>
        _manager.WaitExitThenApplyUpdates(null, silent: true, restart: restart);
}
