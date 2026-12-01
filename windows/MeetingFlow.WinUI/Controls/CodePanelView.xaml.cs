using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Linq;
using System.Runtime.CompilerServices;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.ApplicationModel.DataTransfer;
using Windows.System;

namespace MeetingFlow.WinUI.Controls;

/// <summary>Resize handle button with vertical resize cursor.</summary>
public sealed class VerticalResizeButton : Button
{
    public VerticalResizeButton() => ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.SizeNorthSouth);
}

/// <summary>One fact on the Screen tab with the rail brush of its kind.</summary>
public sealed record KeyPointRow(string Text, Brush Rail);

public sealed record FollowUpChip(int Number, string Label, bool Armed = false)
{
    public string Hint => $"{Label} (key {Number}). Uses AI credits.";
    public Brush BadgeBackground => Armed
        ? new SolidColorBrush(Windows.UI.Color.FromArgb(0x33, 0x7D, 0xD3, 0xFC))
        : (Brush)Application.Current.Resources["CaptureTabGroupBackground"];
    public Brush BadgeForeground => Armed
        ? (Brush)Application.Current.Resources["StatusInfo"]
        : (Brush)Application.Current.Resources["TextSecondary"];

    /// <summary>The chip's icon, the Phosphor twin of the SF Symbol the shared core names for each follow-up (capture_follow_up_icon_name).</summary>
    public string Icon => Label switch
    {
        "Optimize" => "bolt",
        "Brute force first" => "hammer",
        "Dry run" => "play",
        "Edge cases" => "warning",
        "Likely follow-ups" => "chats-circle",
        "Explain simply" => "chat-text",
        "What to say" => "quotes",
        "Questions to ask" => "question",
        "Poke holes" => "crosshair",
        _ => "chat-text",
    };
}

/// <summary>
/// The capture panel (macOS CodePanelView): what was read off the screen, and — for a
/// problem — the solution, with follow-ups that work from the same reading.
/// </summary>
public sealed partial class CodePanelView : UserControl, INotifyPropertyChanged
{
    public CodePanelView()
    {
        this.InitializeComponent();
        BuildLanguageMenu();
        Loaded += (_, _) => PulseLoadingIcon();
        CaptureContentScroll.ViewChanged += (_, _) => UpdateMoreBelow();
        CaptureContentScroll.SizeChanged += (_, _) => UpdateMoreBelow();
        ContentStack.SizeChanged += (_, _) => UpdateMoreBelow();
        ResizeGrip.AddHandler(UIElement.PointerPressedEvent, new PointerEventHandler(ResizeGrip_PointerPressed), true);
        ResizeGrip.AddHandler(UIElement.PointerMovedEvent, new PointerEventHandler(ResizeGrip_PointerMoved), true);
        ResizeGrip.AddHandler(UIElement.PointerReleasedEvent, new PointerEventHandler(ResizeGrip_PointerReleased), true);
        ResizeGrip.AddHandler(UIElement.PointerCanceledEvent, new PointerEventHandler(ResizeGrip_PointerReleased), true);
        // A click anywhere on the panel hands it the keyboard; focus leaving takes it back.
        AddHandler(UIElement.PointerPressedEvent, new PointerEventHandler((_, _) => ArmKeyboard(focus: false)), true);
        AddHandler(UIElement.KeyDownEvent, new KeyEventHandler(Panel_KeyDown), true);
        LosingFocus += (_, e) =>
        {
            if (e.NewFocusedElement is not DependencyObject next || !IsInside(next)) DisarmKeyboard();
        };
        // The panel is as tall as its content: measure it, and tell the overlay so the window can grow.
        ContentStack.SizeChanged += (_, e) =>
        {
            if (Math.Abs(e.NewSize.Height - _fitHeight) < 1) return;
            _fitHeight = e.NewSize.Height;
            OnPropertyChanged(nameof(PanelContentHeight));
            QueueWantedHeightChanged();
        };
    }

    // ── Events ────────────────────────────────────────────────

    public event PropertyChangedEventHandler? PropertyChanged;
    public event EventHandler? DismissRequested;
    /// <summary>The height the body wants (its content, or what the user dragged it to) changed; the window grows to host it.</summary>
    public event EventHandler? WantedHeightChanged;
    public event EventHandler? RetryRequested;
    public event EventHandler? RecaptureRequested;
    public event EventHandler? RegenerateRequested;
    public event EventHandler? RerunExamplesRequested;
    public event EventHandler? StopRequested;
    public event EventHandler? TypingModeToggled;
    public event EventHandler? PreviousCaptureRequested;
    public event EventHandler? NextCaptureRequested;
    public event EventHandler<int>? FollowUpRequested;
    public event EventHandler<int>? ScrollStepRequested;
    public event EventHandler<string>? LanguageChosen;
    public event EventHandler<bool>? KeyboardStateChanged;

    // ── Reading state ─────────────────────────────────────────

    private bool _isProblemTab = true;
    private bool _isAnalyzing;
    private bool _showSolutionTab;
    private bool _isDebugging;
    public string KindLabel { get; private set; } = "Screen insight";
    public string KindName { get; private set; } = "Screen";
    public string KindIcon { get; private set; } = "desktop";
    public Brush KindGradient { get; private set; } = new SolidColorBrush(Microsoft.UI.Colors.SlateGray);
    public Brush? KindHairline { get; private set; }
    public Brush NoteBorderBrush { get; private set; } = new SolidColorBrush(Windows.UI.Color.FromArgb(0x40, 0x7D, 0xD3, 0xFC));
    public bool HasHairline => KindHairline is not null && _hasAnalysis;
    public string LanguageTag { get; private set; } = "";
    public bool HasLanguageTag => !string.IsNullOrEmpty(LanguageTag);
    public IReadOnlyList<KeyPointRow> KeyPointItems { get; private set; } = Array.Empty<KeyPointRow>();
    public Brush KindBrush { get; private set; } = new SolidColorBrush(Microsoft.UI.Colors.SlateGray);
    public string SourceName { get; private set; } = "";
    public string Headline { get; private set; } = "";
    public string Say { get; private set; } = "";
    public string KeyPointsText { get; private set; } = "";
    public string Ask { get; private set; } = "";
    public string WatchOut { get; private set; } = "";
    public string ProblemStatement { get; private set; } = "";
    public string ExamplesText { get; private set; } = "";
    public string ExtractedCode { get; private set; } = "";
    public string Constraints { get; private set; } = "";
    public string DetectedLanguage { get; private set; } = "";
    public string ErrorText { get; private set; } = "";
    public string AnalysisStatusText { get => _analysisStatusText; set { _analysisStatusText = value; Refresh(); } }
    private string _analysisStatusText = "";

    public bool HasSay => !string.IsNullOrWhiteSpace(Say);
    public bool HasAsk => !string.IsNullOrWhiteSpace(Ask);
    public bool HasWatchOut => !string.IsNullOrWhiteSpace(WatchOut);
    public bool HasProblem => !string.IsNullOrWhiteSpace(ProblemStatement);
    public bool HasExamples => !string.IsNullOrWhiteSpace(ExamplesText);
    public bool HasExtractedCode => !string.IsNullOrEmpty(ExtractedCode);
    public bool HasConstraints => !string.IsNullOrEmpty(Constraints);
    public bool HasError => !string.IsNullOrWhiteSpace(ErrorText);
    public string ProblemLabel => _isDebugging ? "FAILURE" : "PROBLEM";

    // ── Solution state ────────────────────────────────────────

    public string SolutionApproach { get; private set; } = "";
    public string SolutionCode { get; private set; } = "";
    public string SolutionLanguageLabel { get; private set; } = "";
    public string SolutionExplanation { get; private set; } = "";
    public string TimeComplexity { get; private set; } = "";
    public string SpaceComplexity { get; private set; } = "";
    public string Changes { get; private set; } = "";
    public string ChecksText { get; private set; } = "";
    public string EdgeCasesText { get; private set; } = "";
    public IReadOnlyList<string> EdgeCaseItems { get; private set; } = Array.Empty<string>();
    // The badge, in plain words: "✓ Examples 2/2 passed" or "✕ Examples 1/2 passed" when the code
    // was run, "Examples 2/2 by AI" when it is only the model's own trace, "Examples Running" while
    // they run. Green is only ever used for code that ran.
    private string _checksLabelCore = "Examples";
    private string _checksSummaryCore = "";
    private bool _isRunningExamples;
    public string ChecksBadgeLabel => "Examples";
    public bool ShowChecksBadgeIcon => !_isRunningExamples;
    public bool IsRunningExamples => _isRunningExamples;
    /// <summary>What the examples badge means, for its tooltip and screen readers.</summary>
    public string ChecksBadgeHelp => _isRunningExamples ? "Running the code on the examples from the screen"
        : _checksLabelCore == "Examples" ? "The AI worked through these examples by hand. The code was not run."
        : _checksLabelCore.StartsWith('✓') ? "The code was run on the examples from the screen and every one matched."
        : "The code was run on the examples from the screen and some did not match.";
    public string ChecksSummary => _isRunningExamples ? "Running" : _checksSummaryCore;
    /// <summary>"All 2 examples passed · Python 3.12", "1 of 2 failed · Python 3.12", or "Not run · the model's own trace".</summary>
    public string ChecksHeading { get; private set; } = "Not run · the model's own trace";
    /// <summary>Why the examples were not run when they could have been ("Not run — install Python 3 …").</summary>
    public string ExamplesNote { get; private set; } = "";
    public bool HasExamplesNote => !string.IsNullOrWhiteSpace(ExamplesNote);
    public bool CanRerunExamples => !_isRunningExamples && !IsBusy && !string.IsNullOrEmpty(SolutionCode);
    /// <summary>The examples card's mark (macOS examplesCard): sparkles for a hand trace, a tick or a cross once the code was run.</summary>
    public string ChecksIcon { get; private set; } = "sparkle";
    public Brush ChecksIconBrush { get; private set; } = new SolidColorBrush(Windows.UI.Color.FromArgb(0xFF, 0x9A, 0xA0, 0xAC));
    public Brush ChecksBackground { get; private set; } = new SolidColorBrush(Windows.UI.Color.FromArgb(0x20, 0x34, 0xD3, 0x99));
    public Brush ChecksBorderBrush { get; private set; } = new SolidColorBrush(Windows.UI.Color.FromArgb(0x28, 0x80, 0x80, 0x80));
    public IReadOnlyList<int> ChangedLineNumbers { get; private set; } = Array.Empty<int>();
    public int CurrentTypingLine => IsTypingMode ? _typingLineNumber : 0;
    private int _typingLineNumber;
    public bool IsSolutionStreaming => _isStreaming;
    public string ChangedLinesText { get; private set; } = "";
    private bool _isStreaming;

    public bool HasApproach => !string.IsNullOrWhiteSpace(SolutionApproach);
    public bool HasSolutionCode => !string.IsNullOrEmpty(SolutionCode);
    public bool HasExplanation => !string.IsNullOrWhiteSpace(SolutionExplanation);
    public bool HasTimeComplexity => !string.IsNullOrWhiteSpace(TimeComplexity);
    public bool HasSpaceComplexity => !string.IsNullOrWhiteSpace(SpaceComplexity);
    public bool HasChanges => !string.IsNullOrWhiteSpace(Changes);
    public bool HasChecks => !string.IsNullOrWhiteSpace(ChecksText) || _isRunningExamples;
    public bool HasEdgeCases => !string.IsNullOrWhiteSpace(EdgeCasesText);
    public bool HasChecksOrEdgeCases => HasChecks || HasEdgeCases || HasExamplesNote;
    public bool HasChecksText => !string.IsNullOrWhiteSpace(ChecksText);
    /// <summary>The examples card shows for a result, a run in progress, or a reason nothing ran.</summary>
    public bool HasChecksOrNote => HasChecksText || _isRunningExamples || HasExamplesNote;
    public bool HasChangedLines => !string.IsNullOrEmpty(ChangedLinesText);
    public string SolutionTabTitle => _isDebugging ? "Fix" : "Solution";
    // The tab is already called Solution; only a fix needs a name over its code.
    public string SolutionCodeLabel => _isDebugging ? "FIXED CODE" : "";
    public bool HasSolutionCodeLabel => _isDebugging;

    // ── Follow-ups, notes, history, typing ────────────────────

    public string NoteLabel { get; private set; } = "";
    public string NoteIcon { get; private set; } = "chat-text";
    public bool CanCopyNote => HasNote && !IsNoteStreaming;
    public string NoteText { get; private set; } = "";
    public bool IsNoteStreaming { get; private set; }
    public bool HasNote => !string.IsNullOrEmpty(NoteLabel);
    public bool HasFollowUps { get; private set; }
    public bool ShowFollowUpSection => !ShowFatalError && !IsAnalyzing && (HasNote || HasFollowUps) && (IsSolutionTab || !ShowSolutionTab);

    public string HistoryLabel { get; private set; } = "";
    public bool HasHistory => !string.IsNullOrEmpty(HistoryLabel);
    public bool HasPreviousCapture { get; private set; }
    public bool HasNextCapture { get; private set; }

    public bool IsTypingMode { get; private set; }
    public string TypingPosition { get; private set; } = "";
    public string TypingLineText { get; private set; } = "";

    public bool IsBusy { get; private set; }
    public bool CanChooseLanguage => !_isDebugging && !IsBusy;

    // ── Layout state ──────────────────────────────────────────

    public bool IsProblemTab { get => _isProblemTab; set { if (_isProblemTab == value) return; _isProblemTab = value; Refresh(); } }
    public bool IsSolutionTab => !_isProblemTab;
    public bool IsAnalyzing { get => _isAnalyzing; set { _isAnalyzing = value; Refresh(); } }
    public bool ShowSolutionTab { get => _showSolutionTab; private set { _showSolutionTab = value; Refresh(); } }
    public bool ShowFatalError => HasError && !_hasAnalysis;
    public bool ShowInlineProblemError => HasError && _hasAnalysis && IsProblemTab;
    public bool ShowSolutionBody => HasSolutionCode || HasApproach;
    public bool ShowSolutionLoading => IsSolutionTab && !ShowSolutionBody && IsBusy;
    public bool ShowSolutionError => IsSolutionTab && !ShowSolutionBody && !IsBusy && HasError;
    public bool ShowSolutionEmpty => IsSolutionTab && !ShowSolutionBody && !IsBusy && !HasError;
    public string SolutionLoadingHeading => _isDebugging ? "Finding the fix…" : "Writing the solution…";
    public bool ShowCodeTabs => ShowSolutionTab && !IsAnalyzing && !ShowFatalError;
    public bool ShowInsightHeader => !ShowCodeTabs;
    public bool ShowProblemPanel => IsProblemTab && !ShowFatalError && !IsAnalyzing && !ShowUnreadable && !ShowEmptyState;
    /// <summary>A reading came back with nothing legible in it (macOS unreadableScreenView).</summary>
    public bool ShowUnreadable => _hasAnalysis && !_hasInsight && IsProblemTab && !ShowFatalError && !IsAnalyzing;
    public bool ShowEmptyState => !_hasAnalysis && !HasProblem && string.IsNullOrEmpty(Headline) && string.IsNullOrEmpty(KeyPointsText) && !_isAnalyzing && !HasError;
    private bool _hasAnalysis;
    private bool _hasInsight;
    public bool HasStatus => !string.IsNullOrWhiteSpace(AnalysisStatusText);
    public string CaptureShortcut => Services.ShortcutCatalog.Label("capture");
    public string RecaptureShortcut => Services.ShortcutCatalog.Label("recapture");
    public string EmptyMessage => $"Press {Services.ShortcutCatalog.Label("capture")}, then drag an area, click a window, or press F for the whole screen.";
    public bool CanCopy => !IsAnalyzing && !HasError && (HasProblem || !ShowEmptyState || HasSolutionCode);
    public bool CanRegenerate => IsSolutionTab && HasSolutionCode && !IsAnalyzing && !HasError && !IsBusy;
    public bool IsReadingPhase => IsAnalyzing && (HasCaptureThumbnail || AnalysisStatusText.Contains("Read", StringComparison.OrdinalIgnoreCase));
    public bool IsCapturingPhase => IsAnalyzing && !IsReadingPhase;
    public bool ShowLoadingThumbnail => IsReadingPhase && HasCaptureThumbnail;
    public bool ShowLoadingIcon => !ShowLoadingThumbnail;
    public string LoadingHeading => IsReadingPhase ? "Reading the screen" : "Capturing";
    public string LoadingDetail => IsReadingPhase
        ? "Finding what it says, the numbers on it, and what to say…"
        : "Only what you picked is captured; this app's windows never are.";
    public string LoadingSteps => "Capture   ›   Read   ›   Solve";

    public Microsoft.UI.Xaml.Media.Imaging.BitmapImage? CaptureThumbnail { get; private set; }
    public bool HasCaptureThumbnail => CaptureThumbnail is not null;
    private int _thumbnailVersion;

    /// <summary>
    /// Set only while the user has dragged the handle for this reading. Until then the body is as
    /// tall as its content, up to the room the window has (macOS manualHeight).
    /// </summary>
    private double? _manualHeight;
    private double _fitHeight;
    private double _maximumContentHeight = double.PositiveInfinity;
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _wantedTimer;

    /// <summary>The room the window leaves for the body; set by the overlay as it sizes the window.</summary>
    public double MaximumContentHeight
    {
        get => _maximumContentHeight;
        set
        {
            if (Math.Abs(_maximumContentHeight - value) < 0.5) return;
            _maximumContentHeight = value;
            OnPropertyChanged(nameof(PanelContentHeight));
        }
    }

    /// <summary>What the body wants: the user's drag if there is one, otherwise exactly what its content needs.</summary>
    public double WantedHeight => _manualHeight
        ?? (_fitHeight > 0 ? Math.Max(Services.OverlayLayoutPolicy.MinimumCodeBody, Math.Ceiling(_fitHeight)) : 340);

    public double PanelContentHeight => IsAnalyzing ? 0
        : HasError && !HasProblem && string.IsNullOrEmpty(Headline) ? 176
        : Math.Max(130, Math.Min(WantedHeight, _maximumContentHeight));

    /// <summary>
    /// Streaming text changes the content several times a second; resizing the window for each
    /// change would jitter, so the window hears about it after a short pause.
    /// </summary>
    private void QueueWantedHeightChanged()
    {
        if (_resizing) return;
        _wantedTimer ??= DispatcherQueue.CreateTimer();
        _wantedTimer.Interval = TimeSpan.FromMilliseconds(120);
        _wantedTimer.IsRepeating = false;
        _wantedTimer.Tick -= WantedTimer_Tick;
        _wantedTimer.Tick += WantedTimer_Tick;
        _wantedTimer.Stop();
        _wantedTimer.Start();
    }

    private void WantedTimer_Tick(Microsoft.UI.Dispatching.DispatcherQueueTimer sender, object args)
    {
        sender.Stop();
        WantedHeightChanged?.Invoke(this, EventArgs.Empty);
    }

    // ── Public API ────────────────────────────────────────────

    public void SetAnalysis(Services.CodeAnalysisResult analysis)
    {
        // A height dragged for the last reading does not suit this one.
        _manualHeight = null;
        ClearSolution();
        ErrorText = "";
        _hasAnalysis = true;
        _hasInsight = analysis.HasInsight;
        _isDebugging = analysis.IsDebugging;
        KindLabel = string.IsNullOrWhiteSpace(analysis.ScreenKind) ? "Screen insight"
            : analysis.ContainsCode && analysis.ProblemType != Services.CodeProblemType.Unknown ? $"{analysis.ScreenKind} · {analysis.ProblemType}" : analysis.ScreenKind;
        Headline = analysis.Headline;
        Say = analysis.Say;
        // A diagram's points are flows; keep the arrows visible as they are.
        KeyPointsText = string.Join("\n", analysis.KeyPoints.Select(point => "• " + point));
        // macOS ScreenKind.accent, exact values.
        KindBrush = new SolidColorBrush(analysis.ScreenKind.ToLowerInvariant() switch
        {
            "code" => Rgb(0.47, 0.44, 0.96),
            "slide" => Rgb(0.29, 0.56, 0.98),
            "data" => Rgb(0.16, 0.76, 0.80),
            "chart" => Rgb(0.98, 0.69, 0.20),
            "diagram" => Rgb(0.62, 0.48, 0.98),
            "report" => Rgb(0.40, 0.78, 0.38),
            "document" => Rgb(0.36, 0.68, 0.92),
            "design" => Rgb(0.93, 0.44, 0.72),
            "dashboard" => Rgb(0.24, 0.80, 0.55),
            "diagnostic" => Windows.UI.Color.FromArgb(0xFF, 0xFF, 0x55, 0x00),
            _ => Rgb(0.60, 0.63, 0.70),
        });
        ApplyKind(analysis);
        KeyPointItems = analysis.KeyPoints.Select(point => new KeyPointRow(point, KindBrush)).ToList();
        Ask = analysis.Ask;
        WatchOut = analysis.WatchOut;
        ExamplesText = string.Join("\n", (analysis.Examples ?? "").Split(" | ", StringSplitOptions.RemoveEmptyEntries));
        SetProblem(analysis.ProblemStatement, analysis.ExtractedCode, analysis.Language, analysis.Constraints);
        ShowSolutionTab = Services.AppPreferences.Shared.CodingSupportEnabled && analysis.WarrantsSolutionCall && analysis.ContainsCode;
        Refresh();
    }

    public void SetSource(string sourceName)
    {
        SourceName = sourceName;
        Refresh();
    }

    public void SetProblem(string statement, string code, string language, string constraints)
    {
        ProblemStatement = statement;
        ExtractedCode = code;
        DetectedLanguage = language;
        Constraints = constraints;
        IsProblemTab = true;
        Refresh();
    }

    /// <summary>
    /// Shows a solution, re-parsed as it streams. <paramref name="selectTab"/> moves to the
    /// Solution tab — only when its first part arrives, not on every token.
    /// </summary>
    public void SetSolution(Services.CodeSolution solution, IReadOnlyList<int> changedLines, bool selectTab, bool isStreaming)
    {
        SolutionApproach = solution.Approach;
        SolutionCode = solution.Code;
        SolutionLanguageLabel = solution.Language;
        SolutionExplanation = solution.Explanation;
        TimeComplexity = solution.TimeComplexity;
        SpaceComplexity = solution.SpaceComplexity;
        Changes = solution.Changes;
        EdgeCasesText = string.Join("\n", solution.EdgeCases);
        EdgeCaseItems = solution.EdgeCases.ToList();
        SetExamples(solution);
        ChangedLineNumbers = changedLines.ToArray();
        ChangedLinesText = changedLines.Count > 0 ? $"Changed lines: {string.Join(", ", changedLines)}" : "";
        _isStreaming = isStreaming;
        ShowSolutionTab = true;
        if (selectTab) IsProblemTab = false;
        Refresh();
    }

    /// <summary>
    /// What the examples card says: for a run, one quiet line per passing example and, for a
    /// failing one, the call with what it returned next to what was expected; for the model's
    /// own trace, its lines with a neutral colour and a heading that says nothing ran.
    /// </summary>
    private void SetExamples(Services.CodeSolution solution)
    {
        int total = solution.Checks.Count;
        _checksSummaryCore = total == 0 ? "" : $"{solution.PassingChecks}/{total} " + (solution.WasRun ? "passed" : "by AI");
        if (!solution.WasRun || solution.Core is not { } core)
        {
            _checksLabelCore = "Examples";
            ChecksHeading = "Not run · the model's own trace";
            ChecksText = string.Join("\n", solution.Checks);
            ChecksBackground = new SolidColorBrush(Windows.UI.Color.FromArgb(0x0A, 0x80, 0x80, 0x80));
            ChecksBorderBrush = new SolidColorBrush(Windows.UI.Color.FromArgb(0x28, 0x80, 0x80, 0x80));
            ChecksIcon = "sparkle";
            ChecksIconBrush = new SolidColorBrush(Windows.UI.Color.FromArgb(0xFF, 0x9A, 0xA0, 0xAC));
            return;
        }
        var results = uniffi.meeting_flow_core.MeetingFlowCoreMethods.CodeSolutionExampleResults(core);
        int failed = results.Count(r => r.outcome is uniffi.meeting_flow_core.ExampleOutcome.Failed or uniffi.meeting_flow_core.ExampleOutcome.Problem);
        string toolchain = solution.VerifiedBy.Replace("Ran with ", "", StringComparison.Ordinal);
        _checksLabelCore = failed == 0 ? "✓ Examples" : "✕ Examples";
        ChecksHeading = (failed == 0
            ? (results.Count == 1 ? "Example passed" : $"All {results.Count} examples passed")
            : (results.Count == 1 ? "Example failed" : $"{failed} of {results.Count} failed")) + " · " + toolchain;
        ChecksText = string.Join("\n", results.Select(ExampleLine));
        ChecksIcon = failed == 0 ? "check-circle" : "x-circle";
        ChecksIconBrush = new SolidColorBrush(failed == 0 ? Windows.UI.Color.FromArgb(0xFF, 0x3D, 0xCC, 0x8C) : Windows.UI.Color.FromArgb(0xFF, 0xF8, 0x71, 0x71));
        ChecksBackground = new SolidColorBrush(failed == 0
            ? Windows.UI.Color.FromArgb(0x20, 0x34, 0xD3, 0x99)
            : Windows.UI.Color.FromArgb(0x24, 0xF8, 0x71, 0x71));
        ChecksBorderBrush = new SolidColorBrush(failed == 0
            ? Windows.UI.Color.FromArgb(0x48, 0x34, 0xD3, 0x99)
            : Windows.UI.Color.FromArgb(0x48, 0xF8, 0x71, 0x71));
    }

    private static string ExampleLine(uniffi.meeting_flow_core.ExampleResult r) => r.outcome switch
    {
        uniffi.meeting_flow_core.ExampleOutcome.Passed => $"✓  {r.call}  →  {r.got}",
        uniffi.meeting_flow_core.ExampleOutcome.Reordered =>
            $"≈  {r.call}\n      got  {r.got}\n      expected  {r.expected}\n      Same items, different order — fine if any order is accepted.",
        uniffi.meeting_flow_core.ExampleOutcome.Failed when !string.IsNullOrEmpty(r.detail) => $"✕  {r.call}\n      error  {r.detail}",
        uniffi.meeting_flow_core.ExampleOutcome.Failed => $"✕  {r.call}\n      got  {r.got}\n      expected  {r.expected}",
        _ => $"⚠  {r.detail}",
    };

    /// <summary>Running state and the reason examples were not run, pushed by the capture view model.</summary>
    public void SetExamplesState(bool running, string? note)
    {
        _isRunningExamples = running;
        ExamplesNote = note ?? "";
        Refresh();
    }

    /// <summary>The layout preview's fixed sample (kept for RuntimeLaunchOptions.CapturePreview).</summary>
    public void SetSolution(string approach, string code, string complexity, string explanation = "", string timeComplexity = "", string spaceComplexity = "") =>
        SetSolution(new Services.CodeSolution
        {
            Approach = approach, Code = code, Explanation = explanation, Language = "Python",
            TimeComplexity = timeComplexity, SpaceComplexity = spaceComplexity,
        }, Array.Empty<int>(), selectTab: true, isStreaming: false);

    public void SetNote(ViewModels.CaptureNote? note)
    {
        NoteIcon = note is null ? "chat-text" : new FollowUpChip(0, note.Label).Icon;
        NoteLabel = note?.Label.ToUpperInvariant() ?? "";
        NoteText = note is null ? "" : string.IsNullOrEmpty(note.Text) ? "…" : note.Text;
        IsNoteStreaming = note?.IsStreaming == true;
        Refresh();
    }

    private IReadOnlyList<string> _followUpLabels = Array.Empty<string>();

    public void SetFollowUps(IReadOnlyList<string> labels)
    {
        _followUpLabels = labels;
        RebuildFollowUpChips();
        HasFollowUps = labels.Count > 0;
        _followUpCount = labels.Count;
        Refresh();
    }

    private void RebuildFollowUpChips() =>
        FollowUpChips.ItemsSource = _followUpLabels.Select((label, index) => new FollowUpChip(index + 1, label, KeyboardArmed)).ToList();

    public void SetHistory(string label, bool hasPrevious, bool hasNext)
    {
        HistoryLabel = label;
        HasPreviousCapture = hasPrevious;
        HasNextCapture = hasNext;
        Refresh();
    }

    public void SetTypingLine(string position, string text, int lineNumber = 0)
    {
        IsTypingMode = !string.IsNullOrEmpty(position);
        TypingPosition = position;
        TypingLineText = string.IsNullOrEmpty(text) ? " " : text;
        _typingLineNumber = IsTypingMode ? lineNumber : 0;
        if (IsTypingMode) IsProblemTab = false;
        Refresh();
    }

    public void SetBusy(bool busy)
    {
        IsBusy = busy;
        if (!busy) _isStreaming = false;
        Refresh();
    }

    private IReadOnlyList<string> _languageChoices = Array.Empty<string>();
    private string _languagePreference = "auto";

    /// <summary>The chip says the language of the solution on screen (macOS solution.language); the menu holds the choices.</summary>
    public void SetLanguageChoices(IReadOnlyList<string> choices)
    {
        _languageChoices = choices;
        BuildLanguageMenu();
    }

    /// <summary>Records the user's preference ("Match the screen" or a language); the chip keeps showing the solution's own language.</summary>
    public void SetLanguage(string preference, string resolved, bool isDebugging)
    {
        _isDebugging = isDebugging;
        _languagePreference = string.IsNullOrEmpty(preference) ? "auto" : preference;
        BuildLanguageMenu();
        Refresh();
    }

    /// <summary>"Match the screen", the languages, then the examples switch: the same menu as macOS, selected one checked.</summary>
    private void BuildLanguageMenu()
    {
        var menu = new MenuFlyout();
        ToggleMenuFlyoutItem Choice(string title, string tag)
        {
            var item = new ToggleMenuFlyoutItem { Text = title, IsChecked = string.Equals(_languagePreference, tag, StringComparison.OrdinalIgnoreCase) };
            item.Click += (_, _) => { if (!string.Equals(_languagePreference, tag, StringComparison.OrdinalIgnoreCase)) LanguageChosen?.Invoke(this, tag); else item.IsChecked = true; };
            return item;
        }
        menu.Items.Add(Choice("Match the screen", "auto"));
        menu.Items.Add(new MenuFlyoutSeparator());
        foreach (var choice in _languageChoices) menu.Items.Add(Choice(choice, choice));
        menu.Items.Add(new MenuFlyoutSeparator());
        var run = new ToggleMenuFlyoutItem { Text = "Run Python / JavaScript examples to check the code", IsChecked = Services.AppPreferences.Shared.VerifySolutionsByRunning };
        run.Click += (_, _) => Services.AppPreferences.Shared.VerifySolutionsByRunning = run.IsChecked;
        menu.Items.Add(run);
        LanguageButton.Flyout = menu;
    }

    private static Microsoft.UI.Xaml.Media.Brush ThemeBrush(string key) =>
        (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources[key];

    /// <summary>Type is a chip that lights up in the info colour while typing mode is on (macOS toolbarButton isOn).</summary>
    public Microsoft.UI.Xaml.Media.Brush TypeChipBackground => IsTypingMode
        ? new Microsoft.UI.Xaml.Media.SolidColorBrush(WithAlpha(((Microsoft.UI.Xaml.Media.SolidColorBrush)ThemeBrush("StatusInfo")).Color, 0x24))
        : ThemeBrush("CaptureTabGroupBackground");
    public Microsoft.UI.Xaml.Media.Brush TypeChipForeground => IsTypingMode ? ThemeBrush("StatusInfo") : ThemeBrush("TextSecondary");
    private static Windows.UI.Color WithAlpha(Windows.UI.Color color, byte alpha) => Windows.UI.Color.FromArgb(alpha, color.R, color.G, color.B);

    /// <summary>The kind badge (macOS sourceRow): its name, icon, gradient and the language tag. Names and icons follow the shared core.</summary>
    private void ApplyKind(Services.CodeAnalysisResult analysis)
    {
        var kind = (analysis.ScreenKind ?? "").ToLowerInvariant();
        var problem = analysis.ContainsCode && kind == "code" ? analysis.ProblemType : Services.CodeProblemType.Unknown;
        (KindName, KindIcon) = problem switch
        {
            Services.CodeProblemType.Algorithm => ("Algorithm", "function"),
            Services.CodeProblemType.DataStructure => ("Data Structure", "list-bullets"),
            Services.CodeProblemType.SystemDesign => ("System Design", "hard-drives"),
            Services.CodeProblemType.Database => ("SQL", "table"),
            Services.CodeProblemType.Debugging => ("Debugging", "warning"),
            Services.CodeProblemType.General or Services.CodeProblemType.Frontend => ("General", "code"),
            _ => kind switch
            {
                "code" => ("Code", "code"),
                "slide" => ("Slide", "presentation"),
                "data" => ("Data", "table"),
                "chart" => ("Chart", "chart-bar"),
                "diagram" => ("Diagram", "share-network"),
                "report" => ("Report", "file-text"),
                "document" => ("Document", "file-text"),
                "design" => ("Design", "file-text"),
                "dashboard" => ("Dashboard", "chart-bar"),
                "diagnostic" => ("Diagnostic", "warning"),
                _ => ("Screen", "desktop"),
            },
        };
        var accent = ((SolidColorBrush)KindBrush).Color;
        KindGradient = new LinearGradientBrush
        {
            StartPoint = new Windows.Foundation.Point(0, 0), EndPoint = new Windows.Foundation.Point(1, 1),
            GradientStops =
            {
                new GradientStop { Color = accent, Offset = 0 },
                new GradientStop { Color = Windows.UI.Color.FromArgb(0x9E, accent.R, accent.G, accent.B), Offset = 1 },
            },
        };
        NoteBorderBrush = new SolidColorBrush(Windows.UI.Color.FromArgb(0x40, accent.R, accent.G, accent.B));
        KindHairline = new LinearGradientBrush
        {
            StartPoint = new Windows.Foundation.Point(0, 0), EndPoint = new Windows.Foundation.Point(1, 0),
            GradientStops =
            {
                new GradientStop { Color = Windows.UI.Color.FromArgb(0, accent.R, accent.G, accent.B), Offset = 0 },
                new GradientStop { Color = Windows.UI.Color.FromArgb(0xE6, accent.R, accent.G, accent.B), Offset = 0.33 },
                new GradientStop { Color = Windows.UI.Color.FromArgb(0x59, accent.R, accent.G, accent.B), Offset = 0.66 },
                new GradientStop { Color = Windows.UI.Color.FromArgb(0, accent.R, accent.G, accent.B), Offset = 1 },
            },
        };
        var language = analysis.ContainsCode ? (analysis.Language ?? "").Trim() : "";
        LanguageTag = language.Length == 0 ? "" : char.ToUpperInvariant(language[0]) + language[1..].ToLowerInvariant();
    }

    private static Windows.UI.Color Rgb(double r, double g, double b) =>
        Windows.UI.Color.FromArgb(0xFF, (byte)Math.Round(r * 255), (byte)Math.Round(g * 255), (byte)Math.Round(b * 255));

    public string SolutionCodeForCopy => SolutionCode.TrimEnd('▍', ' ');

    public void SetError(string message)
    {
        ErrorText = message;
        Refresh();
    }

    public async void SetCaptureThumbnail(string? base64)
    {
        var version = ++_thumbnailVersion;
        CaptureThumbnail = null;
        Refresh();
        if (string.IsNullOrWhiteSpace(base64)) return;
        try
        {
            using var stream = new Windows.Storage.Streams.InMemoryRandomAccessStream();
            using (var writer = new Windows.Storage.Streams.DataWriter(stream))
            {
                writer.WriteBytes(Convert.FromBase64String(base64));
                await writer.StoreAsync();
                writer.DetachStream();
            }
            stream.Seek(0);
            var image = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage { DecodePixelWidth = 208 };
            await image.SetSourceAsync(stream);
            if (version != _thumbnailVersion) return;
            CaptureThumbnail = image;
            Refresh();
        }
        catch (Exception ex) { Services.AppLogger.Core.Error("Could not show capture thumbnail", ex); }
    }

    public void Clear()
    {
        ErrorText = "";
        _hasAnalysis = false;
        _hasInsight = false;
        KeyPointItems = Array.Empty<KeyPointRow>();
        LanguageTag = "";
        SourceName = "";
        KindHairline = null;
        Headline = Say = KeyPointsText = Ask = WatchOut = "";
        ProblemStatement = ExamplesText = ExtractedCode = Constraints = DetectedLanguage = "";
        _isDebugging = false;
        ClearSolution();
        SetNote(null);
        HasFollowUps = false;
        FollowUpChips.ItemsSource = null;
        IsAnalyzing = false;
        IsProblemTab = true;
        ShowSolutionTab = false;
        Refresh();
    }

    private void ClearSolution()
    {
        SolutionApproach = SolutionCode = SolutionLanguageLabel = SolutionExplanation = "";
        TimeComplexity = SpaceComplexity = Changes = ChecksText = EdgeCasesText = ChangedLinesText = "";
        _checksLabelCore = "Examples";
        _checksSummaryCore = "";
        _isRunningExamples = false;
        ExamplesNote = "";
        ChecksHeading = "Not run · the model's own trace";
        ChecksBorderBrush = new SolidColorBrush(Windows.UI.Color.FromArgb(0x28, 0x80, 0x80, 0x80));
        ChangedLineNumbers = Array.Empty<int>();
        IsTypingMode = false;
        _typingLineNumber = 0;
        TypingPosition = TypingLineText = "";
        _isStreaming = false;
    }

    // ── Keyboard ──────────────────────────────────────────────

    /// <summary>
    /// The panel takes keys only after the user hands it the keyboard (Ctrl+Alt+T, or a
    /// click on it). On macOS a panel that grabbed focus by default turned typing meant
    /// for another app into commands — "1" sent a billable Optimize request.
    /// </summary>
    public bool KeyboardArmed { get; private set; }

    /// <summary>
    /// How to run the numbered chips: the digits are keys only once the panel holds the keyboard,
    /// so say how to get there instead of leaving a bare number (macOS followUpChips).
    /// </summary>
    public string AskNextKeysHint => KeyboardArmed
        ? $"press 1–{_followUpCount}"
        : $"{Services.ShortcutCatalog.Label("panelTab")}, then 1–{_followUpCount}";
    public Brush AskNextHintBrush => ThemeBrush(KeyboardArmed ? "StatusInfo" : "TextDimmed");
    private int _followUpCount;

    /// <summary>Shown only on the Screen tab and only while there is more of the reading below the fold.</summary>
    private void UpdateMoreBelow()
    {
        var scroll = CaptureContentScroll;
        var more = IsProblemTab && !IsAnalyzing && scroll.ScrollableHeight > 4 && scroll.VerticalOffset < scroll.ScrollableHeight - 4;
        MoreBelowCue.Visibility = more ? Visibility.Visible : Visibility.Collapsed;
    }

    /// <summary>macOS symbolEffect(.pulse): the viewfinder breathes while the capture is taken or read.</summary>
    private void PulseLoadingIcon()
    {
        if (Services.AnimationHelper.ReducedMotion) return;
        var visual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(LoadingIcon);
        var animation = visual.Compositor.CreateScalarKeyFrameAnimation();
        animation.InsertKeyFrame(0f, 1f);
        animation.InsertKeyFrame(1f, 0.4f, visual.Compositor.CreateCubicBezierEasingFunction(new System.Numerics.Vector2(.42f, 0), new System.Numerics.Vector2(.58f, 1)));
        animation.Duration = TimeSpan.FromMilliseconds(900);
        animation.Direction = Microsoft.UI.Composition.AnimationDirection.Alternate;
        animation.IterationBehavior = Microsoft.UI.Composition.AnimationIterationBehavior.Forever;
        visual.StartAnimation("Opacity", animation);
    }

    private void ResizeGrip_PointerEntered(object sender, PointerRoutedEventArgs e) => ResizeBar.Opacity = 0.58;
    private void ResizeGrip_PointerExited(object sender, PointerRoutedEventArgs e) => ResizeBar.Opacity = _resizing ? 0.58 : 0.32;

    /// <summary>macOS: the panel's outline turns the info colour while it holds the keyboard.</summary>
    private void ApplyArmedOutline()
    {
        var resources = Application.Current.Resources;
        if (KeyboardArmed && resources.TryGetValue("StatusInfo", out var info) && info is SolidColorBrush brush)
            PanelSurface.BorderBrush = new SolidColorBrush(Windows.UI.Color.FromArgb(0x8C, brush.Color.R, brush.Color.G, brush.Color.B));
        else
            PanelSurface.ClearValue(Border.BorderBrushProperty);
    }

    public void ArmKeyboard() => ArmKeyboard(focus: true);

    private void ArmKeyboard(bool focus)
    {
        if (!KeyboardArmed)
        {
            KeyboardArmed = true;
            KeyboardStateChanged?.Invoke(this, true);
            ApplyArmedOutline();
            RebuildFollowUpChips();
            Refresh();
        }
        if (focus) CaptureContentScroll.Focus(FocusState.Programmatic);
    }

    public void DisarmKeyboard()
    {
        if (!KeyboardArmed) return;
        KeyboardArmed = false;
        KeyboardStateChanged?.Invoke(this, false);
        ApplyArmedOutline();
        RebuildFollowUpChips();
        Refresh();
    }

    private bool IsInside(DependencyObject element)
    {
        for (var current = element; current is not null; current = VisualTreeHelper.GetParent(current))
            if (ReferenceEquals(current, this)) return true;
        return false;
    }

    private void Panel_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (!KeyboardArmed || e.Handled) return;
        // Typing into the language box or a text field is not a command.
        if (e.OriginalSource is TextBox or ComboBox or ComboBoxItem) return;
        int number = e.Key switch
        {
            >= VirtualKey.Number1 and <= VirtualKey.Number6 => e.Key - VirtualKey.Number1 + 1,
            >= VirtualKey.NumberPad1 and <= VirtualKey.NumberPad6 => e.Key - VirtualKey.NumberPad1 + 1,
            _ => 0,
        };
        if (number > 0)
        {
            FollowUpRequested?.Invoke(this, number);
            e.Handled = true;
            return;
        }
        switch (e.Key)
        {
            case VirtualKey.J or VirtualKey.Down: ScrollStepRequested?.Invoke(this, 1); break;
            case VirtualKey.K or VirtualKey.Up: ScrollStepRequested?.Invoke(this, -1); break;
            case VirtualKey.T or VirtualKey.Tab: CycleTab(); break;
            case VirtualKey.L: TypingModeToggled?.Invoke(this, EventArgs.Empty); break;
            case VirtualKey.R: if (CanRegenerate) RegenerateRequested?.Invoke(this, EventArgs.Empty); break;
            case VirtualKey.E: if (CanRerunExamples) RerunExamplesRequested?.Invoke(this, EventArgs.Empty); break;
            case VirtualKey.C: CopyButton_Click(this, new RoutedEventArgs()); break;
            case VirtualKey.Left or (VirtualKey)219: PreviousCaptureRequested?.Invoke(this, EventArgs.Empty); break;
            case VirtualKey.Right or (VirtualKey)221: NextCaptureRequested?.Invoke(this, EventArgs.Empty); break;
            case VirtualKey.Escape:
                if (IsBusy) StopRequested?.Invoke(this, EventArgs.Empty);
                else { DisarmKeyboard(); DismissRequested?.Invoke(this, EventArgs.Empty); }
                break;
            default: return;
        }
        e.Handled = true;
    }

    /// <summary>Switches between the Screen and Solution tabs when there are two.</summary>
    public void CycleTab()
    {
        if (!ShowCodeTabs) return;
        IsProblemTab = !IsProblemTab;
        AfterTabChange();
    }

    private int _anchorIndex;

    /// <summary>Ctrl+Alt+J / K and J / K: step between the sections of the tab on screen.</summary>
    public void ScrollBy(int step)
    {
        var anchors = (IsProblemTab
                ? new FrameworkElement[] { ProblemPanel, FollowUpSection }
                : new FrameworkElement[] { SolutionPanel, SolutionCodeSection, SolutionChecksSection, SolutionExplanationSection, FollowUpSection })
            .Where(element => element.Visibility == Visibility.Visible && element.ActualHeight > 0)
            .ToArray();
        if (anchors.Length == 0) return;
        _anchorIndex = Math.Clamp(_anchorIndex + step, 0, anchors.Length - 1);
        var top = anchors[_anchorIndex].TransformToVisual(ContentStack).TransformPoint(new Windows.Foundation.Point(0, 0)).Y;
        CaptureContentScroll.ChangeView(null, Math.Max(0, top - 4), null, Services.AnimationHelper.ReducedMotion);
    }

    // ── Handlers ──────────────────────────────────────────────

    private void TabChanged(object sender, RoutedEventArgs e)
    {
        IsProblemTab = ReferenceEquals(sender, ProblemTab);
        AfterTabChange();
    }

    private void AfterTabChange()
    {
        _anchorIndex = 0;
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
        {
            if (CaptureContentScroll is null) return;
            CaptureContentScroll.ChangeView(null, 0, null, true);
            Services.AnimationHelper.Reveal(IsProblemTab ? ProblemPanel : SolutionPanel, TimeSpan.FromMilliseconds(180), rise: 0);
        });
    }

    private void DismissButton_Click(object sender, RoutedEventArgs e) => DismissRequested?.Invoke(this, EventArgs.Empty);
    private void RetryButton_Click(object sender, RoutedEventArgs e) => RetryRequested?.Invoke(this, EventArgs.Empty);
    private void RecaptureButton_Click(object sender, RoutedEventArgs e) => RecaptureRequested?.Invoke(this, EventArgs.Empty);
    private void RegenerateButton_Click(object sender, RoutedEventArgs e) => RegenerateRequested?.Invoke(this, EventArgs.Empty);
    private void RerunExamples_Click(object sender, RoutedEventArgs e)
    {
        if (CanRerunExamples) RerunExamplesRequested?.Invoke(this, EventArgs.Empty);
    }
    private void StopButton_Click(object sender, RoutedEventArgs e) => StopRequested?.Invoke(this, EventArgs.Empty);
    private void TypingButton_Click(object sender, RoutedEventArgs e) => TypingModeToggled?.Invoke(this, EventArgs.Empty);
    private void PreviousCapture_Click(object sender, RoutedEventArgs e) => PreviousCaptureRequested?.Invoke(this, EventArgs.Empty);
    private void NextCapture_Click(object sender, RoutedEventArgs e) => NextCaptureRequested?.Invoke(this, EventArgs.Empty);

    private void FollowUpChip_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: int number }) FollowUpRequested?.Invoke(this, number);
    }

    private void CopyButton_Click(object sender, RoutedEventArgs e)
    {
        var textToCopy = _isProblemTab
            ? (HasSay ? Say : string.IsNullOrEmpty(ExtractedCode) ? string.Join("\n\n", new[] { Headline, KeyPointsText, Ask, WatchOut, ProblemStatement }) : ExtractedCode)
            : SolutionCode.TrimEnd('▍', ' ');
        if (string.IsNullOrEmpty(textToCopy)) return;
        var package = new DataPackage();
        package.SetText(textToCopy);
        Clipboard.SetContent(package);
    }

    // ── Resize ────────────────────────────────────────────────

    private bool _resizing;
    private double _resizeStartY;
    private double _resizeStartHeight;

    private void SetContentHeight(double value)
    {
        _manualHeight = Math.Clamp(value, 200, 700);
        OnPropertyChanged(nameof(PanelContentHeight));
    }

    private void ResizeGrip_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        if (!e.GetCurrentPoint(this).Properties.IsLeftButtonPressed) return;
        _resizing = ResizeGrip.CapturePointer(e.Pointer);
        _resizeStartY = e.GetCurrentPoint(null).Position.Y;
        _resizeStartHeight = PanelContentHeight;
        e.Handled = true;
    }

    private void ResizeGrip_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (!_resizing) return;
        SetContentHeight(_resizeStartHeight - (e.GetCurrentPoint(null).Position.Y - _resizeStartY));
        e.Handled = true;
    }

    private void ResizeGrip_PointerReleased(object sender, PointerRoutedEventArgs e)
    {
        _resizing = false;
        ResizeGrip.ReleasePointerCapture(e.Pointer);
        // One report per gesture: the window grows (or shrinks) once, after the drag.
        QueueWantedHeightChanged();
    }

    private void ResizeGrip_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key is not (VirtualKey.Up or VirtualKey.Down)) return;
        SetContentHeight(PanelContentHeight + (e.Key == VirtualKey.Up ? 40 : -40));
        QueueWantedHeightChanged();
        e.Handled = true;
    }

    // ── Change notification ───────────────────────────────────

    /// <summary>
    /// Almost every property here is derived from a few fields, so one empty-name
    /// notification refreshes all x:Bind bindings instead of listing dozens of names.
    /// </summary>
    private void Refresh() => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(string.Empty));

    private void OnPropertyChanged([CallerMemberName] string? name = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}
