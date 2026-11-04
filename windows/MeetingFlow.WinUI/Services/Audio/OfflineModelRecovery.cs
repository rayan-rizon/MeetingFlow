using System;
using System.ComponentModel;
using System.Threading.Tasks;
using System.Windows.Input;
using MeetingFlow.WinUI.ViewModels;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// What the user can do when the on-device model needs attention: "Retry setup"
/// and "Download again" (macOS <c>ModelRecoveryNotice</c>). One instance feeds
/// the live overlay card and the Settings card, so both always agree, show the
/// same "Retrying…" state and disable together.
///
/// The engine owns the recovery state (<see cref="WhisperState"/>); this only
/// presents it and starts the retry.
/// </summary>
public sealed class OfflineModelRecovery : INotifyPropertyChanged
{
    public static readonly OfflineModelRecovery Shared = new();

    private bool _isRetrying;

    private OfflineModelRecovery()
    {
        RetryCommand = new WinUIRelayCommand(() => _ = RecoverAsync(repairDownload: false));
        RepairCommand = new WinUIRelayCommand(() => _ = RecoverAsync(repairDownload: true));
        // WhisperState marshals its PropertyChanged onto the UI thread.
        WhisperState.Shared.PropertyChanged += (_, _) => Refresh();
        AppPreferences.Shared.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(AppPreferences.TranscriptionRoutingMode)) Refresh();
        };
    }

    /// <summary>The card is shown: a failure exists and the on-device model is in use.</summary>
    public bool IsVisible => OfflineModelResources.ShowsRecoveryNotice(
        WhisperState.Shared.HasFailure, AppPreferences.Shared.TranscriptionRoutingMode);

    public string Message => WhisperState.Shared.FailureMessage;

    /// <summary>"Download again" is offered: the file downloaded but would not open.</summary>
    public bool CanRepair => WhisperState.Shared.CanRepairDownload;

    public string RepairHint => OfflineModelResources.RepairDownloadHint;

    public string RetryLabel => _isRetrying ? "Retrying…" : "Retry setup";

    /// <summary>Both buttons are off while a retry runs or a download is in progress.</summary>
    public bool CanAct => !_isRetrying && !WhisperState.Shared.IsDownloading;

    public ICommand RetryCommand { get; }
    public ICommand RepairCommand { get; }

    /// <summary>
    /// Run a retry. The engine publishes the persistent recovery state either
    /// way, so a failure here is only logged.
    /// </summary>
    public async Task RecoverAsync(bool repairDownload)
    {
        if (_isRetrying || WhisperState.Shared.IsDownloading) return;
        _isRetrying = true;
        Refresh();
        try
        {
            if (App.Current is { } app) await app.RetryOfflineModelAsync(repairDownload);
        }
        catch (Exception ex)
        {
            AppLogger.STT.Error("Offline model recovery failed", ex);
        }
        finally
        {
            _isRetrying = false;
            Refresh();
        }
    }

    public event PropertyChangedEventHandler? PropertyChanged;

    private void Refresh() => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(string.Empty));
}
