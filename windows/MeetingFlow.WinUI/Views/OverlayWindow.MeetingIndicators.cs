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

    /// <summary>
    /// Paint the meeting capsule for its current state, and keep the knocked-out transport
    /// glyph in the same colour as the capsule behind it.
    /// </summary>
    /// <remarks>
    /// These were amber (#F6A50D) for start and salmon (#FF5F56) for stop — neither is in the
    /// palette. macOS uses <c>Color.brandOrange</c> (#FF5500) and <c>Color.destructiveAction</c>
    /// (#EE2B2B), which is why the Windows button never matched the screenshots even when its
    /// shape did. Hover lifts the value slightly rather than changing hue; macOS expresses hover
    /// through shadow and scale, so a hue shift here would read as a different button.
    /// </remarks>
    private void UpdateMeetingButtonColor()
    {
        if (MeetingButtonBg is null)
            return;

        var color = ViewModel.MeetingButtonIsListening
            ? (_isMeetingButtonHovered
                ? Color.FromArgb(255, 0xF5, 0x3E, 0x3E)
                : Color.FromArgb(255, 0xEE, 0x2B, 0x2B))   // Color.destructiveAction
            : (_isMeetingButtonHovered
                ? Color.FromArgb(255, 0xFF, 0x6A, 0x1F)
                : Color.FromArgb(255, 0xFF, 0x55, 0x00));  // Color.brandOrange

        MeetingButtonBg.Color = color;
        if (MeetingButtonIconFill is not null)
            MeetingButtonIconFill.Color = color;

        // macOS: subtle continuous specular edge on hover without harsh horizontal lines.
        if (MeetingButtonHighlightTop is not null)
            MeetingButtonHighlightTop.Color = Color.FromArgb(0, 255, 255, 255);
        if (MeetingButtonEdgeTop is not null)
            MeetingButtonEdgeTop.Color = Color.FromArgb(_isMeetingButtonHovered ? (byte)0x3D : (byte)0x2A, 255, 255, 255);

        UpdateMeetingButtonHalo();
    }

    /// <summary>Drains the armed Stop button over the confirm window. Linear: it is a clock, not a movement.</summary>
    private void UpdateStopCountdown()
    {
        _stopCountdownStoryboard?.Stop();
        _stopCountdownStoryboard = null;
        if (MeetingButtonCountdownScale is not null)
            MeetingButtonCountdownScale.ScaleX = 1;

        _stopRingTimer?.Stop();
        _stopRingTimer = null;
        _stopRingStopwatch = null;

        if (!ViewModel.IsStopArmed)
        {
            if (MeetingButtonCountdown is not null)
                MeetingButtonCountdown.Opacity = 0;
            SetStopRingArmed(false);
            return;
        }

        if (MeetingButtonCountdown is not null && MeetingButtonCountdownScale is not null)
        {
            MeetingButtonCountdown.Opacity = 1;
            var storyboard = new Microsoft.UI.Xaml.Media.Animation.Storyboard();
            var drain = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimation
            {
                From = 1,
                To = 0,
                Duration = new Duration(OverlayViewModel.StopConfirmWindow),
                EnableDependentAnimation = true,
            };
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(drain, MeetingButtonCountdownScale);
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(drain, "ScaleX");
            storyboard.Children.Add(drain);
            _stopCountdownStoryboard = storyboard;
            storyboard.Begin();
        }

        SetStopRingArmed(true);
    }

    private void SetStopRingArmed(bool armed)
    {
        if (!armed)
        {
            if (LiveStopCountdownCanvas is not null)
                LiveStopCountdownCanvas.Opacity = 0;
            if (MinimizedStopCountdownCanvas is not null)
                MinimizedStopCountdownCanvas.Opacity = 0;
            if (LiveStopCountdownPath is not null)
                LiveStopCountdownPath.Data = null;
            if (MinimizedStopCountdownPath is not null)
                MinimizedStopCountdownPath.Data = null;
            return;
        }

        if (LiveStopCountdownCanvas is not null)
            LiveStopCountdownCanvas.Opacity = 1;
        if (MinimizedStopCountdownCanvas is not null)
            MinimizedStopCountdownCanvas.Opacity = 1;

        _stopRingStopwatch = System.Diagnostics.Stopwatch.StartNew();
        UpdateStopRingProgress(1.0);

        _stopRingTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(16) };
        _stopRingTimer.Tick += (_, _) =>
        {
            if (_stopRingStopwatch is null || !ViewModel.IsStopArmed)
            {
                _stopRingTimer?.Stop();
                SetStopRingArmed(false);
                return;
            }

            double totalSec = OverlayViewModel.StopConfirmWindow.TotalSeconds;
            double elapsed = _stopRingStopwatch.Elapsed.TotalSeconds;
            double progress = Math.Clamp(1.0 - (elapsed / totalSec), 0.0, 1.0);
            UpdateStopRingProgress(progress);

            if (progress <= 0.0)
            {
                _stopRingTimer?.Stop();
                SetStopRingArmed(false);
            }
        };
        _stopRingTimer.Start();
    }

    private void UpdateStopRingProgress(double progress)
    {
        if (LiveStopCountdownPath is not null)
        {
            // 32x32 button: center (16, 16), radius 14.5, stroke width 2
            LiveStopCountdownPath.Data = CreateRingArcGeometry(16, 16, 14.5, progress);
        }
        if (MinimizedStopCountdownPath is not null)
        {
            // 22x22 button: center (11, 11), radius 9.5, stroke width 1.5
            MinimizedStopCountdownPath.Data = CreateRingArcGeometry(11, 11, 9.5, progress);
        }
    }

    private static Geometry? CreateRingArcGeometry(double cx, double cy, double r, double progress)
    {
        if (progress <= 0.001) return null;

        double p = Math.Min(0.9999, progress);
        Point start = new(cx, cy - r);
        double angle = p * 2.0 * Math.PI;
        Point end = new(cx + r * Math.Sin(angle), cy - r * Math.Cos(angle));

        var figure = new PathFigure
        {
            StartPoint = start,
            IsClosed = false,
            IsFilled = false
        };
        figure.Segments.Add(new ArcSegment
        {
            Point = end,
            Size = new Size(r, r),
            IsLargeArc = p > 0.5,
            SweepDirection = SweepDirection.Clockwise
        });

        var geometry = new PathGeometry();
        geometry.Figures.Add(figure);
        return geometry;
    }

    private void UpdateMeetingButtonHalo()
    {
        if (MeetingButtonHalo is null || MeetingButton is null) return;

        _meetingHaloStoryboard?.Stop();
        _meetingHaloStoryboard = null;
        MeetingButtonHalo.Opacity = 0;
        MeetingButtonHalo.Visibility = Visibility.Collapsed;
    }

    private static void AddHaloTween(
        Microsoft.UI.Xaml.Media.Animation.Storyboard storyboard, DependencyObject target, string property, double from, double to)
    {
        var tween = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimation
        {
            From = from,
            To = to,
            Duration = new Duration(TimeSpan.FromSeconds(2.2)),
            EnableDependentAnimation = true,
            EasingFunction = new Microsoft.UI.Xaml.Media.Animation.CubicEase
            {
                EasingMode = Microsoft.UI.Xaml.Media.Animation.EasingMode.EaseOut,
            },
        };
        Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(tween, target);
        Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(tween, property);
        storyboard.Children.Add(tween);
    }
}
