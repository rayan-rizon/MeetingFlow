using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.ViewModels;

/// <summary>
/// Orchestrates the unified screen capture → analyze → solve pipeline.
/// WinUI 3 equivalent of ScreenCaptureViewModel.swift (macOS).
///
/// Lifecycle:
///   1. TriggerCaptureAsync() — user presses Ctrl+Alt+S or clicks capture button.
///   2. Screen is captured and analyzed for code / context.
///   3. If code is detected, a solution is generated automatically.
///   4. Results are surfaced via bindable properties.
///   5. ScreenContext is pushed to WindowsResponseManager system prompt context.
/// </summary>
public sealed class ScreenCaptureViewModel : INotifyPropertyChanged, IDisposable
{
    // ── Singleton ─────────────────────────────────────────────
    public static readonly ScreenCaptureViewModel Shared = new();

    private readonly DispatcherQueue _dispatcherQueue;

    private ScreenCaptureViewModel()
    {
        _dispatcherQueue = DispatcherQueue.GetForCurrentThread();
        RefreshTargets();
        EventBus.Shared.OnSessionEvent += HandleSessionEvent;
        SupabaseService.Shared.PropertyChanged += HandleAccessChanged;
        SubscriptionService.Shared.PropertyChanged += HandleAccessChanged;
    }

    // ── State ─────────────────────────────────────────────────
    private bool _isCapturing;
    private bool _isAnalyzing;
    private bool _isSolvingCode;
    private bool _hasScreenContext;
    private bool _hasCodeResult;
    private bool _isCodePanelVisible;
    private string _statusText = string.Empty;
    private string _screenContext = string.Empty;
    private Services.CodeAnalysisResult? _analysisResult;
    private Services.CodeSolution? _codeSolution;
    private IReadOnlyList<Services.ScreenCaptureService.CaptureTarget> _availableTargets =
        Array.Empty<Services.ScreenCaptureService.CaptureTarget>();
    private Services.ScreenCaptureService.CaptureTarget? _selectedTarget;
    private CancellationTokenSource? _cts;
    private bool _isMeetingActive;
    private Models.ReportCapture? _latestReportCapture;
    private long _latestCaptureGeneration;
    private string? _captureThumbnailBase64;
    public string? CaptureThumbnailBase64
    {
        get => _captureThumbnailBase64;
        private set => SetField(ref _captureThumbnailBase64, value);
    }
    public event Action? TargetSelectionRequested;

    // ── Bindable Properties ───────────────────────────────────

    public bool IsCapturing
    {
        get => _isCapturing;
        private set => SetField(ref _isCapturing, value);
    }

    public bool IsAnalyzing
    {
        get => _isAnalyzing;
        private set => SetField(ref _isAnalyzing, value);
    }

    public bool IsSolvingCode
    {
        get => _isSolvingCode;
        private set => SetField(ref _isSolvingCode, value);
    }

    public bool IsBusy => IsCapturing || IsAnalyzing || IsSolvingCode;

    public bool HasScreenContext
    {
        get => _hasScreenContext;
        private set => SetField(ref _hasScreenContext, value);
    }

    public bool HasCodeResult
    {
        get => _hasCodeResult;
        private set => SetField(ref _hasCodeResult, value);
    }

    public bool IsCodePanelVisible
    {
        get => _isCodePanelVisible;
        set => SetField(ref _isCodePanelVisible, value);
    }

    public string StatusText
    {
        get => _statusText;
        private set => SetField(ref _statusText, value);
    }
    private string _errorMessage = string.Empty;
    public string ErrorMessage { get => _errorMessage; private set => SetField(ref _errorMessage, value); }

    public string ScreenContext
    {
        get => _screenContext;
        private set => SetField(ref _screenContext, value);
    }

    public Services.CodeAnalysisResult? AnalysisResult
    {
        get => _analysisResult;
        private set => SetField(ref _analysisResult, value);
    }

    public Services.CodeSolution? CodeSolution
    {
        get => _codeSolution;
        private set => SetField(ref _codeSolution, value);
    }

    public IReadOnlyList<Services.ScreenCaptureService.CaptureTarget> AvailableTargets
    {
        get => _availableTargets;
        private set { if (SetField(ref _availableTargets, value)) OnPropertyChanged(nameof(NoTargetsAvailable)); }
    }
    public bool NoTargetsAvailable => AvailableTargets.Count == 0;

    public Services.ScreenCaptureService.CaptureTarget? SelectedTarget
    {
        get => _selectedTarget;
        set { if (SetField(ref _selectedTarget, value)) NotifyCaptureAvailability(); }
    }

    // ── Derived ────────────────────────────────────────────────

    public bool IsAvailableForUser =>
        Services.SupabaseService.Shared.IsAuthenticated &&
        Services.SubscriptionService.Shared.CanUseVision &&
        Services.SubscriptionService.Shared.CanStartBillableRequest;

    public bool IsMeetingActive => _isMeetingActive;
    public bool CanCaptureSelectedTarget => _isMeetingActive && SelectedTarget is not null && !IsBusy && IsAvailableForUser;
    public string CaptureAvailabilityText => !_isMeetingActive ? "Start a meeting before analyzing a window."
        : !IsAvailableForUser ? "AI access or credits are unavailable. Refresh your subscription or sign in again."
        : SelectedTarget is null ? "Choose the window to analyze."
        : IsBusy ? StatusText : "Only the selected window is captured.";

    public void RefreshTargets()
    {
        try
        {
            var targets = Services.ScreenCaptureService.Shared.GetAvailableTargets();
            var selectedId = SelectedTarget?.Id;
            AvailableTargets = targets;
            SelectedTarget = targets.FirstOrDefault(target => target.Id == selectedId);
        }
        catch (Exception ex)
        {
            Services.AppLogger.Core.Error("Could not enumerate screen capture targets", ex);
            AvailableTargets = Array.Empty<Services.ScreenCaptureService.CaptureTarget>();
            SelectedTarget = null;
        }
    }

    // ── Trigger ───────────────────────────────────────────────

    /// <summary>
    /// Manually triggered capture. Safe to call from any thread.
    /// </summary>
    public Task TriggerCaptureAsync()
    {
        if (_dispatcherQueue.HasThreadAccess) return TriggerCaptureOnUIAsync();

        var completion = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        if (!_dispatcherQueue.TryEnqueue(async () =>
        {
            try
            {
                await TriggerCaptureOnUIAsync();
                completion.SetResult();
            }
            catch (Exception ex)
            {
                completion.SetException(ex);
            }
        }))
            completion.SetException(new InvalidOperationException("The capture dispatcher is unavailable."));
        return completion.Task;
    }

    private async Task TriggerCaptureOnUIAsync()
    {
        if (IsBusy) return;
        ErrorMessage = string.Empty;
        if (!_isMeetingActive)
        {
            StatusText = "Start a meeting before capturing a window.";
            return;
        }
        RefreshTargets();
        if (SelectedTarget is null)
        {
            StatusText = "Choose the window you want Meeting Flow to analyze.";
            TargetSelectionRequested?.Invoke();
            return;
        }

        if (!IsAvailableForUser)
        {
            StatusText = !Services.SubscriptionService.Shared.CanUseVision
                ? "Screen capture is not included in this plan."
                : "AI usage limit reached. Please upgrade your plan.";

            EventBus.Shared.PublishError(new Services.ErrorEvent("ScreenCapture", StatusText));
            return;
        }

        if (!Services.SubscriptionService.Shared.TryBeginScreenCapture())
        {
            StatusText = "Screen capture is cooling down or its hourly limit was reached. Try again later.";
            EventBus.Shared.PublishError(new Services.ErrorEvent("ScreenCapture", StatusText));
            return;
        }

        // Cancel any in-flight work
        _cts?.Cancel();
        _cts?.Dispose();
        _cts = new CancellationTokenSource();
        var ct = _cts.Token;
        var captureGeneration = SessionCaptureStore.Shared.Generation;
        var captureId = Guid.NewGuid();
        var capturedAt = DateTime.UtcNow;

        try
        {
            // ── Phase 1: Capture ──────────────────────────────
            AnalysisResult = null;
            CodeSolution = null;
            CaptureThumbnailBase64 = null;
            _latestReportCapture = null;
            HasScreenContext = false;
            HasCodeResult = false;
            ScreenContext = string.Empty;
            PushScreenContextToResponseManager(string.Empty);
            IsCapturing = true;
            IsCodePanelVisible = true;
            NotifyBusy();
            StatusText = "Capturing screen…";

            var capture = await Services.ScreenCaptureService.Shared.CaptureScreenPayloadAsync(SelectedTarget);
            ct.ThrowIfCancellationRequested();

            if (capture is null || string.IsNullOrEmpty(capture.Base64Jpeg))
            {
                StatusText = "Screen capture failed.";
                return;
            }

            var imageBase64 = capture.Base64Jpeg;
            CaptureThumbnailBase64 = imageBase64;
            IsCapturing = false;

            // ── Phase 2: Analyze ──────────────────────────────
            IsAnalyzing = true;
            NotifyBusy();
            StatusText = "Analyzing screen content…";

            // An unchanged window re-captured within the freshness window is read
            // from the session cache instead of paying for a second vision request.
            var analysis = await Services.CodeAnalysisService.Shared.AnalyzeScreenshotAsync(imageBase64, capture.Signature, ct);
            ct.ThrowIfCancellationRequested();

            AnalysisResult = analysis;
            CodeSolution = null;
            IsCodePanelVisible = true;
            ScreenContext = analysis.ScreenContext;
            HasScreenContext = !string.IsNullOrWhiteSpace(analysis.ScreenContext);
            HasCodeResult = analysis.ContainsCode;
            var reportCapture = new Models.ReportCapture(captureId, capturedAt, analysis.ScreenContext,
                analysis.ProblemType.ToString(), analysis.Language, analysis.ProblemStatement, analysis.ContainsCode);
            _latestReportCapture = reportCapture;
            _latestCaptureGeneration = captureGeneration;
            SessionCaptureStore.Shared.Record(captureGeneration, reportCapture);

            // The capture is already paid for and the balance is display-only here,
            // so refresh it without making the panel wait (macOS does the same).
            _ = RefreshCreditsAfterCaptureAsync();

            // Push context so the AI response system prompt is aware of the screen content
            PushScreenContextToResponseManager(analysis.ScreenContext);

            EventBus.Shared.PublishScreenContextUpdated(analysis.ScreenContext);
            EventBus.Shared.PublishCodeAnalysisComplete(analysis.ContainsCode);

            IsAnalyzing = false;

            // ── Phase 3: Solve (only if code found) ──────────
            if (!analysis.WarrantsSolutionCall || !analysis.ContainsCode ||
                string.IsNullOrWhiteSpace(analysis.ProblemStatement))
            {
                StatusText = string.IsNullOrWhiteSpace(analysis.Headline)
                    ? "Screen analyzed."
                    : analysis.Headline;
                return;
            }

            IsSolvingCode = true;
            NotifyBusy();
            StatusText = $"Generating {analysis.Language} solution…";

            var solution = await Services.CodeAnalysisService.Shared.GenerateSolutionAsync(analysis, ct);
            ct.ThrowIfCancellationRequested();

            CodeSolution = solution;
            if (solution is not null)
                SessionCaptureStore.Shared.Record(captureGeneration, reportCapture with
                { SolutionApproach = solution.Approach, SolutionCode = solution.Code });
            IsCodePanelVisible = AnalysisResult is not null || solution is not null;
            StatusText = solution is not null ? "Solution ready." : "Could not generate solution.";
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            StatusText = "Capture cancelled.";
        }
        catch (Exception ex)
        {
            // A client timeout also surfaces as an OperationCanceledException; it is
            // a failed read, not a cancellation, and gets the same plain wording.
            Services.AppLogger.AI.Error($"ScreenCaptureViewModel: {ex.Message}");
            var message = Services.ErrorPresentation.Message(ex, "Could not read that window.");
            StatusText = $"Error: {message}";
            ErrorMessage = message;
            EventBus.Shared.PublishError(new Services.ErrorEvent("ScreenCapture", message, ex));
        }
        finally
        {
            IsCapturing = false;
            IsAnalyzing = false;
            IsSolvingCode = false;
            NotifyBusy();
        }
    }

    private static async Task RefreshCreditsAfterCaptureAsync()
    {
        try { await SubscriptionService.Shared.RefreshAsync(); }
        catch (Exception ex) { Services.AppLogger.AI.Warning($"Credit refresh after capture failed: {ex.Message}"); }
    }

    public async Task RegenerateSolutionAsync()
    {
        // Invoked by the native panel on the UI thread. Reuse the analyzed
        // problem rather than capturing/billing for a second vision request.
        if (!_isMeetingActive || IsBusy || !IsAvailableForUser ||
            AnalysisResult is not { WarrantsSolutionCall: true, ContainsCode: true } analysis ||
            string.IsNullOrWhiteSpace(analysis.ProblemStatement)) return;
        if (!SubscriptionService.Shared.TryBeginRegeneration())
        {
            EventBus.Shared.PublishError(new ErrorEvent("ScreenCapture",
                "Solution regeneration is cooling down. Try again shortly."));
            return;
        }
        _cts?.Cancel();
        _cts?.Dispose();
        _cts = new CancellationTokenSource();
        var ct = _cts.Token;
        var reportCapture = _latestReportCapture;
        var generation = _latestCaptureGeneration;
        ErrorMessage = string.Empty;
        CodeSolution = null;
        IsSolvingCode = true;
        StatusText = $"Generating {analysis.Language} solution…";
        NotifyBusy();
        try
        {
            var solution = await CodeAnalysisService.Shared.GenerateSolutionAsync(analysis, ct);
            ct.ThrowIfCancellationRequested();
            CodeSolution = solution;
            if (solution is not null && reportCapture is not null)
                SessionCaptureStore.Shared.Record(generation, reportCapture with
                { SolutionApproach = solution.Approach, SolutionCode = solution.Code });
            StatusText = solution is null ? "Could not generate solution." : "Solution ready.";
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
        catch (Exception ex)
        {
            var message = ErrorPresentation.Message(ex, "Could not generate a solution.");
            ErrorMessage = message;
            EventBus.Shared.PublishError(new ErrorEvent("ScreenCapture", message, ex));
        }
        finally
        {
            IsSolvingCode = false;
            NotifyBusy();
        }
    }

    /// <summary>
    /// Closes the code panel and clears code results.
    /// </summary>
    public void DismissCodePanel()
    {
        _cts?.Cancel();
        IsCodePanelVisible = false;
        CaptureThumbnailBase64 = null;
        _latestReportCapture = null;
        CodeSolution = null;
        AnalysisResult = null;
        HasCodeResult = false;
        HasScreenContext = false;
        ScreenContext = string.Empty;
        PushScreenContextToResponseManager(string.Empty);
        // Dismissing the panel keeps the reading cache: re-capturing the same
        // window should not be billed again. It ends with the meeting.
        StatusText = string.Empty;
    }

    // ── Private Helpers ───────────────────────────────────────

    private void HandleSessionEvent(SessionEvent evt)
    {
        _isMeetingActive = CaptureLifecyclePolicy.IsMeetingActive(_isMeetingActive, evt.Type);
        NotifyCaptureAvailability();
        if (evt.Type is Models.SessionEventType.Stopped or Models.SessionEventType.Cleared)
        {
            _cts?.Cancel();
            DismissCodePanel();
            SelectedTarget = null;
            ScreenContext = string.Empty;
            HasScreenContext = false;
            PushScreenContextToResponseManager(string.Empty);
            ConversationContextManager.Shared.SetScreenContext(null);
            // Readings of the user's screen end with the meeting, not the panel.
            Services.CodeAnalysisService.Shared.ClearAnalysisCache();
        }
    }

    private static void PushScreenContextToResponseManager(string context)
    {
        // ConversationContextManager equivalent: inject into the next system prompt
        // Uses the same approach as the macOS ConversationContextManager.screenContext
        WinUIScreenContextBridge.SharedContext = context;
    }

    private void NotifyBusy()
    {
        OnPropertyChanged(nameof(IsBusy));
        NotifyCaptureAvailability();
    }

    private void NotifyCaptureAvailability()
    {
        OnPropertyChanged(nameof(IsAvailableForUser));
        OnPropertyChanged(nameof(IsMeetingActive));
        OnPropertyChanged(nameof(CanCaptureSelectedTarget));
        OnPropertyChanged(nameof(CaptureAvailabilityText));
    }

    private void HandleAccessChanged(object? sender, PropertyChangedEventArgs e) => NotifyCaptureAvailability();

    /// <summary>
    /// Ensures the given action runs on the UI thread via DispatcherQueue.
    /// Use this when property updates originate from background threads.
    /// </summary>
    private void DispatchToUI(Action action)
    {
        if (_dispatcherQueue.HasThreadAccess)
        {
            action();
        }
        else
        {
            _dispatcherQueue.TryEnqueue(DispatcherQueuePriority.Normal,
                () => action());
        }
    }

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
        if (Equals(field, value)) return false;
        field = value;
        OnPropertyChanged(name);
        return true;
    }

    public void Dispose()
    {
        EventBus.Shared.OnSessionEvent -= HandleSessionEvent;
        SupabaseService.Shared.PropertyChanged -= HandleAccessChanged;
        SubscriptionService.Shared.PropertyChanged -= HandleAccessChanged;
        _cts?.Cancel();
        _cts?.Dispose();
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
