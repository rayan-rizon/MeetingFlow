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
    }

    // ── Events ────────────────────────────────────────────────

    public event PropertyChangedEventHandler? PropertyChanged;
    public event EventHandler? DismissRequested;
    public event EventHandler? RetryRequested;
    public event EventHandler? RecaptureRequested;
    public event EventHandler? RegenerateRequested;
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
    public string ChecksSummary { get; private set; } = "";
    public Brush ChecksBackground { get; private set; } = new SolidColorBrush(Windows.UI.Color.FromArgb(0x20, 0x34, 0xD3, 0x99));
    public string ChangedLinesText { get; private set; } = "";
    private bool _isStreaming;

    public bool HasApproach => !string.IsNullOrWhiteSpace(SolutionApproach);
    public bool HasSolutionCode => !string.IsNullOrEmpty(SolutionCode);
    public bool HasExplanation => !string.IsNullOrWhiteSpace(SolutionExplanation);
    public bool HasTimeComplexity => !string.IsNullOrWhiteSpace(TimeComplexity);
    public bool HasSpaceComplexity => !string.IsNullOrWhiteSpace(SpaceComplexity);
    public bool HasChanges => !string.IsNullOrWhiteSpace(Changes);
    public bool HasChecks => !string.IsNullOrWhiteSpace(ChecksText);
    public bool HasEdgeCases => !string.IsNullOrWhiteSpace(EdgeCasesText);
    public bool HasChecksOrEdgeCases => HasChecks || HasEdgeCases;
    public bool HasChangedLines => !string.IsNullOrEmpty(ChangedLinesText);
    public string SolutionTabTitle => _isDebugging ? "Fix" : "Solution";
    public string SolutionCodeLabel => _isDebugging ? "━  FIXED CODE" : "━  SOLUTION";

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

    private double _contentHeight = double.IsFinite(Services.AppPreferences.Shared.CodePanelHeight)
        ? Math.Clamp(Services.AppPreferences.Shared.CodePanelHeight, 200, 700) : 340;
    public double PanelContentHeight => IsAnalyzing ? 0 : HasError && !HasProblem && string.IsNullOrEmpty(Headline) ? 120 : _contentHeight;

    // ── Public API ────────────────────────────────────────────

    public void SetAnalysis(Services.CodeAnalysisResult analysis)
    {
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
        ShowSolutionTab = analysis.WarrantsSolutionCall && analysis.ContainsCode;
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
        ChecksText = string.Join("\n", solution.Checks.Select(check => "• " + check));
        EdgeCasesText = string.Join("\n", solution.EdgeCases.Select(edge => "• " + edge));
        bool allPass = solution.Checks.Count > 0 && solution.PassingChecks == solution.Checks.Count;
        ChecksSummary = solution.Checks.Count > 0 ? $"{solution.PassingChecks}/{solution.Checks.Count} pass" : "";
        ChecksBackground = new SolidColorBrush(allPass
            ? Windows.UI.Color.FromArgb(0x20, 0x34, 0xD3, 0x99)
            : Windows.UI.Color.FromArgb(0x20, 0xFB, 0xBF, 0x24));
        ChangedLinesText = changedLines.Count > 0 ? $"Changed lines: {string.Join(", ", changedLines)}" : "";
        _isStreaming = isStreaming;
        ShowSolutionTab = true;
        if (selectTab) IsProblemTab = false;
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
        TimeComplexity = SpaceComplexity = Changes = ChecksText = EdgeCasesText = ChecksSummary = ChangedLinesText = "";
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
    private void StopButton_Click(object sender, RoutedEventArgs e) => StopRequested?.Invoke(this, EventArgs.Empty);
    private void TypingButton_Click(object sender, RoutedEventArgs e) => TypingModeToggled?.Invoke(this, EventArgs.Empty);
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
        _contentHeight = Math.Clamp(value, 200, 700);
        Services.AppPreferences.Shared.CodePanelHeight = _contentHeight;
        OnPropertyChanged(nameof(PanelContentHeight));
    }

    private void ResizeGrip_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        if (!e.GetCurrentPoint(this).Properties.IsLeftButtonPressed) return;
        _resizing = ResizeGrip.CapturePointer(e.Pointer);
        _resizeStartY = e.GetCurrentPoint(null).Position.Y;
        _resizeStartHeight = _contentHeight;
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
    }

    private void ResizeGrip_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key is not (VirtualKey.Up or VirtualKey.Down)) return;
        SetContentHeight(_contentHeight + (e.Key == VirtualKey.Up ? 20 : -20));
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
