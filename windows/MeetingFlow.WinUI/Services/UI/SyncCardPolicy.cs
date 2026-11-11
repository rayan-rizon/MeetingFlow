namespace MeetingFlow.WinUI.Services;

/// <summary>
/// What the Device sync card shows while a sync runs. macOS BasicSyncStatusView parity: only a run the person started,
/// or the first run of a session (nothing is confirmed yet), shows progress. Every other run (the app syncs whenever it
/// becomes active, which is every time Settings opens) stays out of sight, so the card does not flash.
/// </summary>
internal static class SyncCardPolicy
{
    public const string SyncedStatus = "Synced across your devices.";

    public static bool ShowsProgress(bool paid, bool serviceSyncing, bool userStarted, bool confirmed) =>
        paid && serviceSyncing && (userStarted || !confirmed);

    public static bool IsHiddenBackgroundRun(bool paid, bool serviceSyncing, bool userStarted, bool confirmed) =>
        paid && serviceSyncing && !userStarted && confirmed;

    public static string Title(bool paid, bool showsProgress, bool hiddenRun, string status) =>
        !paid ? "Take your setup everywhere" : showsProgress ? "Syncing…" : hiddenRun ? SyncedStatus : status;
}
