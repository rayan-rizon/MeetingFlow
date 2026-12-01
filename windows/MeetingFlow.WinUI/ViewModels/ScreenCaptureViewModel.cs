using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Drawing;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.UI.Dispatching;
using MeetingFlow.WinUI.Services;
using CoreFollowUp = uniffi.meeting_flow_core.CaptureFollowUp;
using Rectangle = System.Drawing.Rectangle;

namespace MeetingFlow.WinUI.ViewModels;

/// <summary>One capture and everything worked out from it (macOS CaptureRecord).</summary>
public sealed class CaptureRecord
{
    public Guid Id { get; } = Guid.NewGuid();
    public DateTime CapturedAt { get; } = DateTime.UtcNow;
    public string? ThumbnailBase64 { get; init; }
    public string SourceName { get; init; } = string.Empty;
    public int ImageCount { get; init; } = 1;
    public Services.CodeAnalysisResult? Analysis { get; set; }
    public Services.CodeSolution? Solution { get; set; }
    /// <summary>Why the examples were not run when they could have been ("install Python 3…").</summary>
    public string? ExamplesNote { get; set; }
    public CaptureNote? Note { get; set; }
    /// <summary>Solutions this capture had before Optimize / Brute force replaced them.</summary>
    public List<Services.CodeSolution> EarlierSolutions { get; } = new();
    public long ReportGeneration { get; init; }
}

/// <summary>A short answer to a follow-up, shown under the reading or the solution.</summary>
public sealed record CaptureNote(string Label, string Text, bool IsStreaming);

/// <summary>Where the last capture came from, so Ctrl+Alt+R can take it again with no picker.</summary>
internal sealed record CaptureSource(CaptureSelectionKind Kind, IntPtr Window, Rectangle Monitor, Rectangle MonitorPixels, string Name);

/// <summary>
/// The one capture pipeline: pick → capture → read → solve → follow up.
/// WinUI 3 port of ScreenCaptureViewModel.swift (macOS).
///
/// There used to be two: Ctrl+Alt+S read a window chosen in a toolbar flyout and showed the
/// result in the capture panel, while Ctrl+Alt+A dragged out an area that went to the
/// composer. Both now open the same picker (<see cref="CaptureSelectionWindow"/>) and differ
/// only in when the capture is read: Ctrl+Alt+S reads it now, Ctrl+Alt+A adds it to the
/// stack for a question or a combined reading. Ctrl+Alt+R takes the last source again.
/// </summary>
public sealed class ScreenCaptureViewModel : INotifyPropertyChanged, IDisposable
{
    public static readonly ScreenCaptureViewModel Shared = new();

    private readonly DispatcherQueue _dispatcherQueue;
    private readonly AreaCaptureService _area = AreaCaptureService.Shared;

    private ScreenCaptureViewModel()
    {
        _dispatcherQueue = DispatcherQueue.GetForCurrentThread();
        EventBus.Shared.OnSessionEvent += HandleSessionEvent;
        SupabaseService.Shared.PropertyChanged += HandleAccessChanged;
        SubscriptionService.Shared.PropertyChanged += HandleAccessChanged;
        _area.Changed += () => OnPropertyChanged(nameof(StackCount));
    }

    // ── State ─────────────────────────────────────────────────
    private bool _isCapturing;
    private bool _isAnalyzing;
    private bool _isSolvingCode;
    private bool _isRunningFollowUp;
    private bool _isCodePanelVisible;
    private bool _isMeetingActive;
    private bool _isSelecting;
    private bool _isTypingMode;
    private int _typingLine;
    private string _statusText = string.Empty;
    private string _errorMessage = string.Empty;
    private readonly List<CaptureRecord> _records = new();
    private int _currentIndex;
    private CaptureSource? _lastSource;
    private Guid? _busyRecordId;
    private CancellationTokenSource? _pipelineCts;
    private CancellationTokenSource? _followUpCts;

    /// <summary>History is for paging within a meeting, not an archive.</summary>
    public const int MaximumRecords = 12;

    // ── Bindable state ────────────────────────────────────────

    public bool IsCapturing { get => _isCapturing; private set { if (SetField(ref _isCapturing, value)) NotifyBusy(); } }
    public bool IsAnalyzing { get => _isAnalyzing; private set { if (SetField(ref _isAnalyzing, value)) NotifyBusy(); } }
    public bool IsSolvingCode { get => _isSolvingCode; private set { if (SetField(ref _isSolvingCode, value)) NotifyBusy(); } }
    public bool IsRunningFollowUp { get => _isRunningFollowUp; private set { if (SetField(ref _isRunningFollowUp, value)) NotifyBusy(); } }
    public bool IsBusy => IsCapturing || IsAnalyzing || IsSolvingCode || IsRunningFollowUp;

    /// <summary>True while the capture on screen is still being read, solved or followed up.</summary>
    public bool IsBusyOnCurrent => CurrentRecord is { } current && _busyRecordId == current.Id && IsBusy;

    public bool IsCodePanelVisible { get => _isCodePanelVisible; set => SetField(ref _isCodePanelVisible, value); }
    public string StatusText { get => _statusText; private set => SetField(ref _statusText, value); }
    public string ErrorMessage { get => _errorMessage; private set => SetField(ref _errorMessage, value); }

    private CaptureRecord? CurrentRecord => _currentIndex >= 0 && _currentIndex < _records.Count ? _records[_currentIndex] : null;

    public Services.CodeAnalysisResult? AnalysisResult => CurrentRecord?.Analysis;
    public Services.CodeSolution? CodeSolution => CurrentRecord?.Solution;
    public CaptureNote? Note => CurrentRecord?.Note;
    public string? CaptureThumbnailBase64 => CurrentRecord?.ThumbnailBase64;
    public string SourceName => CurrentRecord?.SourceName ?? string.Empty;
    public string ScreenContext => AnalysisResult?.ScreenContext ?? string.Empty;
    public bool HasScreenContext => !string.IsNullOrWhiteSpace(ScreenContext);
    public bool HasCodeResult => AnalysisResult?.ContainsCode == true;

    public int RecordCount => _records.Count;
    public int CurrentIndex => _currentIndex;
    public bool IsCurrentFromHistory { get; private set; }
    public bool HasPreviousCapture => _currentIndex > 0;
    public bool HasNextCapture => _currentIndex < _records.Count - 1;
    public string HistoryLabel => _records.Count > 1 ? $"{_currentIndex + 1}/{_records.Count}" : string.Empty;
    public bool CanRecapture => _lastSource is not null;
    /// <summary>A reading from this meeting is kept but its panel is closed.</summary>
    public bool CanReopen => !IsCodePanelVisible && _records.Count > 0;
    /// <summary>The current solution's examples are being run.</summary>
    public bool IsRunningExamples { get => _isRunningExamples; private set => SetField(ref _isRunningExamples, value); }
    private bool _isRunningExamples;
    public string? ExamplesNote => CurrentRecord?.ExamplesNote;
    /// <summary>Raised when the panel is closed by the user while a reading is kept, so the overlay can say how to reopen it.</summary>
    public event Action? ClosedWithReadingKept;
    public int StackCount => _area.Attachments.Count;

    public bool IsDebugging => AnalysisResult?.IsDebugging == true;

    /// <summary>The follow-ups for the current capture, in key order (1–6).</summary>
    internal IReadOnlyList<CoreFollowUp> FollowUpActions =>
        AnalysisResult is { } analysis && !IsBusyOnCurrent
            ? CodeAnalysisService.FollowUpActions(analysis, CodeSolution is not null)
            : Array.Empty<CoreFollowUp>();

    public IReadOnlyList<string> FollowUpLabels => FollowUpActions.Select(CodeAnalysisService.FollowUpLabel).ToArray();

    /// <summary>Lines of a fix that differ from the code on screen (1-based).</summary>
    public IReadOnlyList<int> ChangedSolutionLines =>
        IsDebugging && CodeSolution is { } solution && AnalysisResult is { } analysis
            ? CodeAnalysisService.ChangedLines(analysis.ExtractedCode, solution.Code)
            : Array.Empty<int>();

    public string SolutionLanguage => AnalysisResult is { } analysis
        ? CodeAnalysisService.ResolveLanguage(analysis)
        : AppPreferences.Shared.CodingLanguage;

    public string LanguagePreference => AppPreferences.Shared.CodingLanguage;

    public static IReadOnlyList<string> LanguageChoices { get; } =
        ["Python", "Java", "C++", "JavaScript", "TypeScript", "Go", "C#", "Kotlin", "Swift", "Rust", "C", "Ruby", "SQL"];

    // ── Typing mode ───────────────────────────────────────────

    /// <summary>One line of the solution at a time, large, for typing it in by hand.</summary>
    public bool IsTypingMode { get => _isTypingMode; private set { if (SetField(ref _isTypingMode, value)) NotifyTyping(); } }
    public int TypingLine { get => _typingLine; private set { if (SetField(ref _typingLine, value)) NotifyTyping(); } }
    private string[] SolutionLines => (CodeSolution?.Code ?? string.Empty).Replace("\r\n", "\n").Split('\n');
    public string TypingLineText => IsTypingMode && TypingLine < SolutionLines.Length ? SolutionLines[TypingLine] : string.Empty;
    public string TypingPosition => IsTypingMode ? $"Line {TypingLine + 1} of {SolutionLines.Length}" : string.Empty;

    public bool IsMeetingActive => _isMeetingActive;
    public bool IsAvailableForUser =>
        SupabaseService.Shared.IsAuthenticated &&
        SubscriptionService.Shared.CanUseVision &&
        SubscriptionService.Shared.CanStartBillableRequest;

    /// <summary>Set by the panel while it holds the keyboard (after Ctrl+Alt+T or a click).</summary>
    public bool PanelHasKeyboard { get; set; }

    /// <summary>The panel should take the keyboard (Ctrl+Alt+T, first press).</summary>
    public event Action? FocusRequested;
    /// <summary>Switch the panel's tab (Ctrl+Alt+T once the panel has the keyboard, or T / Tab in it).</summary>
    public event Action? TabCycleRequested;
    /// <summary>Scroll the panel by one section (+1 down, −1 up).</summary>
    public event Action<int>? ScrollRequested;

    // ── Capture ───────────────────────────────────────────────

    /// <summary>Kept for the event bus and older callers: open the picker in read-now mode.</summary>
    public Task TriggerCaptureAsync() => BeginCaptureAsync(stackOnly: false);

    /// <summary>
    /// Ctrl+Alt+S (read now) and Ctrl+Alt+A (add to stack): open the one capture picker.
    /// Safe to call from any thread.
    /// </summary>
    public Task BeginCaptureAsync(bool stackOnly)
    {
        if (_dispatcherQueue.HasThreadAccess) return BeginCaptureOnUIAsync(stackOnly);
        var completion = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        if (!_dispatcherQueue.TryEnqueue(async () =>
            {
                try { await BeginCaptureOnUIAsync(stackOnly); completion.SetResult(); }
                catch (Exception ex) { completion.SetException(ex); }
            }))
            completion.SetException(new InvalidOperationException("The capture dispatcher is unavailable."));
        return completion.Task;
    }

    public event Action? NoMeetingRefused;

    private async Task BeginCaptureOnUIAsync(bool stackOnly)
    {
        if (_isSelecting || _area.IsSelecting) return;
        if (AreaCaptureService.BlockReason() is { } reason)
        {
            if (stackOnly) _area.Report(reason);
            else if (reason == AreaCaptureService.NoMeetingReason) NoMeetingRefused?.Invoke();
            else ReportError(reason);
            return;
        }
        if (stackOnly && !_area.CanAddAttachment)
        {
            _area.Report($"Up to {AreaCaptureService.MaximumAttachments} screenshots. Read or send them first.");
            return;
        }

        _isSelecting = true;
        _area.SetSelecting(true);
        List<(Bitmap Frozen, Rectangle Monitor)>? frozenMonitors = null;
        try
        {
            frozenMonitors = AreaCaptureService.FreezeAllMonitors();
            var windows = ScreenCaptureService.Shared.GetWindowsFrontToBack();
            var picked = await CaptureSelectionWindow.SelectAsync(frozenMonitors, windows, stackOnly);
            if (picked is null) return;

            var matched = frozenMonitors.FirstOrDefault(m => m.Monitor == picked.Monitor);
            var source = new CaptureSource(picked.Kind, picked.Window, picked.Monitor, picked.MonitorPixels, picked.Name);
            using var image = await GrabAsync(source, matched.Frozen);
            if (image is null) return;
            _lastSource = source;
            OnPropertyChanged(nameof(CanRecapture));

            if (picked.StackOnly)
            {
                // The options button's badge pops; no status text.
                _area.Append(image);
                return;
            }
            if (_area.Attachments.Count > 0 && _area.CanAddAttachment)
            {
                // Something is already stacked: this capture is its last piece.
                _area.Append(image);
                await AnalyzeStackAsync();
            }
            else
            {
                await ReadAsync(image, source.Name);
            }
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Capture failed", ex);
            ReportError("Couldn't capture the screen. Try again.");
        }
        finally
        {
            if (frozenMonitors is not null)
                foreach (var (bmp, _) in frozenMonitors) bmp.Dispose();
            _isSelecting = false;
            _area.SetSelecting(false);
        }
    }

    /// <summary>Ctrl+Alt+R: take the last window or area again and read it, with no picker.</summary>
    public async Task RecaptureLastAsync()
    {
        if (_lastSource is not { } source)
        {
            await BeginCaptureAsync(stackOnly: false);
            return;
        }
        if (AreaCaptureService.BlockReason() is { } reason) { ReportError(reason); return; }
        using var image = await GrabAsync(source, frozen: null);
        if (image is not null) await ReadAsync(image, source.Name);
    }

    /// <summary>Ctrl+Alt+Enter with screenshots stacked, or Read as one: the stack as one screen.</summary>
    public async Task AnalyzeStackAsync()
    {
        int count = _area.Attachments.Count;
        if (count == 0) return;
        if (!_isMeetingActive) { _area.Report(AreaCaptureService.NoMeetingReason); return; }
        var base64 = _area.AttachmentBase64;
        if (base64 is null) return;
        await ReadEncodedAsync(base64, signature: null, imageCount: count,
            sourceName: count == 1 ? "Screenshot" : $"{count} screenshots", clearStack: true);
    }

    /// <summary>
    /// Takes the pixels for a source. Free: nothing is uploaded here. A window is
    /// captured on its own (what is behind another window included); if that is
    /// unavailable the visible part of it is cut from the frozen screen.
    /// </summary>
    private async Task<Bitmap?> GrabAsync(CaptureSource source, Bitmap? frozen)
    {
        IsCapturing = true;
        try
        {
            if (source.Kind == CaptureSelectionKind.Window)
            {
                if (await ScreenCaptureService.Shared.CaptureWindowBitmapAsync(source.Window) is { } window) return window;
                if (frozen is null)
                {
                    _lastSource = null;
                    OnPropertyChanged(nameof(CanRecapture));
                    ReportError("That window closed or can't be captured. Capture again.");
                    return null;
                }
            }
            bool ownsFrozen = frozen is null;
            var screen = frozen ?? AreaCaptureService.FreezeMonitor(source.Monitor);
            try
            {
                var rect = Rectangle.Intersect(source.MonitorPixels, new Rectangle(System.Drawing.Point.Empty, screen.Size));
                if (rect.Width <= 0 || rect.Height <= 0) return null;
                return screen.Clone(rect, screen.PixelFormat);
            }
            finally
            {
                if (ownsFrozen) screen.Dispose();
            }
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Capture failed", ex);
            ReportError("Couldn't capture the screen. Try again.");
            return null;
        }
        finally
        {
            IsCapturing = false;
        }
    }

    private Task ReadAsync(Bitmap image, string sourceName)
    {
        var jpeg = ScreenCaptureService.EncodeDownscaledJpeg(image);
        if (jpeg.Length == 0)
        {
            ReportError("That capture could not be prepared. Try again.");
            return Task.CompletedTask;
        }
        return ReadEncodedAsync(Convert.ToBase64String(jpeg), CaptureSignature.FromImage(image), 1, sourceName, clearStack: false);
    }

    /// <summary>Reads one capture, or a stack of them as one screen, into a new record.</summary>
    private async Task ReadEncodedAsync(string base64, CaptureSignature? signature, int imageCount, string sourceName, bool clearStack)
    {
        if (IsAnalyzing || IsSolvingCode)
        {
            StatusText = "Already reading — one moment";
            return;
        }
        if (!IsAvailableForUser)
        {
            ReportError(!SubscriptionService.Shared.CanUseVision
                ? "Screen capture is not included in this plan."
                : SubscriptionService.Shared.IsFreePlan
                    ? "You're out of credits. Choose a plan to keep going."
                    : "You're out of credits. Add a Boost pack or upgrade to keep going.");
            return;
        }

        _pipelineCts?.Cancel();
        _pipelineCts?.Dispose();
        _pipelineCts = new CancellationTokenSource();
        var ct = _pipelineCts.Token;

        var record = new CaptureRecord
        {
            ThumbnailBase64 = base64, SourceName = sourceName, ImageCount = imageCount,
            ReportGeneration = SessionCaptureStore.Shared.Generation,
        };
        Push(record);
        _busyRecordId = record.Id;
        ErrorMessage = string.Empty;
        IsTypingMode = false;
        IsCodePanelVisible = true;
        IsAnalyzing = true;
        StatusText = imageCount > 1 ? $"Reading {imageCount} screenshots…" : "Reading screen…";
        if (clearStack) _area.Clear();

        try
        {
            var analysis = await CodeAnalysisService.Shared.AnalyzeScreenshotAsync(base64, signature, imageCount, ct,
                onRetry: () => StatusText = "Couldn't read it the first time — trying once more…");
            ct.ThrowIfCancellationRequested();
            IsAnalyzing = false;
            Update(record.Id, r => r.Analysis = analysis);
            RecordForReport(record, analysis);
            PushScreenContext(analysis.ScreenContext);
            EventBus.Shared.PublishScreenContextUpdated(analysis.ScreenContext);
            EventBus.Shared.PublishCodeAnalysisComplete(analysis.ContainsCode);

            if (AppPreferences.Shared.CodingSupportEnabled && analysis.WarrantsSolutionCall && analysis.ContainsCode && !string.IsNullOrWhiteSpace(analysis.ProblemStatement))
                await SolveAsync(record, analysis, ct);

            StatusText = !analysis.HasInsight ? "Couldn't read that"
                : AppPreferences.Shared.CodingSupportEnabled && analysis.WarrantsSolutionCall ? "Answer ready"
                : $"{analysis.ScreenKind} read";
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            StatusText = string.Empty;
        }
        catch (Exception ex)
        {
            Services.AppLogger.AI.Error($"ScreenCaptureViewModel: {ex.Message}");
            ReportError(ex is CaptureRequestBlockedException ? ex.Message : ErrorPresentation.Message(ex, "Couldn't read that screen."));
        }
        finally
        {
            IsAnalyzing = false;
            IsSolvingCode = false;
            if (_busyRecordId == record.Id) _busyRecordId = null;
            NotifyBusy();
        }
    }

    /// <summary>
    /// Runs the solution's examples for real and puts the outcome on the record.
    /// The code is already on screen by now, so this only changes the Examples
    /// line from "traced by the model" to "ran". A solution replaced while the
    /// run was going is left alone (macOS runExamples).
    /// </summary>
    private async Task<Services.CodeSolution> RunExamplesAsync(CaptureRecord record, Services.CodeSolution solution, CancellationToken ct, bool force = false)
    {
        if (!force && !AppPreferences.Shared.VerifySolutionsByRunning) return solution;
        IsRunningExamples = true;
        try
        {
            var (verified, note) = await CodeAnalysisService.CheckAsync(solution, force, ct);
            Update(record.Id, r =>
            {
                if (r.Solution?.Code != solution.Code) return;
                r.ExamplesNote = note;
                if (verified.WasRun) r.Solution = verified;
            });
            return verified.WasRun ? verified : solution;
        }
        finally
        {
            IsRunningExamples = false;
        }
    }

    /// <summary>Streams a solution into a record.</summary>
    private async Task SolveAsync(CaptureRecord record, Services.CodeAnalysisResult analysis, CancellationToken ct)
    {
        var language = CodeAnalysisService.ResolveLanguage(analysis);
        IsSolvingCode = true;
        _busyRecordId = record.Id;
        StatusText = analysis.IsDebugging ? "Finding the fix…" : $"Writing the {language} solution…";
        try
        {
            var solution = await CodeAnalysisService.Shared.StreamSolutionAsync(analysis, language,
                partial => Update(record.Id, r => r.Solution = partial), ct);
            if (solution is null) return;
            Update(record.Id, r => r.Solution = solution);
            var checkedSolution = await RunExamplesAsync(record, solution, ct);
            AttachSolutionToReport(record, checkedSolution);
        }
        finally
        {
            IsSolvingCode = false;
        }
    }

    // ── Solution actions ──────────────────────────────────────

    /// <summary>Writes a different solution for the current problem. Billed as a text request.</summary>
    public async Task RegenerateSolutionAsync()
    {
        if (CurrentRecord is not { Analysis: { WarrantsSolutionCall: true } analysis } record || IsBusy) return;
        if (record.Solution is { } earlier) record.EarlierSolutions.Add(earlier);
        Update(record.Id, r => { r.Solution = null; r.Note = null; });
        _pipelineCts?.Cancel();
        _pipelineCts?.Dispose();
        _pipelineCts = new CancellationTokenSource();
        var ct = _pipelineCts.Token;
        ErrorMessage = string.Empty;
        try { await SolveAsync(record, analysis, ct); StatusText = "Solution ready"; }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
        catch (Exception ex)
        {
            ReportError(ex is CaptureRequestBlockedException ? ex.Message : ErrorPresentation.Message(ex, "Couldn't write a solution."));
        }
        finally
        {
            if (_busyRecordId == record.Id) _busyRecordId = null;
            NotifyBusy();
        }
    }

    /// <summary>Sets the solution language and, when a solution is showing, rewrites it.</summary>
    public async Task SetSolutionLanguageAsync(string language)
    {
        if (string.Equals(language, AppPreferences.Shared.CodingLanguage, StringComparison.Ordinal)) return;
        AppPreferences.Shared.CodingLanguage = language;
        OnPropertyChanged(nameof(LanguagePreference));
        OnPropertyChanged(nameof(SolutionLanguage));
        if (CodeSolution is not null && !IsDebugging) await RegenerateSolutionAsync();
    }

    /// <summary>Runs the follow-up at a 1-based position (keys 1–6 in the panel).</summary>
    public Task RunFollowUpAsync(int position)
    {
        var actions = FollowUpActions;
        return position >= 1 && position <= actions.Count ? RunFollowUpAsync(actions[position - 1]) : Task.CompletedTask;
    }

    internal async Task RunFollowUpAsync(CoreFollowUp action)
    {
        if (CurrentRecord is not { Analysis: { } analysis } record || IsBusy) return;
        var label = CodeAnalysisService.FollowUpLabel(action);
        var language = record.Solution?.Language ?? CodeAnalysisService.ResolveLanguage(analysis);
        bool producesCode = CodeAnalysisService.FollowUpProducesCode(action);
        _busyRecordId = record.Id;
        IsRunningFollowUp = true;
        ErrorMessage = string.Empty;
        StatusText = $"{label}…";
        var previous = record.Solution;
        if (producesCode && previous is not null) record.EarlierSolutions.Add(previous);
        if (!producesCode) Update(record.Id, r => r.Note = new CaptureNote(label, string.Empty, true));

        _followUpCts?.Cancel();
        _followUpCts?.Dispose();
        _followUpCts = new CancellationTokenSource();
        var ct = _followUpCts.Token;
        try
        {
            var (solution, note) = await CodeAnalysisService.Shared.StreamFollowUpAsync(action, analysis, previous, language,
                partial => Update(record.Id, r => r.Solution = partial),
                text => Update(record.Id, r => r.Note = new CaptureNote(label, text, true)), ct);
            if (solution is not null)
            {
                Update(record.Id, r => r.Solution = solution);
                var checkedSolution = await RunExamplesAsync(record, solution, ct);
                AttachSolutionToReport(record, checkedSolution);
            }
            if (note is not null) Update(record.Id, r => r.Note = new CaptureNote(label, note, false));
            StatusText = $"{label} ready";
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            Update(record.Id, r => r.Note = r.Note is { } current ? current with { IsStreaming = false } : null);
            StatusText = string.Empty;
        }
        catch (Exception ex)
        {
            Update(record.Id, r => r.Note = null);
            ReportError(ex is CaptureRequestBlockedException ? ex.Message : ErrorPresentation.Message(ex, "Couldn't run that."));
        }
        finally
        {
            IsRunningFollowUp = false;
            if (_busyRecordId == record.Id) _busyRecordId = null;
            NotifyBusy();
        }
    }

    /// <summary>Stops whatever is streaming. The proxy bills only what was generated.</summary>
    public void CancelWork()
    {
        _pipelineCts?.Cancel();
        _followUpCts?.Cancel();
        StatusText = string.Empty;
    }

    // ── History ───────────────────────────────────────────────

    public void ShowPreviousCapture() => MoveInHistory(-1);
    public void ShowNextCapture() => MoveInHistory(1);

    private void MoveInHistory(int step)
    {
        int target = _currentIndex + step;
        if (target < 0 || target >= _records.Count) return;
        _currentIndex = target;
        IsCurrentFromHistory = true;
        IsTypingMode = false;
        NotifyRecord();
    }

    private void Push(CaptureRecord record)
    {
        _records.Add(record);
        if (_records.Count > MaximumRecords) _records.RemoveRange(0, _records.Count - MaximumRecords);
        _currentIndex = _records.Count - 1;
        IsCurrentFromHistory = false;
        NotifyRecord();
    }

    /// <summary>Writes into a record; the panel refreshes only when it is the one on screen.</summary>
    private void Update(Guid id, Action<CaptureRecord> mutate)
    {
        void Apply()
        {
            var record = _records.FirstOrDefault(r => r.Id == id);
            if (record is null) return;
            mutate(record);
            if (ReferenceEquals(record, CurrentRecord)) NotifyRecord();
        }
        if (_dispatcherQueue.HasThreadAccess) Apply();
        else _dispatcherQueue.TryEnqueue(Apply);
    }

    private void NotifyRecord()
    {
        foreach (var name in new[]
                 {
                     nameof(AnalysisResult), nameof(CodeSolution), nameof(Note), nameof(CaptureThumbnailBase64),
                     nameof(SourceName), nameof(ScreenContext), nameof(HasScreenContext), nameof(HasCodeResult),
                     nameof(RecordCount), nameof(CurrentIndex), nameof(HasPreviousCapture), nameof(HasNextCapture),
                     nameof(HistoryLabel), nameof(IsDebugging), nameof(FollowUpLabels), nameof(ChangedSolutionLines),
                     nameof(SolutionLanguage), nameof(IsBusyOnCurrent), nameof(ExamplesNote),
                 })
            OnPropertyChanged(name);
        NotifyTyping();
    }

    // ── Keyboard ──────────────────────────────────────────────

    /// <summary>Ctrl+Alt+J / K and J / K in the panel: scroll, or step lines in typing mode.</summary>
    public void Scroll(int step)
    {
        if (IsTypingMode) TypingLine = Math.Clamp(TypingLine + step, 0, Math.Max(0, SolutionLines.Length - 1));
        else ScrollRequested?.Invoke(step);
    }

    /// <summary>Ctrl+Alt+T: the first press gives the panel the keyboard; later presses switch tab.</summary>
    public void CycleTab()
    {
        if (!PanelHasKeyboard) FocusRequested?.Invoke();
        else TabCycleRequested?.Invoke();
    }

    public void ToggleTypingMode()
    {
        if (CodeSolution is null) return;
        TypingLine = 0;
        IsTypingMode = !IsTypingMode;
    }

    private void NotifyTyping()
    {
        OnPropertyChanged(nameof(TypingLineText));
        OnPropertyChanged(nameof(TypingPosition));
    }

    // ── Report, context, errors ───────────────────────────────

    private static void RecordForReport(CaptureRecord record, Services.CodeAnalysisResult analysis)
    {
        var problemText = !string.IsNullOrWhiteSpace(analysis.ProblemStatement)
            ? analysis.ProblemStatement
            : string.Join("\n", new[] { analysis.Headline }.Concat(analysis.KeyPoints.Select(point => "• " + point))
                .Where(line => !string.IsNullOrWhiteSpace(line)));
        SessionCaptureStore.Shared.Record(record.ReportGeneration, new Models.ReportCapture(
            record.Id, record.CapturedAt, analysis.ScreenContext,
            analysis.ContainsCode ? analysis.ProblemType.ToString() : analysis.ScreenKind,
            analysis.Language, problemText, analysis.ContainsCode));
    }

    /// <summary>The report shows the solution the user ended up with, not every attempt.</summary>
    private static void AttachSolutionToReport(CaptureRecord record, Services.CodeSolution solution)
    {
        if (record.Analysis is not { } analysis) return;
        SessionCaptureStore.Shared.Record(record.ReportGeneration, new Models.ReportCapture(
            record.Id, record.CapturedAt, analysis.ScreenContext,
            analysis.ContainsCode ? analysis.ProblemType.ToString() : analysis.ScreenKind,
            analysis.Language, analysis.ProblemStatement, analysis.ContainsCode,
            solution.Approach, solution.Code));
    }

    private void ReportError(string message)
    {
        ErrorMessage = message;
        StatusText = message;
        EventBus.Shared.PublishError(new ErrorEvent("ScreenCapture", message));
    }

    private static void PushScreenContext(string context)
    {
        WinUIScreenContextBridge.SharedContext = context;
        ConversationContextManager.Shared.SetScreenContext(string.IsNullOrWhiteSpace(context) ? null : context);
    }

    /// <summary>
    /// Closes the panel. History stays for the meeting, and <paramref name="announce"/> shows the
    /// shortcut that brings it back, because a closed panel gives no sign that anything is still there.
    /// </summary>
    public void DismissCodePanel(bool announce = false)
    {
        CancelWork();
        IsTypingMode = false;
        IsCodePanelVisible = false;
        ErrorMessage = string.Empty;
        StatusText = string.Empty;
        if (announce && _records.Count > 0) ClosedWithReadingKept?.Invoke();
    }

    /// <summary>Brings the last reading back without capturing again. Free: nothing is read twice.</summary>
    public void ReopenLast()
    {
        if (_records.Count == 0) return;
        NotifyRecord();
        IsCodePanelVisible = true;
    }

    /// <summary>The shortcut: reopen when closed, close when open.</summary>
    public void ToggleLastReading()
    {
        if (IsCodePanelVisible) DismissCodePanel(announce: true);
        else ReopenLast();
    }

    /// <summary>Runs the examples again on the solution on screen (E).</summary>
    public async Task RerunExamplesAsync()
    {
        if (CurrentRecord is not { Solution: { } solution } record || string.IsNullOrEmpty(solution.Code) || IsRunningExamples || IsBusy) return;
        await RunExamplesAsync(record, solution, CancellationToken.None, force: true);
    }

    private void HandleSessionEvent(SessionEvent evt)
    {
        _isMeetingActive = CaptureLifecyclePolicy.IsMeetingActive(_isMeetingActive, evt.Type);
        OnPropertyChanged(nameof(IsMeetingActive));
        if (evt.Type is not (Models.SessionEventType.Stopped or Models.SessionEventType.Cleared)) return;
        // Captures hold screen content, so they end with the meeting.
        DismissCodePanel();
        _records.Clear();
        _currentIndex = 0;
        _lastSource = null;
        _area.Clear();
        NotifyRecord();
        OnPropertyChanged(nameof(CanRecapture));
        PushScreenContext(string.Empty);
        CodeAnalysisService.Shared.ClearAnalysisCache();
    }

    private void NotifyBusy()
    {
        OnPropertyChanged(nameof(IsBusy));
        OnPropertyChanged(nameof(IsBusyOnCurrent));
        OnPropertyChanged(nameof(FollowUpLabels));
    }

    private void HandleAccessChanged(object? sender, PropertyChangedEventArgs e) => OnPropertyChanged(nameof(IsAvailableForUser));

    // ── INotifyPropertyChanged ────────────────────────────────
    public event PropertyChangedEventHandler? PropertyChanged;

    private void OnPropertyChanged([CallerMemberName] string? name = null)
    {
        if (_dispatcherQueue.HasThreadAccess)
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
        else
            _dispatcherQueue.TryEnqueue(DispatcherQueuePriority.Normal,
                () => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name)));
    }

    private bool SetField<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return false;
        field = value;
        OnPropertyChanged(name);
        return true;
    }

    public void Dispose()
    {
        EventBus.Shared.OnSessionEvent -= HandleSessionEvent;
        SupabaseService.Shared.PropertyChanged -= HandleAccessChanged;
        SubscriptionService.Shared.PropertyChanged -= HandleAccessChanged;
        _pipelineCts?.Cancel();
        _pipelineCts?.Dispose();
        _followUpCts?.Cancel();
        _followUpCts?.Dispose();
    }
}

/// <summary>
/// Lightweight static bridge so the screen context string can be injected
/// into the AI system prompt by WinUIResponseManager without circular references.
/// </summary>
public static class WinUIScreenContextBridge
{
    public static string SharedContext { get; set; } = string.Empty;
}

/// <summary>
/// Static bridge for pinned transcript turns so WinUIResponseManager
/// can inject them into prompts without circular ViewModel references.
/// Port of macOS ConversationContextManager.pinnedTurnIDs.
/// </summary>
public static class WinUIPinnedTurnsBridge
{
    private static readonly object Lock = new();
    private static readonly List<(string Speaker, string Text)> PinnedTurns = [];

    /// <summary>Set the current list of pinned turns from the ViewModel.</summary>
    public static void Update(IEnumerable<(string Speaker, string Text)> turns)
    {
        lock (Lock)
        {
            PinnedTurns.Clear();
            PinnedTurns.AddRange(turns);
        }
    }

    /// <summary>Get the pinned turns section for prompt injection.</summary>
    public static string BuildPinnedSection()
    {
        lock (Lock)
        {
            if (PinnedTurns.Count == 0) return string.Empty;

            var lines = PinnedTurns
                .Select(t => $"[{t.Speaker}] {t.Text}");
            return "\nPINNED KEY MOMENTS (reference these when relevant):\n" +
                   string.Join("\n", lines) + "\n";
        }
    }

    /// <summary>Clear all pinned turns.</summary>
    public static void Clear()
    {
        lock (Lock) { PinnedTurns.Clear(); }
    }
}
