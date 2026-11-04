using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Linq;
using System.Runtime.CompilerServices;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.ApplicationModel.DataTransfer;
using Windows.System;

namespace MeetingFlow.WinUI.Controls;

/// <summary>One numbered follow-up chip; the number is the key that runs it.</summary>
public sealed record FollowUpChip(int Number, string Label)
{
    public string Hint => $"{Label} (key {Number}). Uses AI credits.";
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
        RunExamplesToggle.IsChecked = Services.AppPreferences.Shared.VerifySolutionsByRunning;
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
    // The badge, in plain words: "✓ Examples 2/2 passed" or "✕ Examples 1/2 passed" when the code
    // was run, "Examples 2/2 by AI" when it is only the model's own trace, "Examples Running" while
    // they run. Green is only ever used for code that ran.
    private string _checksLabelCore = "Examples";
    private string _checksSummaryCore = "";
    private bool _isRunningExamples;
    public string ChecksBadgeLabel => _isRunningExamples ? "Examples" : _checksLabelCore;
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
    public Brush ChecksBackground { get; private set; } = new SolidColorBrush(Windows.UI.Color.FromArgb(0x20, 0x34, 0xD3, 0x99));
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
    public string SolutionCodeLabel => _isDebugging ? "━  FIXED CODE" : "";
    public bool HasSolutionCodeLabel => _isDebugging;

    // ── Follow-ups, notes, history, typing ────────────────────

    public string NoteLabel { get; private set; } = "";
    public string NoteText { get; private set; } = "";
    public bool IsNoteStreaming { get; private set; }
    public bool HasNote => !string.IsNullOrEmpty(NoteLabel);
    public bool HasFollowUps { get; private set; }
    public bool ShowFollowUpSection => !HasError && !IsAnalyzing && (HasNote || HasFollowUps) && (IsSolutionTab || !ShowSolutionTab);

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
    public bool ShowCodeTabs => ShowSolutionTab && !IsAnalyzing && !HasError;
    public bool ShowInsightHeader => !ShowCodeTabs;
    public bool ShowProblemPanel => IsProblemTab && !HasError && !IsAnalyzing;
    public bool ShowEmptyState => !HasProblem && string.IsNullOrEmpty(Headline) && string.IsNullOrEmpty(KeyPointsText) && !_isAnalyzing && !HasError;
    public bool CanCopy => !IsAnalyzing && !HasError && (HasProblem || !ShowEmptyState || HasSolutionCode);
    public bool CanRegenerate => IsSolutionTab && HasSolutionCode && !IsAnalyzing && !HasError && !IsBusy;
    public string LoadingHeading => AnalysisStatusText.Contains("Read", StringComparison.OrdinalIgnoreCase) ? "Reading the screen" : "Capturing";
    public string LoadingDetail => "Finding what it says, the numbers on it, and what to say…";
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
        : HasError && !HasProblem && string.IsNullOrEmpty(Headline) ? 120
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
        _isDebugging = analysis.IsDebugging;
        KindLabel = string.IsNullOrWhiteSpace(analysis.ScreenKind) ? "Screen insight"
            : analysis.ContainsCode && analysis.ProblemType != Services.CodeProblemType.Unknown ? $"{analysis.ScreenKind} · {analysis.ProblemType}" : analysis.ScreenKind;
        Headline = analysis.Headline;
        Say = analysis.Say;
        // A diagram's points are flows; keep the arrows visible as they are.
        KeyPointsText = string.Join("\n", analysis.KeyPoints.Select(point => "• " + point));
        Ask = analysis.Ask;
        WatchOut = analysis.WatchOut;
        KindBrush = new SolidColorBrush(analysis.ScreenKind.ToLowerInvariant() switch
        {
            "code" => Microsoft.UI.Colors.MediumSlateBlue,
            "slide" => Microsoft.UI.Colors.CornflowerBlue,
            "data" => Microsoft.UI.Colors.Teal,
            "chart" => Microsoft.UI.Colors.Goldenrod,
            "diagram" => Microsoft.UI.Colors.MediumPurple,
            "report" => Microsoft.UI.Colors.MediumSeaGreen,
            "document" => Microsoft.UI.Colors.DodgerBlue,
            "design" => Microsoft.UI.Colors.HotPink,
            "dashboard" => Microsoft.UI.Colors.MediumAquamarine,
            "diagnostic" => Microsoft.UI.Colors.Coral,
            _ => Microsoft.UI.Colors.SlateGray
        });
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
        SolutionCode = isStreaming && !string.IsNullOrEmpty(solution.Code) ? solution.Code + " ▍" : solution.Code;
        SolutionLanguageLabel = solution.Language;
        SolutionExplanation = solution.Explanation;
        TimeComplexity = solution.TimeComplexity;
        SpaceComplexity = solution.SpaceComplexity;
        Changes = solution.Changes;
        EdgeCasesText = string.Join("\n", solution.EdgeCases.Select(edge => "• " + edge));
        SetExamples(solution);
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
            ChecksText = string.Join("\n", solution.Checks.Select(check => "• " + check));
            ChecksBackground = new SolidColorBrush(Windows.UI.Color.FromArgb(0x14, 0x80, 0x80, 0x80));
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
        ChecksBackground = new SolidColorBrush(failed == 0
            ? Windows.UI.Color.FromArgb(0x20, 0x34, 0xD3, 0x99)
            : Windows.UI.Color.FromArgb(0x24, 0xF8, 0x71, 0x71));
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
            Approach = approach, Code = code, Explanation = explanation,
            TimeComplexity = timeComplexity, SpaceComplexity = spaceComplexity,
        }, Array.Empty<int>(), selectTab: true, isStreaming: false);

    public void SetNote(ViewModels.CaptureNote? note)
    {
        NoteLabel = note?.Label.ToUpperInvariant() ?? "";
        NoteText = note is null ? "" : string.IsNullOrEmpty(note.Text) ? "…" : note.Text;
        IsNoteStreaming = note?.IsStreaming == true;
        Refresh();
    }

    public void SetFollowUps(IReadOnlyList<string> labels)
    {
        FollowUpChips.ItemsSource = labels.Select((label, index) => new FollowUpChip(index + 1, label)).ToList();
        HasFollowUps = labels.Count > 0;
        _followUpCount = labels.Count;
        Refresh();
    }

    public void SetHistory(string label, bool hasPrevious, bool hasNext)
    {
        HistoryLabel = label;
        HasPreviousCapture = hasPrevious;
        HasNextCapture = hasNext;
        Refresh();
    }

    public void SetTypingLine(string position, string text)
    {
        IsTypingMode = !string.IsNullOrEmpty(position);
        TypingPosition = position;
        TypingLineText = string.IsNullOrEmpty(text) ? " " : text;
        if (IsTypingMode) IsProblemTab = false;
        Refresh();
    }

    public void SetBusy(bool busy)
    {
        IsBusy = busy;
        if (!busy && _isStreaming && SolutionCode.EndsWith(" ▍", StringComparison.Ordinal))
        {
            SolutionCode = SolutionCode[..^2];
            _isStreaming = false;
        }
        Refresh();
    }

    private bool _settingLanguage;

    public void SetLanguageChoices(IReadOnlyList<string> choices)
    {
        _settingLanguage = true;
        LanguageBox.Items.Clear();
        LanguageBox.Items.Add(new ComboBoxItem { Content = "Match the screen", Tag = "auto" });
        foreach (var choice in choices) LanguageBox.Items.Add(new ComboBoxItem { Content = choice, Tag = choice });
        // Never blank: until a capture says otherwise, the preference is "Match the screen".
        LanguageBox.SelectedIndex = 0;
        _settingLanguage = false;
    }

    /// <summary>Selects the user's preference; "Match the screen" shows the language it resolved to.</summary>
    public void SetLanguage(string preference, string resolved, bool isDebugging)
    {
        _isDebugging = isDebugging;
        _settingLanguage = true;
        foreach (var item in LanguageBox.Items.OfType<ComboBoxItem>())
        {
            if (string.Equals(item.Tag as string, "auto", StringComparison.Ordinal))
                item.Content = $"Match the screen ({resolved})";
            if (string.Equals(item.Tag as string, preference, StringComparison.OrdinalIgnoreCase)) LanguageBox.SelectedItem = item;
        }
        _settingLanguage = false;
        Refresh();
    }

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
        IsTypingMode = false;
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
    private int _followUpCount;

    public void ArmKeyboard() => ArmKeyboard(focus: true);

    private void ArmKeyboard(bool focus)
    {
        if (!KeyboardArmed)
        {
            KeyboardArmed = true;
            KeyboardStateChanged?.Invoke(this, true);
            Refresh();
        }
        if (focus) CaptureContentScroll.Focus(FocusState.Programmatic);
    }

    public void DisarmKeyboard()
    {
        if (!KeyboardArmed) return;
        KeyboardArmed = false;
        KeyboardStateChanged?.Invoke(this, false);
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
            case VirtualKey.Left: PreviousCaptureRequested?.Invoke(this, EventArgs.Empty); break;
            case VirtualKey.Right: NextCaptureRequested?.Invoke(this, EventArgs.Empty); break;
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
    private void RunExamplesToggle_Click(object sender, RoutedEventArgs e) =>
        Services.AppPreferences.Shared.VerifySolutionsByRunning = RunExamplesToggle.IsChecked == true;
    private void PreviousCapture_Click(object sender, RoutedEventArgs e) => PreviousCaptureRequested?.Invoke(this, EventArgs.Empty);
    private void NextCapture_Click(object sender, RoutedEventArgs e) => NextCaptureRequested?.Invoke(this, EventArgs.Empty);

    private void FollowUpChip_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: int number }) FollowUpRequested?.Invoke(this, number);
    }

    private void LanguageBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_settingLanguage || LanguageBox.SelectedItem is not ComboBoxItem { Tag: string language }) return;
        LanguageChosen?.Invoke(this, language);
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
        SetContentHeight(PanelContentHeight + (e.Key == VirtualKey.Up ? 20 : -20));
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
