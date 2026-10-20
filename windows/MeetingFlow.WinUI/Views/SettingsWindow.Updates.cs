using System;
using System.Numerics;
using System.Threading.Tasks;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;

namespace MeetingFlow.WinUI.Views;

// Motion for the update UI, matching macOS (AboutSupportView / UpdateReadyBanner):
//  - the headline and detail swap in one slot: the old text fades out, the new text rises in
//    (only a state change replays it, not the ticking "last checked" time);
//  - the check button keeps one width, shows a spinner while busy and swaps its label in place;
//  - "Restart to Update" and the sidebar banner arrive with a scale-and-fade, never from zero;
//  - the update buttons shrink to 0.97 while pressed and release without a wobble.
// Everything is a plain fade or nothing when Windows animations are off.
public sealed partial class SettingsWindow
{
    private static bool UpdateMotionEnabled => new Windows.UI.ViewManagement.UISettings().AnimationsEnabled;

    // cubic-bezier(0.22, 1, 0.36, 1): the strong ease-out the rest of the app uses.
    private static CubicBezierEasingFunction SurfaceEase(Compositor compositor) =>
        compositor.CreateCubicBezierEasingFunction(new Vector2(.22f, 1f), new Vector2(.36f, 1f));

    private void InitializeUpdateMotion()
    {
        ViewModel.UpdateTextSwapRequested += () => _ = SwapUpdateTextAsync();
        AttachPressFeedback(CheckUpdatesButton);
        AttachPressFeedback(RestartUpdateButton);
        AttachPressFeedback(BannerRestartButton);
    }

    private string? _lastUpdateButtonLabel;

    private void HandleUpdateMotion(string? property)
    {
        if (!UpdateMotionEnabled) return;
        // The view model re-raises this on every status tick; only a changed label swaps.
        if (property == nameof(ViewModels.SettingsViewModel.UpdateButtonLabel))
        {
            var label = ViewModel.UpdateButtonLabel;
            if (label == _lastUpdateButtonLabel) return;
            _lastUpdateButtonLabel = label;
            DispatcherQueue.TryEnqueue(() => Animate(CheckUpdatesLabel, 0f, 1f, 4f, 0f, 150));
        }
        else if (property == nameof(ViewModels.SettingsViewModel.IsUpdateReady))
        {
            // Also re-raised on every status tick: only the not-ready -> ready change arrives.
            var ready = ViewModel.IsUpdateReady;
            var wasReady = _updateReadyShown;
            _updateReadyShown = ready;
            if (!ready || wasReady) return;
            DispatcherQueue.TryEnqueue(() =>
            {
                // Visibility has just flipped: lay out first so the scale pivots on the real centre.
                RestartUpdateButton.UpdateLayout();
                Animate(RestartUpdateButton, 0f, 1f, 0f, 0f, 280, fromScale: .92f);
                UpdateReadyBanner.UpdateLayout();
                Animate(UpdateReadyBanner, 0f, 1f, 8f, 0f, 280);
            });
        }
    }

    private bool _updateReadyShown;

    private async Task SwapUpdateTextAsync()
    {
        var committed = false;
        try
        {
            if (!UpdateMotionEnabled)
            {
                ViewModel.CommitUpdateText();
                committed = true;
                return;
            }
            Animate(UpdateTextPanel, 1f, 0f, 0f, -4f, 90);
            await Task.Delay(90);
            ViewModel.CommitUpdateText();
            committed = true;
            Animate(UpdateTextPanel, 0f, 1f, 4f, 0f, 200);
        }
        catch
        {
            // Decorative only; the text must never be left stale.
            if (!committed) ViewModel.CommitUpdateText();
        }
    }

    /// <summary>Fades (and optionally rises / scales) an element on the compositor, off the UI thread.</summary>
    private static void Animate(UIElement element, float fromOpacity, float toOpacity, float fromY, float toY, int ms, float fromScale = 1f)
    {
        try
        {
            ElementCompositionPreview.SetIsTranslationEnabled(element, true);
            var visual = ElementCompositionPreview.GetElementVisual(element);
            var compositor = visual.Compositor;
            var ease = SurfaceEase(compositor);
            var duration = TimeSpan.FromMilliseconds(ms);

            var opacity = compositor.CreateScalarKeyFrameAnimation();
            opacity.InsertKeyFrame(0f, fromOpacity);
            opacity.InsertKeyFrame(1f, toOpacity, ease);
            opacity.Duration = duration;
            visual.StartAnimation("Opacity", opacity);

            if (fromY != toY)
            {
                var rise = compositor.CreateScalarKeyFrameAnimation();
                rise.InsertKeyFrame(0f, fromY);
                rise.InsertKeyFrame(1f, toY, ease);
                rise.Duration = duration;
                visual.StartAnimation("Translation.Y", rise);
            }

            if (fromScale != 1f && element is FrameworkElement framework)
            {
                visual.CenterPoint = new Vector3((float)framework.ActualWidth / 2f, (float)framework.ActualHeight / 2f, 0f);
                var scale = compositor.CreateVector3KeyFrameAnimation();
                scale.InsertKeyFrame(0f, new Vector3(fromScale, fromScale, 1f));
                scale.InsertKeyFrame(1f, Vector3.One, ease);
                scale.Duration = duration;
                visual.StartAnimation("Scale", scale);
            }
        }
        catch { /* decorative only */ }
    }

    private static void AttachPressFeedback(Button button)
    {
        void Press(float scale)
        {
            if (!UpdateMotionEnabled || !button.IsEnabled) return;
            try
            {
                var visual = ElementCompositionPreview.GetElementVisual(button);
                visual.CenterPoint = new Vector3((float)button.ActualWidth / 2f, (float)button.ActualHeight / 2f, 0f);
                var spring = visual.Compositor.CreateSpringVector3Animation();
                spring.FinalValue = new Vector3(scale, scale, 1f);
                spring.DampingRatio = 1f; // critically damped: no wobble on release
                spring.Period = TimeSpan.FromMilliseconds(100);
                visual.StartAnimation("Scale", spring);
            }
            catch { /* decorative only */ }
        }

        // handledEventsToo: Button marks pointer events handled while it tracks the press.
        button.AddHandler(UIElement.PointerPressedEvent, new PointerEventHandler((_, _) => Press(.97f)), true);
        button.AddHandler(UIElement.PointerReleasedEvent, new PointerEventHandler((_, _) => Press(1f)), true);
        button.PointerExited += (_, _) => Press(1f);
        button.PointerCaptureLost += (_, _) => Press(1f);
    }
}
