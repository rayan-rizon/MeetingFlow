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
    private bool _userHasNavigated;


    /// <summary>
    /// A collapsed page is measured, arranged and realised the first time it becomes visible, which froze the UI for
    /// 90-170 ms on the heavy pages. Once the window is up, lay each page out once in the background (one per idle turn,
    /// invisible, never the selected one) so the first real switch has nothing left to do.
    /// </summary>
    private void WarmTabPages()
    {
        // Pages inside a collapsed scroll host (the Meetings tab) cannot be laid out; nothing to warm there.
        if (_userHasNavigated || ContentGrid is null || ContentScrollViewer?.Visibility != Visibility.Visible) return;
        var pages = ContentGrid.Children.OfType<FrameworkElement>().Where(page => page.Visibility == Visibility.Collapsed).ToList();
        var next = 0;
        void Step()
        {
            if (_userHasNavigated || next >= pages.Count) return;
            var page = pages[next++];
            if (page.Visibility != Visibility.Collapsed) { DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, Step); return; }
            // Templates, Loaded handlers and the composition tree are realised by a rendered frame, not by UpdateLayout,
            // so the page stays visible (but see-through and untouchable) for one frame before it is put away again.
            page.Opacity = 0;
            page.IsHitTestVisible = false;
            page.Visibility = Visibility.Visible;
            page.UpdateLayout();
            var frame = DispatcherQueue.CreateTimer();
            frame.Interval = TimeSpan.FromMilliseconds(50);
            frame.IsRepeating = false;
            frame.Tick += (_, _) =>
            {
                // If the person opened this very page meanwhile it is the only visible one and stays; otherwise put it away.
                var visible = ContentGrid.Children.OfType<FrameworkElement>().Count(p => p.Visibility == Visibility.Visible);
                if (visible > 1) page.Visibility = Visibility.Collapsed;
                page.Opacity = 1;
                page.IsHitTestVisible = true;
                DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, Step);
            };
            frame.Start();
        }
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, Step);
    }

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
    /// The content settles in on a critically damped spring from slightly small, like the Mac
    /// window. A native window frame cannot be scaled cheaply, so the window itself fades up
    /// (<see cref="WindowFader"/>) while its content does the moving. Reduce motion keeps the fade.
    /// </summary>
    private void PlayEntrance()
    {
        if (_entrancePlayed) return;
        _entrancePlayed = true;
        try
        {
            var animate = new Windows.UI.ViewManagement.UISettings().AnimationsEnabled;
            WindowFader.Fade(this, 0, 255, animate ? 220 : 120);
            if (!animate) return;

            var visual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(RootGrid);
            var compositor = visual.Compositor;
            visual.CenterPoint = new System.Numerics.Vector3((float)RootGrid.ActualWidth / 2f, 0f, 0f);
            var spring = compositor.CreateSpringVector3Animation();
            spring.InitialValue = new System.Numerics.Vector3(0.96f, 0.96f, 1f);
            spring.FinalValue = System.Numerics.Vector3.One;
            spring.DampingRatio = 1f;                      // no overshoot: nothing was thrown
            spring.Period = TimeSpan.FromMilliseconds(45);
            visual.StartAnimation("Scale", spring);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Settings entrance animation failed: {ex.Message}");
        }
    }

    /// <summary>
    /// Reset the content scroll to the top whenever the user switches tabs, so each
    /// tab opens at its top instead of inheriting the previous tab's scroll offset.
    /// (macOS SettingsView parity.)
    /// </summary>
    private void SideNav_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        ContentScrollViewer?.ChangeView(null, 0, null, disableAnimation: true);
        MoveSettingsSelection(_animateNextSettingsTabChange);
    }

    private void MoveSettingsSelection(bool animate)
    {
        if (SideNav.ContainerFromIndex(SideNav.SelectedIndex) is not ListBoxItem item) return;
        var position = item.TransformToVisual(SettingsNavigationHost).TransformPoint(new Windows.Foundation.Point());
        var offset = animate && _lastNavigationY is { } previous ? previous - position.Y : 0;
        _lastNavigationY = position.Y;
        if (NavigationSelectionCapsule.Margin.Top != position.Y || NavigationSelectionCapsule.Margin.Left != position.X)
            NavigationSelectionCapsule.Margin = new Thickness(position.X, position.Y, 0, 0);
        if (NavigationSelectionCapsule.Width != item.ActualWidth)
            NavigationSelectionCapsule.Width = item.ActualWidth;
        if (NavigationSelectionCapsule.Height != item.ActualHeight)
            NavigationSelectionCapsule.Height = item.ActualHeight;
        AnimationHelper.MoveSettingsSelection(NavigationSelectionCapsule, offset);
    }

    private void SideNav_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        _animateNextSettingsTabChange = true;
        _userHasNavigated = true;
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
                    "CommonStates" => 60,
                    "SelectionStates" => 0,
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
