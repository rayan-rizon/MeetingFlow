using System.Threading;
using System.Threading.Tasks;
using System;
using System.ComponentModel;
using System.Linq;
using System.Text;
using UglyToad.PdfPig;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage.Pickers;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

public sealed partial class SettingsWindow
{

    // Device sync card (macOS BasicSyncStatusView). The tint says what needs attention: warning
    // while versions differ on another device, green once synced, brand orange otherwise.
    public Brush SyncTint(bool isPaid, bool needsReview, string status) =>
        (Brush)Application.Current.Resources[
            !isPaid ? "AccentOrange"
            : needsReview ? "StatusWarning"
            : status.StartsWith("Synced", StringComparison.Ordinal) ? "StatusSuccess"
            : "AccentOrange"];
    public Brush SyncTileFill(bool isPaid, bool needsReview, string status)
    {
        var color = ((SolidColorBrush)SyncTint(isPaid, needsReview, status)).Color;
        return new SolidColorBrush(Windows.UI.Color.FromArgb(0x24, color.R, color.G, color.B));
    }
    public string SyncTitle(bool isPaid, bool isSyncing, string status) =>
        !isPaid ? "Take your setup everywhere" : isSyncing ? "Syncing…" : status;
    public string SyncSubtitle(bool isPaid) => isPaid
        ? "Profiles, CV and preferences. Meeting history stays on this device."
        : "Profiles, CV and preferences on Mac, Windows and web. Included with paid plans.";
    public string SyncActionLabel(bool isPaid, bool isSyncing) => !isPaid ? "Upgrade" : isSyncing ? "Syncing…" : "Sync now";
    public bool SyncActionEnabled(bool isPaid, bool isSyncing) => !isPaid || !isSyncing;
    public bool SyncNotBusy(bool isSyncing) => !isSyncing;
    public Visibility SyncReviewVisibility(bool isPaid, bool needsReview) => VisibilityFor(isPaid && needsReview);
    public string SyncConflictText(string names) => $"Different on another device: {names}";
    private async void SyncAction_Click(object sender, RoutedEventArgs e)
    {
        if (!Sync.IsPaid) SelectTab(SettingsViewModel.SubscriptionTabIndex);
        else
        {
            _syncByUser = true;
            try { await Sync.SyncAsync(); }
            finally
            {
                _syncByUser = false;
                UpdateSyncCard(animate: true);
            }
        }
    }
    private async void KeepLocalSync_Click(object sender, RoutedEventArgs e) => await Sync.ResolveConflictsAsync(false);
    private async void KeepCloudSync_Click(object sender, RoutedEventArgs e) => await Sync.ResolveConflictsAsync(true);
}
