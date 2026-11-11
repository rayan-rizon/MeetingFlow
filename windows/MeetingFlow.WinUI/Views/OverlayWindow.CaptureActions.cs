using System;
using System.Collections.Generic;
using System.ComponentModel;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Windows.Graphics;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

public sealed partial class OverlayWindow
{

    private void ReadStack_Click(object sender, RoutedEventArgs e) => _ = _screenCapture.AnalyzeStackAsync();

    // ── Capture toolbar (macOS CaptureOptionsButton parity) ──

    private void CaptureWindow_Click(object sender, RoutedEventArgs e) => _ = _screenCapture.BeginCaptureAsync(stackOnly: false);

    private void CaptureOptionsFlyout_Opening(object sender, object e)
    {
        int count = AreaCaptureService.Shared.Attachments.Count;
        CaptureOptionRecapture.IsEnabled = _screenCapture.CanRecapture;
        CaptureOptionLastReading.Visibility = _screenCapture.CanReopen ? Visibility.Visible : Visibility.Collapsed;
        CaptureOptionStackRows.Visibility = count > 0 ? Visibility.Visible : Visibility.Collapsed;
        CaptureOptionReadStackLabel.Text = count > 1 ? $"Read {count} as one" : "Read as one";
    }

    /// <summary>Close the flyout first so it is not in the frozen picker shot.</summary>
    private void RunCaptureOption(Action action)
    {
        CaptureOptionsFlyout.Hide();
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => action());
    }

    private void CaptureOptionRead_Click(object sender, RoutedEventArgs e) =>
        RunCaptureOption(() => _ = _screenCapture.BeginCaptureAsync(stackOnly: false));
    private void CaptureOptionStack_Click(object sender, RoutedEventArgs e) =>
        RunCaptureOption(() => _ = _screenCapture.BeginCaptureAsync(stackOnly: true));
    private void CaptureOptionLastReading_Click(object sender, RoutedEventArgs e) =>
        RunCaptureOption(() => _screenCapture.ReopenLast());
    private void CaptureOptionRecapture_Click(object sender, RoutedEventArgs e) =>
        RunCaptureOption(() => _ = _screenCapture.RecaptureLastAsync());
    private void CaptureOptionReadStack_Click(object sender, RoutedEventArgs e) =>
        RunCaptureOption(() => _ = _screenCapture.AnalyzeStackAsync());
    private void CaptureOptionClearStack_Click(object sender, RoutedEventArgs e) =>
        RunCaptureOption(() => AreaCaptureService.Shared.Clear());

    private void UpdateCaptureStackBadge(int count, bool grew)
    {
        CaptureStackBadge.Visibility = count > 0 ? Visibility.Visible : Visibility.Collapsed;
        CaptureStackBadgeText.Text = count.ToString(System.Globalization.CultureInfo.InvariantCulture);
        // Foreground first: AppIcon rebuilds its glyph on a Glyph change, picking it up.
        _restingCaptureGlyphBrush ??= CaptureOptionsGlyph.Foreground;
        CaptureOptionsGlyph.Foreground = count > 0 ? CaptureStackBadge.Background : _restingCaptureGlyphBrush;
        // Always the stack, never "···": it read as a second settings menu (macOS CaptureOptionsButton).
        CaptureOptionsGlyph.Glyph = "ph:browsers";
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(CaptureOptionsButton, count > 0 ? $"Capture options, {count} in stack" : "Capture options");
        if (!grew || count == 0 || AnimationHelper.ReducedMotion) return;

        var storyboard = new Microsoft.UI.Xaml.Media.Animation.Storyboard();
        void Animate(DependencyObject target, string property, double from, double to, int milliseconds, Microsoft.UI.Xaml.Media.Animation.EasingFunctionBase easing)
        {
            var animation = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimation
            {
                From = from, To = to, Duration = TimeSpan.FromMilliseconds(milliseconds), EasingFunction = easing,
            };
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(animation, target);
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(animation, property);
            storyboard.Children.Add(animation);
        }
        var pop = new Microsoft.UI.Xaml.Media.Animation.ElasticEase { Oscillations = 1, Springiness = 5, EasingMode = Microsoft.UI.Xaml.Media.Animation.EasingMode.EaseOut };
        var fade = new Microsoft.UI.Xaml.Media.Animation.CubicEase { EasingMode = Microsoft.UI.Xaml.Media.Animation.EasingMode.EaseOut };
        Animate(CaptureStackBadgeScale, "ScaleX", 1.45, 1.0, 420, pop);
        Animate(CaptureStackBadgeScale, "ScaleY", 1.45, 1.0, 420, pop);
        Animate(CaptureStackRippleScale, "ScaleX", 1.0, 1.8, 550, fade);
        Animate(CaptureStackRippleScale, "ScaleY", 1.0, 1.8, 550, fade);
        Animate(CaptureStackRipple, "Opacity", 0.9, 0.0, 550, fade);
        storyboard.Begin();
    }

    private void RetrySpeakerCapture_Click(object sender, RoutedEventArgs e) =>
        ViewModel.RetrySpeakerCapture();
}
