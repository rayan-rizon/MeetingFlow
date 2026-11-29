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

    // ── Transcript ticker (macOS TranscriptTicker) ─────────────────────────

    /// <summary>Opening the transcript column widens the overlay; folding it back narrows it.</summary>
    private void TranscriptLayout_Click(object sender, RoutedEventArgs e)
    {
        ToggleTranscriptLayoutWithMotion();
    }

    private void TranscriptTicker_Click(object sender, RoutedEventArgs e)
    {
        if (!ViewModel.UsesTranscriptTicker) return;
        ToggleTranscriptLayoutWithMotion();
    }

    private EventHandler<object>? _transcriptLayoutHandler;
    private int _transcriptLayoutStartWidth;
    private int _transcriptLayoutStartHeight;
    internal bool IsTranscriptLayoutAnimating => _transcriptLayoutHandler is not null;

    private void ToggleTranscriptLayoutWithMotion()
    {
        StopTranscriptLayoutMotion();
        StopHeightAnimation();
        _transcriptLayoutStartWidth = (int)Math.Round(AppWindow.Size.Width / RasterizationScale);
        var height = (int)Math.Round(AppWindow.Size.Height / RasterizationScale);
        _transcriptLayoutStartHeight = height;
        ViewModel.ToggleTranscriptLayout();
        ApplyResponseSurfaceForLayout();
        var toColumn = !ViewModel.UsesTranscriptTicker;
        if (!MotionIsInstant)
        {
            if (toColumn)
            {
                if (ContentDivider is not null) RefinedMotion.Enter(ContentDivider, 240);
                if (ResponsePanel is not null) RefinedMotion.Enter(ResponsePanel, 240, dx: 12);
            }
            else
            {
                if (ResponsePanel is not null) RefinedMotion.Enter(ResponsePanel, 240, dx: -12);
                if (TranscriptTickerHost is not null) RefinedMotion.Enter(TranscriptTickerHost, 200, dy: 4);
            }
        }
        var area = GetLogicalWorkArea(AppWindow);
        // macOS animates the one surface to the new layout's frame, width and height together. Two columns have a
        // taller floor than one, so the height rides the same tween instead of being clamped up on the first tick
        // (the window flickered between the two heights while the width moved).
        var targetHeight = Math.Max(height, Math.Min(OverlayLayoutPolicy.MaxHeight, Math.Max(MinExpandedHeight, ResolveExpandedHeight())));
        var fitted = OverlayLayoutPolicy.Fit(ExpandedTargetWidth, targetHeight, area.Width, area.Height);
        var target = fitted.Width;
        targetHeight = fitted.Height;
        if (MotionIsInstant || (target == _transcriptLayoutStartWidth && targetHeight == height))
        {
            ApplyPreferredWidth();
            return;
        }
        var startHeight = height;

        var clock = System.Diagnostics.Stopwatch.StartNew();
        EventHandler<object>? handler = null;
        handler = (_, _) =>
        {
            if (_closed || !ReferenceEquals(_transcriptLayoutHandler, handler)) return;
            var progress = Math.Min(1, clock.Elapsed.TotalMilliseconds / OverlayMotionPolicy.FastMs);
            var eased = OverlayMotionPolicy.SurfaceProgress(progress);
            var width = _transcriptLayoutStartWidth + (target - _transcriptLayoutStartWidth) * eased;
            var tweenedHeight = startHeight + (targetHeight - startHeight) * eased;
            SetLogicalWindowSize((int)Math.Round(width), (int)Math.Round(tweenedHeight));
            if (progress < 1) return;
            StopTranscriptLayoutMotion();
            ScheduleContentSizing();
        };
        _transcriptLayoutHandler = handler;
        CompositionTarget.Rendering += handler;
    }

    private void StopTranscriptLayoutMotion()
    {
        if (_transcriptLayoutHandler is not null)
        {
            CompositionTarget.Rendering -= _transcriptLayoutHandler;
            _transcriptLayoutHandler = null;
        }
    }

    private void TranscriptLayout_PointerEntered(object sender, PointerRoutedEventArgs e)
    {
        _isTranscriptLayoutHovered = true;
        UpdateTranscriptLayoutButton();
    }

    private void TranscriptLayout_PointerExited(object sender, PointerRoutedEventArgs e)
    {
        _isTranscriptLayoutHovered = false;
        UpdateTranscriptLayoutButton();
    }

    private void UpdateTranscriptLayoutButton()
    {
        var isColumn = !ViewModel.UsesTranscriptTicker;
        TranscriptLayoutChevron.Glyph = isColumn ? "\uE76B" : "\uE76C";
        var tip = isColumn ? "Fold the transcript to one line" : "Show the full transcript";
        ToolTipService.SetToolTip(TranscriptLayoutButton, tip);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(TranscriptLayoutButton, isColumn ? "Fold transcript" : "Show full transcript");
        if (TranscriptLayoutButton is null) return;
        var dark = ThemeManager.OverlayIsDark;
        Color Primary(double alpha) => dark
            ? Color.FromArgb((byte)Math.Round(alpha * 255), 0xFF, 0xFF, 0xFF)
            : Color.FromArgb((byte)Math.Round(alpha * 255), 0x11, 0x18, 0x27);
        var hoverAlpha = _isTranscriptLayoutHovered ? (Fill: 0.07, Stroke: 0.24) : (Fill: 0.0, Stroke: 0.12);
        var fillAlpha = (isColumn ? 0.12 : 0.07) + hoverAlpha.Fill;
        var strokeAlpha = hoverAlpha.Stroke;
        ApplyTranscriptLayoutPalette(Primary(fillAlpha), Primary(strokeAlpha));
    }

    private void ApplyTranscriptLayoutPalette(Color fill, Color stroke)
    {
        TranscriptLayoutButton.Background = new SolidColorBrush(fill);
        TranscriptLayoutButton.BorderBrush = new SolidColorBrush(stroke);
        TranscriptLayoutButton.Opacity = 1;
    }

    /// Earlier lines quiet, the words being spoken now brighter, joined by a faint
    /// separator. WinUI has no head truncation, so whole leading words are dropped
    /// until the line fits: the newest words, at the end, always show.
    private void RenderTranscriptTicker()
    {
        if (TranscriptTickerText is null) return;
        var segments = ViewModel.UsesTranscriptTicker ? ViewModel.TranscriptTicker : Array.Empty<OverlayViewModel.TickerSegment>();
        var light = TranscriptTickerText.ActualTheme == ElementTheme.Light;
        // Opaque colours chosen for contrast on the reading surface (OverlayReadability), not the primary text at low
        // alpha: older lines in the secondary colour (4.5:1 or more), the words being spoken now in the primary one.
        var palette = new TickerPalette(
            Live: Rgb(light ? OverlayReadability.LightPrimary : OverlayReadability.DarkPrimary),
            Earlier: Rgb(light ? OverlayReadability.LightSecondary : OverlayReadability.DarkSecondary),
            Faint: Rgb(light ? OverlayReadability.LightTertiary : OverlayReadability.DarkTertiary));
        var primary = palette.Live;

        if (segments.Count == 0)
        {
            TranscriptTickerText.Inlines.Clear();
            TranscriptTickerText.Text = ViewModel.TranscriptTickerEmptyText;
            TranscriptTickerText.Foreground = new SolidColorBrush(palette.Earlier);
            var dotColor = ViewModel.IsUserPaused
                ? Color.FromArgb(220, 0xFF, 0x9F, 0x0A)
                : Color.FromArgb(64, primary.R, primary.G, primary.B);
            TranscriptTickerDot.Fill = new SolidColorBrush(dotColor);
            return;
        }

        var last = segments[^1];
        var dot = TranscriptSpeakerColor(last.IsSpeaker, last.IsMicrophoneOnly, light);
        TranscriptTickerDot.Fill = new SolidColorBrush(last.IsLive ? dot : Color.FromArgb(153, dot.R, dot.G, dot.B));

        // Words, each tagged with its segment, so trimming can start at any word.
        var words = new List<(string Word, int Segment)>();
        for (var i = 0; i < segments.Count; i++)
            foreach (var word in segments[i].Text.Split(' ', StringSplitOptions.RemoveEmptyEntries))
                words.Add((word, i));

        var available = Math.Max(40, TranscriptTickerButton.ActualWidth - 2);
        var low = 0;
        var high = Math.Max(0, words.Count - 1);
        // Smallest start index whose line fits; a binary search keeps this to a few
        // measures per partial update.
        while (low < high)
        {
            var mid = (low + high) / 2;
            FillTranscriptTicker(segments, words, mid, palette);
            TranscriptTickerText.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            if (TranscriptTickerText.DesiredSize.Width <= available) high = mid; else low = mid + 1;
        }
        FillTranscriptTicker(segments, words, low, palette);
    }

    private readonly record struct TickerPalette(Color Live, Color Earlier, Color Faint);

    private void FillTranscriptTicker(IReadOnlyList<OverlayViewModel.TickerSegment> segments,
        List<(string Word, int Segment)> words, int start, TickerPalette palette)
    {
        var inlines = TranscriptTickerText.Inlines;
        inlines.Clear();
        if (start > 0)
            inlines.Add(new Microsoft.UI.Xaml.Documents.Run
            {
                Text = "\u2026",
                Foreground = new SolidColorBrush(palette.Faint)
            });
        var segment = -1;
        var builder = new System.Text.StringBuilder();
        void Flush()
        {
            if (segment < 0 || builder.Length == 0) return;
            inlines.Add(new Microsoft.UI.Xaml.Documents.Run
            {
                Text = builder.ToString(),
                Foreground = new SolidColorBrush(segments[segment].IsLive ? palette.Live : palette.Earlier)
            });
            builder.Clear();
        }
        for (var i = start; i < words.Count; i++)
        {
            var (word, index) = words[i];
            if (index != segment)
            {
                Flush();
                if (segment >= 0)
                    inlines.Add(new Microsoft.UI.Xaml.Documents.Run
                    {
                        Text = "  \u00B7  ",
                        Foreground = new SolidColorBrush(palette.Faint)
                    });
                segment = index;
            }
            else builder.Append(' ');
            builder.Append(word);
        }
        Flush();
    }
}
