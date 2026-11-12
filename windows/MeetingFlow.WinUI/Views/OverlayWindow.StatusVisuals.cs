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

    // ── Orb Visual State ──────────────────────────────────────

    private void UpdateOrbVisuals()
    {
        if (StatusOrb is null) return;

        var state = ViewModel.OrbState;
        Color orbColor;
        bool shouldPulse;

        switch (state)
        {
            case "Listening":
                orbColor = OrbListening;
                shouldPulse = true;
                break;
            case "Processing":
                orbColor = OrbProcessing;
                shouldPulse = true;
                break;
            case "Offline":
                orbColor = OrbOffline;
                shouldPulse = false;
                break;
            case "Error":
                orbColor = OrbError;
                shouldPulse = false;
                break;
            default:
                orbColor = OrbIdle;
                shouldPulse = false;
                break;
        }

        StatusOrb.Fill = new SolidColorBrush(orbColor);

        // Outer/middle ring colors at lower opacity
        if (OrbOuterRing is not null)
            OrbOuterRing.Fill = new SolidColorBrush(Color.FromArgb(50, orbColor.R, orbColor.G, orbColor.B));
        if (OrbMiddleRing is not null)
            OrbMiddleRing.Fill = new SolidColorBrush(Color.FromArgb(90, orbColor.R, orbColor.G, orbColor.B));

        // Update MeetingButton color: orange=Start, red=Stop (macOS capsule colors)
        if (OverlayEmptyMic is not null)
        {
            OverlayEmptyMic.Foreground = (Brush)RootGrid.Resources[ViewModel.IsListening ? "AccentOrange" : "TextSecondary"];
            OverlayEmptyMicBackground.Background = new SolidColorBrush(ViewModel.IsListening
                ? Color.FromArgb(31, 255, 85, 0)
                : ThemeManager.OverlayIsDark ? Color.FromArgb(8, 255, 255, 255) : Color.FromArgb(8, 0, 0, 0));
            if (ViewModel.IsListening) AnimationHelper.StartPulse(OverlayEmptyMic, 1.15f, 4);
            else AnimationHelper.StopPulse(OverlayEmptyMic);
        }
        UpdateMeetingButtonColor();
        if (MeetingButtonIcon is not null)
        {
            // E71A "Stop" is the filled square SF's stop.circle.fill knocks out; E769 is Pause,
            // which said the wrong thing about what the button does.
            MeetingButtonIcon.Glyph = ViewModel.MeetingButtonIsListening
                ? "\uE71A"   // stop
                : "\uE768";  // play
        }

        if (shouldPulse)
            AnimationHelper.StartPulse(StatusOrb);
        else
            AnimationHelper.StopPulse(StatusOrb);
    }

    private void UpdateConfidenceCoachColor()
    {
        if (ConfidenceText is null) return;
        var score = ViewModel.ConfidenceScore;
        Color textColor = score >= 0.75
            ? Color.FromArgb(255, 16, 185, 129)   // green
            : score >= 0.5
                ? Color.FromArgb(255, 246, 165, 13) // amber
                : Color.FromArgb(255, 239, 68, 68);  // red
        ConfidenceText.Foreground = new SolidColorBrush(textColor);
    }
}
