namespace MeetingFlow.WinUI.Services;

public static class OverlayLayoutPolicy
{
    /// <summary>One standard width for the bar and the overlay (macOS defaultWidth / minWidth).</summary>
    public const int DefaultWidth = 880;
    /// <summary>The control bar alone keeps the standard width in both meeting states.</summary>
    public const int CompactBarWidth = DefaultWidth;
    public const int CompactLiveBarWidth = DefaultWidth;
    public const int MinWidth = 880;
    /// <summary>The overlay with one column (the transcript folded to a ticker): the answer alone
    /// needs no more than the bar's width. Two columns take the standard width (macOS singleColumnWidth).</summary>
    public const int SingleColumnWidth = 760;
    /// <summary>A little larger than the standard is allowed (macOS maxWidth).</summary>
    public const int MaxWidth = 1040;
    public const int DefaultHeight = 580;
    public const int MinHeight = 260;
    public const int MaxHeight = 1000;
    public const int BarHeight = 44;
    public const int MinimizedBarHeight = 36;
    /// <summary>Two 28 circles with 4 of inset all round (macOS minimizedWidth).</summary>
    public const int MinimizedWidth = 4 + 28 + 4 + 28 + 4;
    public const int MinimizedLiveWidth = 220;
    public const int ExpandedRadius = 28;
    public const int BannerHeight = 50;
    public const int ScreenMargin = 20;
    public const int IdleHeight = 240;
    /// <summary>Bar, transcript header, one live line, the action chips and the composer with its
    /// screenshot row: the least that shows all of it (macOS attachmentComposerHeight).</summary>
    public const int AttachmentComposerHeight = 440;
    public const int TranscriptOnlyHeight = 360;
    public const int TranscriptOnlyMaximumHeight = 520;
    public const int CodeLoadingHeight = 320;
    public const int CodeLoadingWithTranscriptHeight = 540;
    public const int CodeExpandedHeight = 860;

    /// <summary>Toolbar, handle and header around the panel body when there is no transcript (macOS codeOnlyChrome).</summary>
    public const int CodeOnlyChrome = 180;
    /// <summary>The same with a transcript above: the conversation keeps its room (macOS codeWithTranscriptChrome).</summary>
    public const int CodeWithTranscriptChrome = 340;
    /// <summary>Smallest body the panel fits itself to: a short reading is a compact card.</summary>
    public const int MinimumCodeBody = 150;

    /// <param name="codeHeight">
    /// How tall the capture panel's body wants to be to show its content without scrolling (or
    /// what the user dragged it to). The window grows to host it; the screen's limit is applied by
    /// <see cref="Fit"/>, so a long solution is not cut at an arbitrary 700.
    /// </param>
    public static int ContentHeight(double saved, bool hasTranscript, bool hasResponse,
        bool hasScreenInsight, bool screenReady, double codeHeight)
    {
        var body = double.IsFinite(codeHeight) && codeHeight > 0 ? Math.Max(MinimumCodeBody, (int)Math.Ceiling(codeHeight)) : 340;
        var floor = hasScreenInsight
            ? screenReady ? hasTranscript ? Math.Max(CodeExpandedHeight, (int)body + CodeWithTranscriptChrome) : (int)body + CodeOnlyChrome
                : hasTranscript ? CodeLoadingWithTranscriptHeight : CodeLoadingHeight
            : hasTranscript || hasResponse ? TranscriptOnlyHeight : IdleHeight;
        return Math.Max(MinHeight, Math.Max(floor,
            double.IsFinite(saved) && saved >= MinHeight && saved <= MaxHeight ? (int)Math.Round(saved) : 0));
    }

    public static int PreferredWidth(double saved) =>
        double.IsFinite(saved) && saved >= MinWidth && saved <= MaxWidth
            ? (int)Math.Round(saved) : DefaultWidth;

    public static int PreferredHeight(double saved) =>
        double.IsFinite(saved) && saved >= MinHeight && saved <= MaxHeight
            ? (int)Math.Round(saved) : DefaultHeight;

    public static int CollapsedHeight(bool minimized, bool hasBanner) =>
        minimized ? MinimizedBarHeight : BarHeight + (hasBanner ? BannerHeight : 0);

    public static (int Width, int Height) Fit(int width, int height, double availableWidth, double availableHeight) =>
        (Math.Min(width, Math.Max(1, (int)Math.Floor(availableWidth - ScreenMargin * 2))),
         Math.Min(height, Math.Max(1, (int)Math.Floor(Math.Min(availableHeight * 0.9, availableHeight - ScreenMargin * 2)))));

    public static bool ShowGlance(bool enabled, bool muted, int bulletCount, bool generating) =>
        enabled && !muted && bulletCount > 0 && !generating;
}
