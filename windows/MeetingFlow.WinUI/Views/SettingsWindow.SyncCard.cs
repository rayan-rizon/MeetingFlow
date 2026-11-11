using System;
using System.Numerics;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Services;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Hosting;
using Color = Windows.UI.Color;

namespace MeetingFlow.WinUI.Views;

// The Device sync card (macOS BasicSyncStatusView), with its state changes animated.
//
// What the card says is the macOS card's: the tile is orange while sync is working or unavailable, green
// once synced and amber when versions differ on another device; the title is "Syncing…" or the status; the
// button is "Sync now" with the sync icon, and a neutral disabled pill while it runs. On top of that:
//  - the tile's icon crossfades between states (cloud, spinning arrows, cloud-check, warning) and pops in;
//  - the title swaps through a short fade and rise, so the new text arrives rather than appears;
//  - the arrows in the tile and in the button turn while a sync runs;
//  - a sync that finishes in a blink still shows its progress state long enough to be read.
public sealed partial class SettingsWindow
{
    private enum SyncVisual { Free, Idle, Synced, Syncing, Review }

    /// <summary>How long "Syncing…" stays up at least, so a fast sync is still seen as an answer to the click.</summary>
    private const long MinimumSyncingMilliseconds = 700;

    /// <summary>The user pressed Sync now and the run has not returned yet.</summary>
    private bool _syncByUser;
    /// <summary>A sync has completed in this session, so later background runs stay out of sight.</summary>
    private bool _syncConfirmed;

    private SyncVisual? _syncShown;
    private string? _syncShownTitle;
    private long? _syncBeganAt;
    private int _syncSwapVersion;
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _syncRecheck;
    private System.ComponentModel.PropertyChangedEventHandler? _syncChanged;
    private System.ComponentModel.PropertyChangedEventHandler? _planChanged;

    private void InitializeSyncCard()
    {
        _syncChanged = (_, _) => DispatcherQueue.TryEnqueue(() => UpdateSyncCard(animate: true));
        _planChanged = (_, e) =>
        {
            if (e.PropertyName is "PlanId" or "Subscription" or "CreditStatus")
                DispatcherQueue.TryEnqueue(() => UpdateSyncCard(animate: true));
        };
        Sync.PropertyChanged += _syncChanged;
        SubscriptionService.Shared.PropertyChanged += _planChanged;
        UpdateSyncCard(animate: false);
    }

    private void DetachSyncCard()
    {
        if (_syncChanged is not null) Sync.PropertyChanged -= _syncChanged;
        if (_planChanged is not null) SubscriptionService.Shared.PropertyChanged -= _planChanged;
        _syncRecheck?.Stop();
        _syncChanged = null;
        _planChanged = null;
    }

    private void UpdateSyncCard(bool animate)
    {
        var paid = Sync.IsPaid;
        var review = Sync.HasConflicts;
        var status = Sync.Status;
        var now = Environment.TickCount64;

        // Only a sync the user started shows progress. The app also syncs on its own every time it becomes
        // active, which is every time Settings opens; playing "Syncing…" then "Synced" for that made the card
        // flash on each visit. The first run of a session is the exception, since nothing is confirmed yet.
        if (status.StartsWith("Synced", StringComparison.Ordinal) || Sync.LastSyncedAt is not null) _syncConfirmed = true;
        var hiddenRun = SyncCardPolicy.IsHiddenBackgroundRun(paid, Sync.IsSyncing, _syncByUser, _syncConfirmed);
        var syncing = SyncCardPolicy.ShowsProgress(paid, Sync.IsSyncing, _syncByUser, _syncConfirmed);

        if (syncing) _syncBeganAt ??= now;
        if (!syncing && _syncShown == SyncVisual.Syncing && _syncBeganAt is { } began && now - began < MinimumSyncingMilliseconds)
        {
            // Finished already; hold the progress state a moment, then come back and settle.
            syncing = true;
            _syncRecheck ??= DispatcherQueue.CreateTimer();
            _syncRecheck.Interval = TimeSpan.FromMilliseconds(MinimumSyncingMilliseconds - (now - began) + 20);
            _syncRecheck.IsRepeating = false;
            _syncRecheck.Tick -= SyncRecheck_Tick;
            _syncRecheck.Tick += SyncRecheck_Tick;
            _syncRecheck.Stop();
            _syncRecheck.Start();
        }
        if (!syncing) _syncBeganAt = null;

        var visual = !paid ? SyncVisual.Free
            : review ? SyncVisual.Review
            : syncing ? SyncVisual.Syncing
            : status.StartsWith("Synced", StringComparison.Ordinal) || hiddenRun ? SyncVisual.Synced
            : SyncVisual.Idle;

        // What does not need a transition.
        SyncSubtitleText.Text = SyncSubtitle(paid);
        var tint = TintFor(visual);
        SyncTile.Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Color.FromArgb(0x24, tint.R, tint.G, tint.B));
        SyncTileIcon.Foreground = new Microsoft.UI.Xaml.Media.SolidColorBrush(tint);
        SyncActionText.Text = SyncActionLabel(paid, syncing);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(SyncActionButton, SyncActionText.Text);
        SyncActionButton.IsEnabled = SyncActionEnabled(paid, syncing);
        // macOS: a neutral pill while idle/syncing/synced; the brand pill only when it needs the user (Retry, Upgrade).
        if (visual is SyncVisual.Free or SyncVisual.Review)
        {
            SyncActionButton.Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Color.FromArgb(0xFF, 0xFF, 0x55, 0x00));
            SyncActionButton.Foreground = new Microsoft.UI.Xaml.Media.SolidColorBrush(Color.FromArgb(0xFF, 0xFF, 0xFF, 0xFF));
        }
        else
        {
            SyncActionButton.ClearValue(Microsoft.UI.Xaml.Controls.Control.BackgroundProperty);
            SyncActionButton.ClearValue(Microsoft.UI.Xaml.Controls.Control.ForegroundProperty);
        }
        SyncButtonIcon.Visibility = paid ? Visibility.Visible : Visibility.Collapsed;
        SetSpinning(SyncButtonIcon, syncing);

        var title = SyncCardPolicy.Title(paid, syncing, hiddenRun, status);
        var wasShown = _syncShown;
        if (visual != _syncShown)
        {
            _syncShown = visual;
            SwapSyncIcon(visual, wasShown, animate && wasShown is not null);
        }
        if (title != _syncShownTitle)
        {
            var first = _syncShownTitle is null;
            _syncShownTitle = title;
            SwapSyncTitle(title, animate && !first);
        }
    }

    private void SyncRecheck_Tick(Microsoft.UI.Dispatching.DispatcherQueueTimer sender, object args) => UpdateSyncCard(animate: true);

    private Color TintFor(SyncVisual visual)
    {
        static Color Of(object? brush) => brush is Microsoft.UI.Xaml.Media.SolidColorBrush solid ? solid.Color : Color.FromArgb(255, 0xFF, 0x55, 0x00);
        var key = visual switch
        {
            SyncVisual.Synced => "StatusSuccess",
            SyncVisual.Review => "StatusWarning",
            _ => "AccentOrange",
        };
        return Of(Application.Current.Resources.TryGetValue(key, out var brush) ? brush : null);
    }

    private static string GlyphFor(SyncVisual visual) => visual switch
    {
        SyncVisual.Syncing => "ph:arrows-clockwise",
        SyncVisual.Synced => "cloud-check",
        SyncVisual.Review => "ph:warning",
        _ => "ph:cloud",
    };

    /// <summary>The icon fades out, the new one fades in and pops from a little smaller; arrows turn while syncing.</summary>
    private async void SwapSyncIcon(SyncVisual visual, SyncVisual? previous, bool animate)
    {
        var version = ++_syncSwapVersion;
        try
        {
            if (!animate || !UpdateMotionEnabled)
            {
                SyncTileIcon.Glyph = GlyphFor(visual);
                SetSpinning(SyncTileIcon, visual == SyncVisual.Syncing);
                return;
            }
            Animate(SyncTileIcon, 1f, 0f, 0f, 0f, 80);
            await Task.Delay(80);
            if (version != _syncSwapVersion) return;
            SetSpinning(SyncTileIcon, false);
            SyncTileIcon.Glyph = GlyphFor(visual);
            Animate(SyncTileIcon, 0f, 1f, 0f, 0f, 260, fromScale: .7f);
            if (visual == SyncVisual.Syncing) SetSpinning(SyncTileIcon, true);
            // Arriving at "synced" from a running sync: the whole tile gives a small confirming pop.
            if (visual == SyncVisual.Synced && previous == SyncVisual.Syncing) Animate(SyncTile, .6f, 1f, 0f, 0f, 320, fromScale: .86f);
        }
        catch
        {
            // Decorative only; the icon must never be left stale.
            SyncTileIcon.Glyph = GlyphFor(visual);
        }
    }

    /// <summary>The old title leaves upward through a fade, the new one rises in (macOS text swap).</summary>
    private async void SwapSyncTitle(string title, bool animate)
    {
        try
        {
            if (!animate || !UpdateMotionEnabled)
            {
                SyncTitleText.Text = title;
                return;
            }
            Animate(SyncTitleText, 1f, 0f, 0f, -4f, 90);
            await Task.Delay(90);
            SyncTitleText.Text = _syncShownTitle ?? title;
            Animate(SyncTitleText, 0f, 1f, 4f, 0f, 200);
        }
        catch
        {
            SyncTitleText.Text = title;
        }
    }

    /// <summary>A steady turn (0.9 s per revolution) on the compositor, so it stays smooth while the sync works.</summary>
    private static void SetSpinning(FrameworkElement element, bool spinning)
    {
        try
        {
            var visual = ElementCompositionPreview.GetElementVisual(element);
            visual.StopAnimation("RotationAngleInDegrees");
            visual.RotationAngleInDegrees = 0;
            if (!spinning || !UpdateMotionEnabled) return;
            var compositor = visual.Compositor;
            visual.CenterPoint = new Vector3((float)element.ActualWidth / 2f, (float)element.ActualHeight / 2f, 0f);
            var turn = compositor.CreateScalarKeyFrameAnimation();
            turn.InsertKeyFrame(0f, 0f);
            turn.InsertKeyFrame(1f, 360f, compositor.CreateLinearEasingFunction());
            turn.Duration = TimeSpan.FromMilliseconds(900);
            turn.IterationBehavior = AnimationIterationBehavior.Forever;
            visual.StartAnimation("RotationAngleInDegrees", turn);
        }
        catch { /* decorative only */ }
    }
}
