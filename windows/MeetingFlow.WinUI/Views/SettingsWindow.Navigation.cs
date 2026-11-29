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
    /// <summary>Review-only: times each tab switch from the selection to the first frame the UI thread was free again.</summary>
    private void StartTabSwitchProbe()
    {
        var timer = new Microsoft.UI.Xaml.DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
        int step = 0;
        timer.Interval = TimeSpan.FromSeconds(6); timer.Tick += (_, _) => timer.Interval = TimeSpan.FromSeconds(2);
        timer.Tick += (_, _) =>
        {
            var tab = step++ % 8;
            var clock = System.Diagnostics.Stopwatch.StartNew();
            ViewModel.SelectedTabIndex = tab;
            var set = clock.ElapsedMilliseconds;
            DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
                AppLogger.UI.Info($"TABPROBE tab={tab} setMs={set} idleMs={clock.ElapsedMilliseconds}"));
        };
        timer.Start();
    }

    /// <summary>
    /// Reset the content scroll to the top whenever the user switches tabs, so each
    /// tab opens at its top instead of inheriting the previous tab's scroll offset.
    /// (macOS SettingsView parity.)
    /// </summary>
    private void SideNav_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        MoveSettingsSelection(_animateNextSettingsTabChange);
        int targetIndex = SideNav.SelectedIndex;
        if (targetIndex >= 0 && ViewModel.SelectedTabIndex != targetIndex)
        {
            DispatcherQueue.TryEnqueue(() =>
            {
                if (SideNav.SelectedIndex == targetIndex && ViewModel.SelectedTabIndex != targetIndex)
                {
                    ContentScrollViewer?.ChangeView(null, 0, null, disableAnimation: true);
                    ViewModel.SelectedTabIndex = targetIndex;
                }
            });
        }
        else
        {
            ContentScrollViewer?.ChangeView(null, 0, null, disableAnimation: true);
        }
    }

    private void MoveSettingsSelection(bool animate)
    {
        if (SideNav.ContainerFromIndex(SideNav.SelectedIndex) is not ListBoxItem item) return;
        var position = item.TransformToVisual(SettingsNavigationHost).TransformPoint(new Windows.Foundation.Point());
        if (NavigationSelectionCapsule.Width != item.ActualWidth)
            NavigationSelectionCapsule.Width = item.ActualWidth;
        if (NavigationSelectionCapsule.Height != item.ActualHeight)
            NavigationSelectionCapsule.Height = item.ActualHeight;
        AnimationHelper.MoveSettingsSelection(NavigationSelectionCapsule, position.X, position.Y, animate && _hasInitializedNavPill);
        _hasInitializedNavPill = true;
    }

    private void SideNav_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        _animateNextSettingsTabChange = true;
        var pt = e.GetCurrentPoint(SideNav).Position;
        for (int i = 0; i < SideNav.Items.Count; i++)
        {
            if (SideNav.ContainerFromIndex(i) is ListBoxItem item)
            {
                var transform = item.TransformToVisual(SideNav);
                var bounds = transform.TransformBounds(new Windows.Foundation.Rect(0, 0, item.ActualWidth, item.ActualHeight));
                if (bounds.Contains(pt))
                {
                    if (SideNav.SelectedIndex != i)
                    {
                        SideNav.SelectedIndex = i;
                    }
                    break;
                }
            }
        }
    }

    private void SideNav_PointerReleased(object sender, PointerRoutedEventArgs e)
    {
        // A press on the already-selected destination produces no property change.
        // Defer cleanup until this routed input event finishes so a selection committed
        // on pointer-up can capture its pointer intent before a later keyboard action.
        DispatcherQueue.TryEnqueue(() => { _animateNextSettingsTabChange = false; });
    }

    private void SideNav_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        _animateNextSettingsTabChange = false;
    }

    private void ApplySettingsNavigationTransitions()
    {
        if (SideNav is null) return;

        bool animationsEnabled = !AnimationHelper.ReducedMotion;
        foreach (var item in SideNav.Items)
        {
            if (SideNav.ContainerFromItem(item) is not ListBoxItem container) continue;
            container.ApplyTemplate();
            if (Microsoft.UI.Xaml.Media.VisualTreeHelper.GetChild(container, 0) is not FrameworkElement templateRoot)
                continue;

            foreach (var group in VisualStateManager.GetVisualStateGroups(templateRoot))
            {
                double durationMs = group.Name switch
                {
                    "CommonStates" => 150,
                    "SelectionStates" => 120,
                    _ => 0
                };
                if (!animationsEnabled) durationMs = 0;
                foreach (var transition in group.Transitions)
                    transition.GeneratedDuration = new Duration(TimeSpan.FromMilliseconds(durationMs));
            }
        }
    }

    public void SelectTab(int index)
    {
        try
        {
            // OnViewModelPropertyChanged loads History / refreshes Subscription for the new tab.
            ViewModel.SelectedTabIndex = index;
            ConsumePendingNewProfile();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("SelectTab failed", ex);
        }
    }

    private void AnimateTabChange(bool animatePointerSelection)
    {
        if (ContentGrid is null) return;
        ContentScrollViewer?.ChangeView(null, 0, null, true);
        var page = ContentGrid.Children.OfType<FrameworkElement>()
            .FirstOrDefault(element => element.Visibility == Visibility.Visible);
        if (page is null) return;
        var sections = page is Panel panel ? panel.Children.OfType<FrameworkElement>() : new[] { page };
        // Page content appears at once; only the sidebar capsule slides. The
        // staggered fade-and-rise read as the page jumping on every switch,
        // which people do many times a session (macOS parity). Still called so
        // a section left mid-animation is settled.
        foreach (var section in sections.Where(element => element.Visibility == Visibility.Visible))
            AnimationHelper.RevealSettingsSection(section, animate: false);
    }

    private void OpenMeetings_Click(object sender, RoutedEventArgs e) => SelectTab(SettingsViewModel.HistoryTabIndex);
}
