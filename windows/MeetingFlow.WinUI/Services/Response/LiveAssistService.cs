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

    private LiveAssistService()
    {
        EventBus.Shared.OnResponseComplete += HandleResponseComplete;
        EventBus.Shared.OnTranscriptionComplete += HandleTranscriptionComplete;
        EventBus.Shared.OnPartialTranscription += HandlePartialTranscription;
        EventBus.Shared.OnSessionEvent += HandleSessionEvent;
        AppPreferences.Shared.PropertyChanged += HandlePreferencesChanged;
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

    public bool HasContent => HasUnseenAnswer || GlanceBullets.Count > 0 ||
        LiveFacts.Count > 0 || ChecklistItems.Count > 0 || !string.IsNullOrWhiteSpace(RecoveryLabel);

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

    public void Reset()
    {
        HasUnseenAnswer = false;
        GlanceBullets = Array.Empty<string>();
        LiveFacts = Array.Empty<LiveFactItem>();
        ChecklistItems = Array.Empty<GuidanceChecklistItem>();
        RecoveryLabel = string.Empty;
        _candidateDraft = string.Empty;
    }

    private void HandleResponseComplete(ResponseCompleteEvent evt)
    {
        var text = evt.FullText?.Trim() ?? string.Empty;
        GlanceBullets = text.Length == 0
            ? Array.Empty<string>()
            : uniffi.meeting_flow_core.MeetingFlowCoreMethods.GlanceBullets(text, MaxGlanceBullets);

        // The collapsed overlay is the Windows equivalent of macOS's hidden
        // transcript state. Opening/expanding it is what marks the answer seen.
        HasUnseenAnswer = text.Length > 0 && !AppPreferences.Shared.OverlayExpanded;
        if (HasUnseenAnswer && AppPreferences.Shared.AnswerReadyChime)
            PlayAnswerReadyChime();

        RebuildLiveFactsAndGuidance();
    }

    private void HandleTranscriptionComplete(TranscriptionEvent _)
    {
        RebuildLiveFactsAndGuidance();
    }

    private void HandlePartialTranscription(PartialTranscriptionEvent evt)
    {
        _candidateDraft = evt.Speaker == SpeakerLabel.Candidate ? evt.Text : string.Empty;
        RebuildLiveFactsAndGuidance();
    }

    private void HandleSessionEvent(SessionEvent evt)
    {
        if (evt.Type is SessionEventType.Stopped or SessionEventType.Cleared)
            Reset();
    }

    private void HandlePreferencesChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName is nameof(AppPreferences.GlanceMode) or nameof(AppPreferences.AnswerReadyChime))
            OnPropertyChanged(e.PropertyName == nameof(AppPreferences.GlanceMode)
                ? nameof(IsGlanceMode)
                : nameof(HasUnseenAnswer));
    }

    private void RebuildLiveFactsAndGuidance()
    {
        var history = ConversationContextManager.Shared.History;
        var recentText = history
            .Where(turn => !string.Equals(turn.Speaker, "ai", StringComparison.OrdinalIgnoreCase))
            .TakeLast(FactsWindowTurns)
            .Select(turn => turn.Text)
            .Append(_candidateDraft)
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
        _answerReadyPlayer.Dispose();
    }
}

public sealed record LiveFactItem(string Kind, string Text);
public sealed record GuidanceChecklistItem(string Id, string Text, bool IsCovered);
