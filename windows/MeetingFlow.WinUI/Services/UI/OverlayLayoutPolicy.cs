using System;
namespace MeetingFlow.WinUI.Services;

public readonly struct ScreenRect
{
    public ScreenRect(int x, int y, int width, int height)
    {
        X = x;
        Y = y;
        Width = width;
        Height = height;
    }

    public int X { get; init; }
    public int Y { get; init; }
    public int Width { get; init; }
    public int Height { get; init; }
    public int Right => X + Width;
    public int Bottom => Y + Height;
    public bool ContainsPoint(int px, int py) => px >= X && px < Right && py >= Y && py < Bottom;
}

public static class OverlayLayoutPolicy
{
    /// <summary>The two-column overlay's standard width (macOS defaultWidth / minWidth).</summary>
    public const int DefaultWidth = 880;
    public const int MinWidth = 880;

    // ── Width presets (setting OverlaySizePreset) ──
    // The single-column overlay and the bar alone (idle and live) all take the preset's width, so
    // showing or hiding the answer never moves the bar's buttons. Two columns keep 880–1040.
    public const string CompactPreset = "compact";
    public const string StandardPreset = "standard";
    public const string WidePreset = "wide";
    public const int CompactPresetWidth = 600;
    public const int StandardPresetWidth = 640;
    public const int WidePresetWidth = 760;

    public static int PresetWidth(string? preset) => Normalize(preset) switch
    {
        CompactPreset => CompactPresetWidth,
        WidePreset => WidePresetWidth,
        _ => StandardPresetWidth,
    };

    /// <summary>The stored name in canonical form, or null when it is not one of the three presets.</summary>
    public static string? Normalize(string? preset)
    {
        var name = preset?.Trim().ToLowerInvariant();
        return name is CompactPreset or StandardPreset or WidePreset ? name : null;
    }

    /// <summary>
    /// The preset in force: Standard or Wide. Compact is retired, so a saved "compact" (or no choice) is Standard.
    /// </summary>
    public static string ResolvePreset(string? stored, double rasterizationScale) =>
        Normalize(stored) is { } preset && preset != CompactPreset ? preset : StandardPreset;

    /// <summary>The overlay with one column (the transcript folded to a ticker): the preset's width.</summary>
    public static int SingleColumnWidth(string? preset) => PresetWidth(preset);
    /// <summary>The control bar alone, before a meeting and in one: the same width as the one-column overlay.</summary>
    /// <summary>
    /// Classic bar-only width: the buttons' measured need plus a little air, never wider than the overlay width
    /// it replaces and never under <see cref="ClassicBarMinWidth"/>.
    /// </summary>
    public static int ClassicBarHugWidth(double need, int overlayWidth) =>
        (int)Math.Clamp(Math.Ceiling(need) + ClassicBarHugAir, ClassicBarMinWidth, Math.Max(ClassicBarMinWidth, overlayWidth));
    public const int ClassicBarHugAir = 4;
    public const int ClassicBarMinWidth = 360;

    public static int BarOnlyWidth(string? preset) => PresetWidth(preset);
    public static int LiveBarOnlyWidth(string? preset) => PresetWidth(preset);
    /// <summary>A little larger than the standard is allowed (macOS maxWidth).</summary>
    public const int MaxWidth = 1040;
    public const int DefaultHeight = 580;
    public const int MinHeight = 260;
    public const int MaxHeight = 1000;
    public const int BarHeight = 34;
    /// Refined floating pill (34px) plus 6px air gap above the card below it.
    public const int RefinedBarHeight = 40;
    public const int MinimizedBarHeight = 36;
    /// <summary>Two 28 circles with 4 of inset all round (macOS minimizedWidth).</summary>
    public const int MinimizedWidth = 4 + 28 + 4 + 28 + 4;
    public const int MinimizedLiveWidth = 220;
    public const int ExpandedRadius = 18;
    public const int BannerHeight = 50;
    public const int RefinedBannerHeight = 44;
    public const int ScreenMargin = 20;
    public const int IdleHeight = 220;
    /// <summary>Bar, transcript header, one live line, the action chips and the composer with its
    /// screenshot row: the least that shows all of it (macOS attachmentComposerHeight).</summary>
    public const int AttachmentComposerHeight = 440;
    /// <summary>The least an overlay with a transcript or an answer shows (macOS transcriptOnlyHeight); the content sets the rest.</summary>
    public const int TranscriptOnlyHeight = 220;
    /// <summary>One column goes down to that floor; the two-column overlay keeps the 260 minimum.</summary>
    public const int SingleColumnContentFloor = TranscriptOnlyHeight;
    /// <summary>Ordinary answers stop growing the window at this height (or half the work area, if less).</summary>
    public const int AutomaticGrowthMaximumHeight = 520;
    /// <summary>An answer that needs this much more than the growth cap is a long one: it may use the 90% maximum.</summary>
    public const double LongAnswerFactor = 1.5;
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
        bool hasScreenInsight, bool screenReady, double codeHeight, bool singleColumn = false)
    {
        var body = double.IsFinite(codeHeight) && codeHeight > 0 ? Math.Max(MinimumCodeBody, (int)Math.Ceiling(codeHeight)) : 340;
        var floor = hasScreenInsight
            ? screenReady ? hasTranscript ? Math.Max(CodeExpandedHeight, (int)body + CodeWithTranscriptChrome) : (int)body + CodeOnlyChrome
                : hasTranscript ? CodeLoadingWithTranscriptHeight : CodeLoadingHeight
            : hasTranscript || hasResponse ? TranscriptOnlyHeight : IdleHeight;
        // One column follows its content: no fixed 360/580 floor, only a 220 one when there is something to show.
        var minimum = singleColumn && !hasScreenInsight && (hasTranscript || hasResponse) ? SingleColumnContentFloor : MinHeight;
        return Math.Max(minimum, Math.Max(floor,
            double.IsFinite(saved) && saved >= MinHeight && saved <= MaxHeight ? (int)Math.Round(saved) : 0));
    }

    /// <summary>The tallest an ordinary answer grows the window on its own: half the work area, at most 520.</summary>
    public static double AutomaticGrowthCap(double workAreaHeight) =>
        Math.Min(AutomaticGrowthMaximumHeight, workAreaHeight * 0.5);

    /// <summary>
    /// The height automatic growth asks for. An ordinary answer stops at <see cref="AutomaticGrowthCap"/> and scrolls;
    /// one that needs far more than that (<see cref="LongAnswerFactor"/> times the cap) may still use the 90% maximum
    /// that <see cref="Fit"/> applies.
    /// </summary>
    public static double AutomaticGrowthTarget(double needed, double workAreaHeight)
    {
        var cap = AutomaticGrowthCap(workAreaHeight);
        return needed > cap * LongAnswerFactor ? needed : Math.Min(needed, cap);
    }

    public static int PreferredWidth(double saved) =>
        double.IsFinite(saved) && saved >= MinWidth && saved <= MaxWidth
            ? (int)Math.Round(saved) : DefaultWidth;

    /// <summary>Refined, one column: the width is the user's to drag, from the size preset's width (the old fixed width)
    /// up to <see cref="MaxWidth"/> (macOS overlaySingleWidth / refinedSingleColumnMinWidth). Anything outside that
    /// range, or no saved value, reads as the preset's width.</summary>
    public static int RefinedSingleWidth(double saved, int presetWidth) =>
        double.IsFinite(saved) && saved >= presetWidth && saved <= MaxWidth
            ? (int)Math.Round(saved) : presetWidth;

    public static int PreferredHeight(double saved) =>
        double.IsFinite(saved) && saved >= MinHeight && saved <= MaxHeight
            ? (int)Math.Round(saved) : DefaultHeight;

    public const int CompactNoticeHeight = 32;

    public static int FeedbackHeight(bool hasBanner, bool compact, bool standaloneRefined) =>
        !hasBanner ? 0 : compact ? CompactNoticeHeight : standaloneRefined ? RefinedBannerHeight : BannerHeight;

    public static int CollapsedHeight(bool minimized, bool hasBanner, bool isRefined = false, bool compact = false) =>
        minimized ? MinimizedBarHeight : (isRefined ? RefinedBarHeight : BarHeight) + FeedbackHeight(hasBanner, compact, isRefined);

    public static (int Width, int Height) Fit(int width, int height, double availableWidth, double availableHeight) =>
        (Math.Min(width, Math.Max(1, (int)Math.Floor(availableWidth - ScreenMargin * 2))),
         Math.Min(height, Math.Max(1, (int)Math.Floor(Math.Min(availableHeight * 0.9, availableHeight - ScreenMargin * 2)))));

    public static bool ShowGlance(bool enabled, bool muted, int bulletCount, bool generating) =>
        enabled && !muted && bulletCount > 0 && !generating;

    /// <summary>
    /// Clamps a moved window to display work areas so no outer monitor edge or taskbar cuts it off,
    /// while still permitting smooth drags across shared edges onto adjacent monitors.
    /// </summary>
    public static (int X, int Y) ClampToWorkAreas(
        ScreenRect candidate,
        ScreenRect targetArea,
        System.Collections.Generic.IReadOnlyList<ScreenRect> allAreas)
    {
        int x = ClampHorizontalAxis(candidate, targetArea, allAreas);
        var updated = candidate with { X = x };
        int y = ClampVerticalAxis(updated, targetArea, allAreas);
        return (x, y);
    }

    private static int ClampHorizontalAxis(
        ScreenRect candidate,
        ScreenRect targetArea,
        System.Collections.Generic.IReadOnlyList<ScreenRect> allAreas)
    {
        int x = candidate.X;
        int midY = candidate.Y + candidate.Height / 2;
        if (!HasAreaAt(allAreas, x - 1, midY))
            x = Math.Max(x, targetArea.X);
        if (!HasAreaAt(allAreas, x + candidate.Width, midY))
            x = Math.Min(x, Math.Max(targetArea.X, targetArea.Right - candidate.Width));
        return x;
    }

    private static int ClampVerticalAxis(
        ScreenRect candidate,
        ScreenRect targetArea,
        System.Collections.Generic.IReadOnlyList<ScreenRect> allAreas)
    {
        int y = candidate.Y;
        int midX = candidate.X + candidate.Width / 2;
        if (!HasAreaAt(allAreas, midX, y - 1))
            y = Math.Max(y, targetArea.Y);
        if (!HasAreaAt(allAreas, midX, y + candidate.Height))
            y = Math.Min(y, Math.Max(targetArea.Y, targetArea.Bottom - candidate.Height));
        return y;
    }

    private static bool HasAreaAt(System.Collections.Generic.IReadOnlyList<ScreenRect> areas, int px, int py)
    {
        foreach (var area in areas)
        {
            if (area.ContainsPoint(px, py)) return true;
        }
        return false;
    }
}
