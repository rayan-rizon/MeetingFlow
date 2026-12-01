using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Linq;
using System.Runtime.CompilerServices;
using MeetingFlow.WinUI.Models;
using Windows.Media.Core;
using Windows.Media.Playback;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Deterministic in-meeting assistance shared with the macOS live-assist flow:
/// answer-ready state, glance bullets, live facts, and question checklist.
/// It consumes existing transcript/response events and never makes an AI call.
/// </summary>
public sealed class LiveAssistService : INotifyPropertyChanged, IDisposable
{
    public static readonly LiveAssistService Shared = new();

    private const uint MaxGlanceBullets = 5;
    private const uint MaxLiveFacts = 6;
    private const int FactsWindowTurns = 6;
    private readonly MediaPlayer _answerReadyPlayer = new();
    private string _candidateDraft = string.Empty;
    private DateTime _lastChimeAtUtc = DateTime.MinValue;
    private bool _hasUnseenAnswer;
    private IReadOnlyList<string> _glanceBullets = Array.Empty<string>();
    private IReadOnlyList<LiveFactItem> _liveFacts = Array.Empty<LiveFactItem>();
    private IReadOnlyList<GuidanceChecklistItem> _checklistItems = Array.Empty<GuidanceChecklistItem>();
    private string _recoveryLabel = string.Empty;
    private string _coverageLabel = string.Empty;
    private IReadOnlyList<GuidanceChecklistItem> _coverageItems = Array.Empty<GuidanceChecklistItem>();
    private string _clarificationLabel = string.Empty;
    private string _clarificationPrompt = string.Empty;
    private string _deliveryPrompt = string.Empty;

    private LiveAssistService()
    {
        try { _answerReadyPlayer.CommandManager.IsEnabled = false; } catch { /* headless / test hosts */ }
        EventBus.Shared.OnResponseComplete += HandleResponseComplete;
        EventBus.Shared.OnTranscriptionComplete += HandleTranscriptionComplete;
        EventBus.Shared.OnPartialTranscription += HandlePartialTranscription;
        EventBus.Shared.OnSessionEvent += HandleSessionEvent;
        AppPreferences.Shared.PropertyChanged += HandlePreferencesChanged;
        ConversationContextManager.Shared.HistoryChanged += RebuildLiveFactsAndGuidance;
        MicrophoneMuteMonitor.Shared.MuteChanged += HandleMuteChanged;
    }

    public event PropertyChangedEventHandler? PropertyChanged;

    public bool HasUnseenAnswer
    {
        get => _hasUnseenAnswer;
        private set => SetField(ref _hasUnseenAnswer, value);
    }

    public IReadOnlyList<string> GlanceBullets
    {
        get => _glanceBullets;
        private set => SetField(ref _glanceBullets, value);
    }

    public bool ShowGlanceBullets => OverlayLayoutPolicy.ShowGlance(
        IsGlanceMode, MicrophoneMuteMonitor.Shared.IsMuted, GlanceBullets.Count, false);

    private void HandleMuteChanged(bool _) => OnPropertyChanged(nameof(ShowGlanceBullets));

    public IReadOnlyList<LiveFactItem> LiveFacts
    {
        get => _liveFacts;
        private set => SetField(ref _liveFacts, value);
    }

    public IReadOnlyList<GuidanceChecklistItem> ChecklistItems
    {
        get => _checklistItems;
        private set => SetField(ref _checklistItems, value);
    }

    public string RecoveryLabel
    {
        get => _recoveryLabel;
        private set => SetField(ref _recoveryLabel, value);
    }

    public string CoverageLabel { get => _coverageLabel; private set => SetField(ref _coverageLabel, value); }
    public IReadOnlyList<GuidanceChecklistItem> CoverageItems
    {
        get => _coverageItems;
        private set
        {
            if (!SetField(ref _coverageItems, value)) return;
            OnPropertyChanged(nameof(CoverageMissingSummary));
        }
    }

    /// Names what is still missing ("3/4" alone left the reader to find the gap).
    public string CoverageMissingSummary
    {
        get
        {
            var missing = CoverageItems.Where(item => !item.IsCovered).Select(item => item.Text).ToArray();
            return missing.Length == 0 || missing.Length == CoverageItems.Count
                ? string.Empty
                : "Still to cover: " + string.Join(", ", missing);
        }
    }
    public string CoverageProgress => $"{CoverageItems.Count(item => item.IsCovered)}/{CoverageItems.Count}";
    public string ChecklistProgress => $"{ChecklistItems.Count(item => item.IsCovered)}/{ChecklistItems.Count}";
    public string ClarificationLabel { get => _clarificationLabel; private set => SetField(ref _clarificationLabel, value); }
    public string ClarificationPrompt { get => _clarificationPrompt; private set => SetField(ref _clarificationPrompt, value); }
    public string DeliveryPrompt { get => _deliveryPrompt; private set => SetField(ref _deliveryPrompt, value); }

    public bool HasContent => HasUnseenAnswer || (IsGlanceMode && GlanceBullets.Count > 0) ||
        LiveFacts.Count > 0 || ChecklistItems.Count > 0 || CoverageItems.Count > 0 ||
        !string.IsNullOrWhiteSpace(RecoveryLabel) || !string.IsNullOrWhiteSpace(ClarificationPrompt) ||
        !string.IsNullOrWhiteSpace(DeliveryPrompt);

    public bool IsGlanceMode
    {
        get => AppPreferences.Shared.GlanceMode;
        set
        {
            if (AppPreferences.Shared.GlanceMode == value) return;
            AppPreferences.Shared.GlanceMode = value;
            OnPropertyChanged();
        }
    }

    public void MarkAnswerSeen() => HasUnseenAnswer = false;

    /// <summary>Layout preview only: the STAR coverage line of a behavioural answer, nothing covered yet (macOS 0/3).</summary>
    internal void LoadPreviewCoverage()
    {
        if (!RuntimeLaunchOptions.ReviewUI) return;
        CoverageLabel = "Covers";
        CoverageItems = new[]
        {
            new GuidanceChecklistItem("context", "Context", false),
            new GuidanceChecklistItem("action", "Action", false),
            new GuidanceChecklistItem("result", "Result", false),
        };
    }

    public void Reset()
    {
        HasUnseenAnswer = false;
        GlanceBullets = Array.Empty<string>();
        LiveFacts = Array.Empty<LiveFactItem>();
        ChecklistItems = Array.Empty<GuidanceChecklistItem>();
        RecoveryLabel = string.Empty;
        _candidateDraft = string.Empty;
        ResetCoaching();
    }

    private void HandleResponseComplete(ResponseCompleteEvent evt)
    {
        var text = evt.FullText?.Trim() ?? string.Empty;
        UpdateDisplayedResponse(text);

        // The collapsed overlay is the Windows equivalent of macOS's hidden
        // transcript state. Opening/expanding it is what marks the answer seen.
        HasUnseenAnswer = text.Length > 0 && !AppPreferences.Shared.OverlayExpanded;
        if (HasUnseenAnswer && AppPreferences.Shared.AnswerReadyChime)
            PlayAnswerReadyChime();

        RebuildLiveFactsAndGuidance();
    }

    public void UpdateDisplayedResponse(string text)
    {
        GlanceBullets = string.IsNullOrWhiteSpace(text)
            ? Array.Empty<string>()
            : uniffi.meeting_flow_core.MeetingFlowCoreMethods.GlanceBullets(text.Trim(), MaxGlanceBullets);
    }

    private void HandleTranscriptionComplete(TranscriptionEvent evt)
    {
        if (evt.Speaker == SpeakerLabel.Candidate) _candidateDraft = string.Empty;
        // HistoryChanged drives rebuilding after the session orchestrator has
        // committed this event. EventBus subscriber order is not data authority.
    }

    private void HandlePartialTranscription(PartialTranscriptionEvent evt)
    {
        // The interviewer lane must never erase an in-progress candidate draft.
        if (evt.Speaker != SpeakerLabel.Candidate) return;
        _candidateDraft = evt.Text;
        RebuildLiveFactsAndGuidance();
    }

    private void HandleSessionEvent(SessionEvent evt)
    {
        if (evt.Type is SessionEventType.Stopped or SessionEventType.Cleared)
            Reset();
    }

    private void HandlePreferencesChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(AppPreferences.OverlayExpanded) && AppPreferences.Shared.OverlayExpanded)
            MarkAnswerSeen();
        if (e.PropertyName is nameof(AppPreferences.GlanceMode) or nameof(AppPreferences.AnswerReadyChime))
        {
            OnPropertyChanged(e.PropertyName == nameof(AppPreferences.GlanceMode)
                ? nameof(IsGlanceMode)
                : nameof(HasUnseenAnswer));
            OnPropertyChanged(nameof(HasContent));
            OnPropertyChanged(nameof(ShowGlanceBullets));
        }
    }

    private void RebuildLiveFactsAndGuidance()
    {
        var history = ConversationContextManager.Shared.History;
        if (history.Count == 0)
        {
            Reset();
            return;
        }
        var recentText = history
            .TakeLast(FactsWindowTurns)
            .Where(turn => !string.Equals(turn.Speaker, "ai", StringComparison.OrdinalIgnoreCase))
            .Select(turn => turn.Text)
            .Where(text => !string.IsNullOrWhiteSpace(text))
            .ToList();

        var joined = string.Join(" ", recentText);
        LiveFacts = uniffi.meeting_flow_core.MeetingFlowCoreMethods
            .ExtractLiveFacts(joined, MaxLiveFacts)
            .Select(fact => new LiveFactItem(fact.kind.ToString(), fact.text))
            .ToArray();

        RebuildGuidance(history);
    }

    private void RebuildGuidance(IReadOnlyList<ConversationTurn> history)
    {
        var questionIndex = -1;
        for (var index = history.Count - 1; index >= 0; index--)
        {
            if (string.Equals(history[index].Speaker, "interviewer", StringComparison.OrdinalIgnoreCase))
            {
                questionIndex = index;
                break;
            }
        }
        if (questionIndex < 0 || questionIndex >= history.Count)
        {
            ChecklistItems = Array.Empty<GuidanceChecklistItem>();
            RecoveryLabel = string.Empty;
            ResetCoaching();
            return;
        }

        var question = history[questionIndex].Text;
        var checklist = uniffi.meeting_flow_core.MeetingFlowCoreMethods.BuildQuestionChecklist(question);
        var candidateSpeech = string.Join(" ", history
            .Skip(questionIndex + 1)
            .Where(turn => string.Equals(turn.Speaker, "candidate", StringComparison.OrdinalIgnoreCase))
            .Select(turn => turn.Text)
            .Append(_candidateDraft)
            .Where(text => !string.IsNullOrWhiteSpace(text)));
        if (!string.IsNullOrWhiteSpace(candidateSpeech))
            checklist = uniffi.meeting_flow_core.MeetingFlowCoreMethods.UpdateQuestionChecklist(checklist, candidateSpeech);

        ChecklistItems = checklist
            .Select(item => new GuidanceChecklistItem(item.id, item.text, item.isCovered))
            .ToArray();
        OnPropertyChanged(nameof(ChecklistProgress));

        var category = CoreMappings.ParseQuestionCategory(history[questionIndex].QuestionCategory);
        if (category == uniffi.meeting_flow_core.QuestionCategory.Unknown)
            category = uniffi.meeting_flow_core.MeetingFlowCoreMethods.ClassifyQuestion(question);
        var coaching = uniffi.meeting_flow_core.MeetingFlowCoreMethods.LiveAnswerCoaching(question, category, candidateSpeech);
        CoverageLabel = coaching.coverageLabel;
        CoverageItems = coaching.coverageItems.Select(item => new GuidanceChecklistItem(item.id, item.text, item.isCovered)).ToArray();
        ClarificationLabel = coaching.clarificationLabel;
        ClarificationPrompt = coaching.clarificationPrompt;
        DeliveryPrompt = coaching.deliveryPrompt;
        OnPropertyChanged(nameof(CoverageProgress));

        var previousQuestion = history.Take(questionIndex)
            .LastOrDefault(turn => string.Equals(turn.Speaker, "interviewer", StringComparison.OrdinalIgnoreCase));
        if (previousQuestion is null)
        {
            RecoveryLabel = string.Empty;
            return;
        }

        var priorAnswer = string.Join(" ", history
            .SkipWhile(turn => turn.Id != previousQuestion.Id)
            .TakeWhile(turn => turn.Id != history[questionIndex].Id)
            .Where(turn => string.Equals(turn.Speaker, "candidate", StringComparison.OrdinalIgnoreCase))
            .Select(turn => turn.Text));
        var recovery = uniffi.meeting_flow_core.MeetingFlowCoreMethods.ClassifyFollowUpRecovery(
            previousQuestion.Text, priorAnswer, question);
        RecoveryLabel = recovery.mode.ToString() == "FreshQuestion" ? string.Empty : recovery.label;
    }

    private void ResetCoaching()
    {
        CoverageLabel = ClarificationLabel = ClarificationPrompt = DeliveryPrompt = string.Empty;
        CoverageItems = Array.Empty<GuidanceChecklistItem>();
        OnPropertyChanged(nameof(CoverageProgress));
        OnPropertyChanged(nameof(ChecklistProgress));
    }

    private void PlayAnswerReadyChime()
    {
        try
        {
            if ((DateTime.UtcNow - _lastChimeAtUtc).TotalSeconds < 4.0)
                return;
            _lastChimeAtUtc = DateTime.UtcNow;
            _answerReadyPlayer.Source = MediaSource.CreateFromUri(new Uri("ms-winsoundevent:Notification.Default"));
            _answerReadyPlayer.Play();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Answer-ready chime unavailable: {ex.Message}");
        }
    }

    private bool SetField<T>(ref T field, T value, [CallerMemberName] string? propertyName = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return false;
        field = value;
        OnPropertyChanged(propertyName);
        OnPropertyChanged(nameof(HasContent));
        if (propertyName == nameof(GlanceBullets)) OnPropertyChanged(nameof(ShowGlanceBullets));
        return true;
    }

    private void OnPropertyChanged([CallerMemberName] string? propertyName = null)
        => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName));

    public void Dispose()
    {
        EventBus.Shared.OnResponseComplete -= HandleResponseComplete;
        EventBus.Shared.OnTranscriptionComplete -= HandleTranscriptionComplete;
        EventBus.Shared.OnPartialTranscription -= HandlePartialTranscription;
        EventBus.Shared.OnSessionEvent -= HandleSessionEvent;
        AppPreferences.Shared.PropertyChanged -= HandlePreferencesChanged;
        ConversationContextManager.Shared.HistoryChanged -= RebuildLiveFactsAndGuidance;
        MicrophoneMuteMonitor.Shared.MuteChanged -= HandleMuteChanged;
        _answerReadyPlayer.Dispose();
    }
}

public sealed record LiveFactItem(string Kind, string Text)
{
    /// <summary>The Segoe Fluent glyph for the fact's kind (macOS LiveFactItem.Kind.iconName).</summary>
    public string Glyph => Kind.ToLowerInvariant() switch
    {
        "date" => "\uE787",     // Calendar
        "name" => "\uE77B",     // Contact
        "figure" => "\uE8EF",   // Calculator
        _ => "\uE8D2",          // Font: a term
    };
}
public sealed record GuidanceChecklistItem(string Id, string Text, bool IsCovered)
{
    public string Marker => IsCovered ? "✓" : "○";
    public bool IsNotCovered => !IsCovered;
    /// State reads from glyph and strength, not colour alone.
    public double MarkerOpacity => IsCovered ? 1.0 : 0.45;
    public string AccessibilityLabel => $"{Text}, {(IsCovered ? "covered" : "not covered")}";
}
