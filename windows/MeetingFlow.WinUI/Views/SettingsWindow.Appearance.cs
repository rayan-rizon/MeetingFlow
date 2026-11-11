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

    private void ApplyStealthRim()
    {
        bool stealth = AppPreferences.Shared.StealthMode || RuntimeLaunchOptions.StealthPreview;
        bool playSweep = stealth && _lastSettingsStealthState == false;
        _lastSettingsStealthState = stealth;

        var vis = stealth ? Visibility.Visible : Visibility.Collapsed;
        if (StealthRim is not null) StealthRim.Visibility = vis;
        if (StealthRimGlow is not null) StealthRimGlow.Visibility = vis;
        if (!stealth && StealthRimSweep is not null) StealthRimSweep.Visibility = Visibility.Collapsed;
        if (playSweep) AnimationHelper.PlayStealthRimSweep(StealthRimSweep);
    }

    // ── "Hold the slider to preview" (macOS AppearancePreviewController) ──
    //
    // Holding the opacity or text-size slider steps Settings out of the way and shows a sample overlay at
    // the live values; letting go brings Settings back. The preview only follows a slider the user is
    // touching: bindings set the value on load too, and that must not hide the window.
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern short GetAsyncKeyState(int vKey);

    private void WireAppearanceSliders()
    {
        foreach (var slider in new[] { OverlayOpacitySlider, TranscriptFontSlider })
        {
            // The slider handles its own pointer events; listen for them anyway.
            slider.AddHandler(UIElement.PointerPressedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler((_, _) =>
            {
                _appearanceHeldByPointer = true;
                BeginAppearancePreview(slider);
            }), true);
        }
    }

    private void BeginAppearancePreview(Slider slider)
    {
        _appearanceLastChange = Environment.TickCount64;
        App.Current?.BeginAppearancePreview();
        App.Current?.UpdateAppearancePreview(OverlayOpacitySlider.Value, TranscriptFontSlider.Value);
        _appearancePoll ??= DispatcherQueue.CreateTimer();
        _appearancePoll.Interval = TimeSpan.FromMilliseconds(60);
        _appearancePoll.IsRepeating = true;
        _appearancePoll.Tick -= AppearancePoll_Tick;
        _appearancePoll.Tick += AppearancePoll_Tick;
        _appearancePoll.Start();
    }

    /// <summary>
    /// Ends the preview when the mouse button is up. Polling the button, rather than waiting for a
    /// release event, means a release the slider swallowed can never leave Settings invisible. A
    /// keyboard-driven change has no button, so it ends a moment after the last key.
    /// </summary>
    private void AppearancePoll_Tick(Microsoft.UI.Dispatching.DispatcherQueueTimer sender, object args)
    {
        var buttonDown = (GetAsyncKeyState(0x01) & 0x8000) != 0;
        var idle = Environment.TickCount64 - _appearanceLastChange > 1200;
        if (buttonDown || (!_appearanceHeldByPointer && !idle)) return;
        EndAppearancePreview();
    }

    private void EndAppearancePreview()
    {
        _appearancePoll?.Stop();
        _appearanceHeldByPointer = false;
        App.Current?.EndAppearancePreview();
    }

    private void AppearanceSlider_ValueChanged(object sender, Microsoft.UI.Xaml.Controls.Primitives.RangeBaseValueChangedEventArgs e)
    {
        if (sender is not Slider { FocusState: not FocusState.Unfocused } slider || e.OldValue == e.NewValue) return;
        _appearanceLastChange = Environment.TickCount64;
        // A keyboard change starts the preview too; the pointer path already has.
        if (_appearancePoll is not { IsRunning: true }) BeginAppearancePreview(slider);
        // The value binds to the preference in the same turn; draw from the slider itself so the sample is never a step behind.
        App.Current?.UpdateAppearancePreview(OverlayOpacitySlider.Value, TranscriptFontSlider.Value);
    }
}
