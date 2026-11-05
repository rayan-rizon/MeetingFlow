using System;
using System.Collections.Generic;
using System.Collections.Specialized;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Windows.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Windows.ApplicationModel.DataTransfer;
using Windows.UI;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.ViewModels;

/// <summary>
/// ViewModel for the WinUI 3 overlay.
/// Handles compact/expanded presentation, transcript state, streamed responses,
/// follow-ups, footer metadata, and auth-aware session controls.
/// Port of macOS OverlayView + WPF OverlayViewModel for full parity.
/// </summary>
public sealed class OverlayViewModel : INotifyPropertyChanged, IDisposable
{
    public readonly record struct SilenceGateContext(
        bool IsListening,
        bool IsSpeechActive,
        bool IsAlreadyProlonged,
        double ElapsedSilenceSeconds);

    private readonly AnswerHistory _answers = new();
    private readonly ResponseVariants _variants = new();
    private bool _alternativesLoading;
    private string? _alternativesError;
    private string _streamingBuffer = string.Empty;
    private string _candidatePartialTranscript = string.Empty;
    private string _speakerPartialTranscript = string.Empty;
    private readonly LiveTranscriptLane _candidatePresence = new();
    private readonly LiveTranscriptLane _speakerPresence = new();
    private DispatcherTimer? _presenceTimer;
    private bool _isCandidateTranscribing;
    private bool _isSpeakerTranscribing;
    private bool _isCandidateCloudTranscribing;
    private bool _isSpeakerCloudTranscribing;
    private string _questionCategory = "General";
    private double _responseConfidence = 85;
    private string _modelName = AppPreferences.Shared.SelectedModel;
    private string _latencyText = string.Empty;
    private string _tokenCountText = string.Empty;
    private string _statusText = "Ready";
    private bool _isListening;
    private bool _isMeetingTransitioning;
    private bool _isSpeechDetected;
    private bool _isGenerating;
    private bool _hasShownTranscriptPane;
    private bool _isLoadingFollowUps;
    private bool _isOnline = true;
    private bool _isExpanded = AppPreferences.Shared.OverlayExpanded;
    private bool _isBarMinimized = AppPreferences.Shared.ControlBarMinimized;
    private bool _isSettingsPopupOpen;
    private string _searchQuery = string.Empty;
    private bool _isSearching = false;
    private Guid _activeResponseId = Guid.Empty;
    private string _errorMessage = string.Empty;
    private string _warningMessage = string.Empty;
    private bool _focusMode = AppPreferences.Shared.FocusMode;
    private bool _showNewSessionConfirm;
    private bool _isShowingOnlyPinned;
    private string _streamingQuestion = string.Empty;
    private bool _showUndoToast;
    private DispatcherTimer? _undoTimer;
    private (List<TranscriptItem> items, List<ResponseHistoryItem> responses, string question)? _undoSnapshot;
    public Func<Action?>? ClearSessionWithUndo { get; set; }
    private Action? _restoreSession;
    private int _undoQuestionsAnswered;
    private string _meetingDuration = string.Empty;
    private DateTime _meetingStartTime;
    private DispatcherTimer? _thinkingTimer;
    private int _thinkingPhase;
    private DispatcherTimer? _meetingTimer;
    private DispatcherTimer? _silenceTimer;
    private DateTime _lastSpeechActivityUtc = DateTime.UtcNow;
    private bool _isProlongedSilence;
    private string _usageRemainingText = string.Empty;
    private bool _showUsageNearLimitHint;
    private bool _showUsageApproachingLimitBanner;
    private int _questionsAnswered;
    private bool _showReasoningHints;
    private bool _showCodePanel;
    private double _confidenceScore;
    private string _confidenceLabel = string.Empty;
    private string _metronomeLabel = string.Empty;
    private bool _showMetronomeDot;
    private bool _isPausedForCandidate;
    private bool _isSpeakerSpeechActive;
    private bool _isGeneratingIntent;
    private bool _isMicrophoneMuted;
    private bool _isDeviceFallingBehind;
    private bool _showMeetingReport;
    private MeetingReportModel? _currentMeetingReport;

    public OverlayViewModel()
    {
        _ledger = new TranscriptLedger(TranscriptItems);
        InitializeControlBarState();
        InitializeCommands();
        SubscribeToStateChanges();
        InitializeMomentRow();
    }

    // ── Moment row (macOS InteractionBubblesView.Moment) ─────────────────
    // One row above the composer whose offer changes with the meeting: Stop while an
    // answer is written, the refine chips while it is current, and Catch me up / Your
    // question once the other person has moved on (or before the first answer).

    private DateTime _answerShownAt = DateTime.MinValue;

    private void InitializeMomentRow()
    {
        CatchUpCommand = new WinUIRelayCommand(() => RunMeetingTask("recap"));
        YourQuestionCommand = new WinUIRelayCommand(() => RunMeetingTask("discovery"));
        StopAnswerCommand = new WinUIRelayCommand(StopAnswerFromShortcut);
        // Committed turns only: live partial words do not republish history.
        // History changes arrive from the speech pipeline's thread; bindings update on the UI thread.
        var ui = Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread();
        ConversationContextManager.Shared.HistoryChanged += () => ui?.TryEnqueue(NotifyMoment);
        PropertyChanged += (_, e) =>
        {
            if (e.PropertyName is nameof(ShowInteractionBubbles) or nameof(IsGenerating) or nameof(IsGeneratingIntent)
                or nameof(IsListening) or nameof(HasResponse) or nameof(IsOnline))
                NotifyMoment();
        };
    }

    public ICommand CatchUpCommand { get; private set; } = null!;
    public ICommand YourQuestionCommand { get; private set; } = null!;
    public ICommand StopAnswerCommand { get; private set; } = null!;

    /// <summary>The other person has said something new since this answer: the meeting moved on.</summary>
    private bool OtherPersonSpokeSinceAnswer()
    {
        var last = ConversationContextManager.Shared.History.LastOrDefault(t => t.Speaker == "interviewer");
        return last is not null && last.Timestamp > _answerShownAt;
    }

    public bool ShowMomentWriting => IsGenerating || IsGeneratingIntent;
    public bool ShowMomentAnswer => !ShowMomentWriting && ShowInteractionBubbles && !(IsListening && OtherPersonSpokeSinceAnswer());
    public bool ShowMomentListening => !ShowMomentWriting && !ShowMomentAnswer && IsListening;

    /// <summary>Someone said something since the last answer: the bar's Answer button is live
    /// (macOS ResponseManager.canAnswerLatestSpeech).</summary>
    public bool HasNewSpeechSinceAnswer => SubscriptionService.Shared.CanStartBillableRequest
        && ConversationContextManager.Shared.History.LastOrDefault(t => t.Speaker != "ai" && !string.IsNullOrWhiteSpace(t.Text)) is { } last
        && last.Timestamp > _answerShownAt;

    public bool CanRunMeetingTask => IsOnline && !IsGenerating && !IsGeneratingIntent
        && SubscriptionService.Shared.CanStartBillableRequest
        && ConversationContextManager.Shared.History.Any(t => t.Speaker != "ai" && !string.IsNullOrWhiteSpace(t.Text));

    private void RunMeetingTask(string task)
    {
        if (!CanRunMeetingTask) return;
        EventBus.Shared.PublishIntentResponseRequested(WindowsResponseManager.MeetingTaskPrefix + task, CurrentResponseText);
    }

    private void NotifyMoment()
    {
        OnPropertyChanged(nameof(ShowMomentWriting));
        OnPropertyChanged(nameof(ShowMomentAnswer));
        OnPropertyChanged(nameof(ShowMomentListening));
        OnPropertyChanged(nameof(CanRunMeetingTask));
        OnPropertyChanged(nameof(HasNewSpeechSinceAnswer));
    }

    // ── Regenerate (macOS RegenerateControl) ─────────────────────────────
    // ↻ on the answer's header: the first press writes the versions, after that each
    // press shows the next one. It replaced the "Generate alternates" footer.
    public bool ShowRegenerate => ShowGenerateAlternates || ShowMoreResponses;
    public string RegenerateToolTip => AlternativesError
        ?? (ShowMoreResponses ? "Next version (Ctrl+Alt+6)" : "Regenerate: write another version (Ctrl+Alt+6)");

    private void InitializeControlBarState()
    {
        if (_isExpanded && _isBarMinimized)
        {
            _isBarMinimized = false;
            AppPreferences.Shared.ControlBarMinimized = false;
        }
    }

    private void InitializeCommands()
    {
        ToggleListeningCommand = new WinUIRelayCommand(ToggleListening);
        TogglePauseCommand = new WinUIRelayCommand(() =>
        {
            if (!CanPauseMeeting) return;
            _isPauseTransitioning = true;
            OnPropertyChanged(nameof(CanPauseMeeting));
            EventBus.Shared.PublishMeetingPauseRequested();
        });
        ClearHistoryCommand = new WinUIRelayCommand(RequestClearHistory);
        ConfirmNewSessionCommand = new WinUIRelayCommand(ConfirmNewSession);
        CancelNewSessionCommand = new WinUIRelayCommand(() => ShowNewSessionConfirm = false);
        UndoClearCommand = new WinUIRelayCommand(UndoClear);
        NextResponseCommand = new WinUIRelayCommand(NextResponse);
        PrevResponseCommand = new WinUIRelayCommand(PrevResponse);
        GenerateAlternatesCommand = new WinUIRelayCommand(() => { if (CanGenerateAlternates) EventBus.Shared.PublishAlternativesRequested(_variants.ResponseId); });
        CycleAlternatesCommand = new WinUIRelayCommand(() => { _variants.Cycle(); NotifyResponseChanged(); OnPropertyChanged(nameof(CompletedResponseText)); });
        ToggleExpandedCommand = new WinUIRelayCommand(ToggleOverlayExpanded);
        ToggleBarMinimizedCommand = new WinUIRelayCommand(ToggleBarMinimized);
        CopyResponseCommand = new WinUIRelayCommand(CopyCurrentResponse);
        ToggleSettingsPopupCommand = new WinUIRelayCommand(() => IsSettingsPopupOpen = !IsSettingsPopupOpen);
        TogglePinCommand = new WinUIRelayCommand<TranscriptItem>(item =>
        {
            if (item is not null)
            {
                item.IsPinned = !item.IsPinned;
                if (!item.IsPinned && PinnedCount == 0)
                    IsShowingOnlyPinned = false;
                UpdateFilteredTranscripts();
                OnPropertyChanged(nameof(PinnedCount));
                OnPropertyChanged(nameof(HasPinnedItems));
            }
        });
        ToggleSearchCommand = new WinUIRelayCommand(ToggleSearch);
        ClearSearchCommand = new WinUIRelayCommand(() => { SearchQuery = string.Empty; IsSearching = false; });
        ToggleShowOnlyPinnedCommand = new WinUIRelayCommand(() => IsShowingOnlyPinned = !IsShowingOnlyPinned);
        ToggleFocusCommand = new WinUIRelayCommand(() => FocusMode = !FocusMode);
        ToggleGlanceCommand = new WinUIRelayCommand(() => LiveAssist.IsGlanceMode = !LiveAssist.IsGlanceMode);
        ToggleReasoningHintsCommand = new WinUIRelayCommand(() => ShowReasoningHints = !ShowReasoningHints);
        DismissErrorCommand = new WinUIRelayCommand(() => ErrorMessage = string.Empty);
        RetryLastResponseCommand = new WinUIRelayCommand(() =>
        {
            ErrorMessage = string.Empty;
            CanRetryLastResponse = false;
            EventBus.Shared.PublishRetryLastResponseRequested();
        });
        DismissWarningCommand = new WinUIRelayCommand(() => WarningMessage = string.Empty);
        StartReminderCommand = new WinUIRelayCommand(() => CalendarReminderCenter.Shared.StartCurrent());
        DismissReminderCommand = new WinUIRelayCommand(() => CalendarReminderCenter.Shared.Dismiss());
        RequestScreenCaptureCommand = new WinUIRelayCommand(() => EventBus.Shared.PublishScreenCaptureRequested());
        ReturnToLatestAnswerCommand = new WinUIRelayCommand(() =>
        {
            if (!_answers.JumpToNewest()) return;
            ApplyHistoryItem();
        });
        RequestIntentResponseCommand = new WinUIRelayCommand<string>(intent =>
        {
            if (!string.IsNullOrWhiteSpace(intent))
                EventBus.Shared.PublishIntentResponseRequested(intent, CurrentResponseText, _variants.ResponseId);
        });
        SendFollowUpCommand = new WinUIRelayCommand<string>(text =>
        {
            if (!string.IsNullOrWhiteSpace(text))
                EventBus.Shared.PublishFollowUpRequested(text);
        });

        InitializeControlBarCommands();
    }

    private void InitializeControlBarCommands()
    {
        // ── ControlBar commands (macOS parity) ──────────────────
        SetActiveProfileCommand = new WinUIRelayCommand<Guid>(id =>
        {
            ProfileManager.Shared.SetActiveProfile(id);
            OnPropertyChanged(nameof(ActiveProfileName));
            OnPropertyChanged(nameof(Profiles));
            RefreshProfileChoices();
        });
        OpenFullSettingsCommand = new WinUIRelayCommand(() =>
            EventBus.Shared.PublishSettingsOpenRequested());
        OpenProfileSettingsCommand = new WinUIRelayCommand(() =>
            EventBus.Shared.PublishSettingsOpenRequested("profile"));
        NewProfileCommand = new WinUIRelayCommand(() =>
            EventBus.Shared.PublishSettingsOpenRequested("profile-new"));
        ShowAuthGateCommand = new WinUIRelayCommand(() =>
            EventBus.Shared.PublishOpenAuthRequested());
    }

    private void SubscribeToStateChanges()
    {
        // Subscribe to EventBus
        EventBus.Shared.OnTranscriptionComplete += HandleTranscription;
        EventBus.Shared.OnSpeakerLabelChanged += HandleSpeakerLabel;
        EventBus.Shared.OnPartialTranscription += HandlePartialTranscription;
        ConversationContextManager.Shared.TurnContinued += HandleTurnContinued;
        ConversationContextManager.Shared.TurnDropped += HandleTurnDropped;
        ConversationContextManager.Shared.TurnTextReplaced += HandleTurnTextReplaced;
        EventBus.Shared.OnTranscriptionState += HandleTranscriptionState;
        EventBus.Shared.OnResponseStreamText += HandleResponseStreamText;
        EventBus.Shared.OnResponseComplete += HandleResponseComplete;
        EventBus.Shared.OnAlternativesUpdated += HandleAlternativesUpdated;
        EventBus.Shared.OnIntentGenerationStateChanged += HandleIntentGenerationState;
        EventBus.Shared.OnFollowUpSuggestionsUpdated += HandleFollowUpSuggestionsUpdated;
        EventBus.Shared.OnSilenceSuggestionsUpdated += HandleSilenceSuggestionsUpdated;
        EventBus.Shared.OnResponseGenerationStarted += HandleResponseStarted;
        EventBus.Shared.OnSpeechDetection += HandleSpeechDetection;
        EventBus.Shared.OnError += HandleError;
        EventBus.Shared.OnWarning += HandleWarning;
        EventBus.Shared.OnLiveTranscriptionRestored += HandleLiveTranscriptionRestored;
        EventBus.Shared.OnSessionEvent += HandleSessionEvent;
        CalendarReminderCenter.Shared.Changed += HandleReminderChanged;
        CallDetectionCenter.Shared.Changed += HandleCallChanged;
        CalendarReminderCenter.Shared.Start();
        EventBus.Shared.OnSystemAudioStateChanged += NotifyPopoverRowsChanged;
        ProfileManager.Shared.Profiles.CollectionChanged += (_, _) => RefreshProfileChoices();
        ProfileManager.Shared.PropertyChanged += (_, _) => RefreshProfileChoices();
        RefreshProfileChoices();
        EventBus.Shared.OnNetworkStatusChanged += HandleNetworkStatusChanged;
        EventBus.Shared.OnMeetingReportReady += PresentReport;
        EventBus.Shared.OnMeetingInsightsChanged += ApplyInsightsUpdate;
        EventBus.Shared.OnAudioPitchReady += HandleAudioPitch;
        TranscriptItems.CollectionChanged += HandleTranscriptItemsChanged;
        MicrophoneMuteMonitor.Shared.MuteChanged += HandleMicrophoneMuteChanged;
        PipelineLagState.Shared.Changed += HandlePipelineLagChanged;
        IsDeviceFallingBehind = PipelineLagState.Shared.IsFallingBehind;
        LiveAssist.PropertyChanged += HandleLiveAssistChanged;
        SubscriptionService.Shared.PropertyChanged += HandleRefinementCreditsChanged;

        // Re-notify dependent properties when preferences (Settings panel) change so
        // the running overlay updates LIVE — e.g. TranscriptFontSize slider, FocusMode,
        // StealthMode, TeleprompterMode, MetronomeEnabled, AutoSuggest, OverlayOpacity.
        AppPreferences.Shared.PropertyChanged += HandlePreferencesChanged;
        SupabaseService.Shared.PropertyChanged += HandleAuthStateChanged;
    }

    private void HandlePreferencesChanged(object? sender, PropertyChangedEventArgs e)
    {
        switch (e.PropertyName)
        {
            case nameof(AppPreferences.OverlayShortcutId):
            case nameof(AppPreferences.ShortcutBindingsJson):
                // A key moved: every label that names one is stale.
                OnPropertyChanged(nameof(OverlayShortcutHint));
                OnPropertyChanged(nameof(EmptyStateTip));
                OnPropertyChanged(nameof(MeetingButtonTooltip));
                OnPropertyChanged(nameof(PauseButtonTooltip));
                OnPropertyChanged(nameof(ShortcutGroups));
                OnPropertyChanged(nameof(ShortcutGroupsLeft));
                OnPropertyChanged(nameof(ShortcutGroupsRight));
                break;
            case nameof(AppPreferences.HighlightKeyLines):
                OnPropertyChanged(nameof(HighlightKeyLines));
                break;
            case nameof(AppPreferences.ReplyMode):
                OnPropertyChanged(nameof(AnswerEmptyTitle));
                OnPropertyChanged(nameof(AnswerEmptyDetail));
                break;
            case nameof(AppPreferences.TranscriptFontSize):
                OnPropertyChanged(nameof(TranscriptFontSize));
                OnPropertyChanged(nameof(AdjustedTranscriptFontSize));
                OnPropertyChanged(nameof(AdjustedAnswerFontSize));
                break;
            case nameof(AppPreferences.FocusMode):
                OnPropertyChanged(nameof(FocusMode));
                OnPropertyChanged(nameof(AdjustedTranscriptFontSize));
                OnPropertyChanged(nameof(AdjustedAnswerFontSize));
                break;
            case nameof(AppPreferences.MetronomeEnabled):
                UpdateVoiceDeliveryIndicator();
                OnPropertyChanged(e.PropertyName);
                break;
            case nameof(AppPreferences.StealthMode):
            case nameof(AppPreferences.TeleprompterMode):
            case nameof(AppPreferences.AutoSuggest):
            case nameof(AppPreferences.OverlayOpacity):
                OnPropertyChanged(e.PropertyName);
                break;
        }
    }

    private void HandleAuthStateChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (!string.IsNullOrEmpty(e.PropertyName) &&
            e.PropertyName != nameof(SupabaseService.IsAuthenticated) &&
            e.PropertyName != nameof(SupabaseService.IsLoading) &&
            e.PropertyName != nameof(SupabaseService.CurrentUser))
            return;

        OnPropertyChanged(nameof(IsAuthenticated));
        OnPropertyChanged(nameof(IsAuthLoading));
        OnPropertyChanged(nameof(ShowAuthLoading));
        OnPropertyChanged(nameof(ShowSignIn));
        OnPropertyChanged(nameof(ShowMeetingButton));
        OnPropertyChanged(nameof(CurrentUserEmail));
        OnPropertyChanged(nameof(MeetingButtonText));
        OnPropertyChanged(nameof(MeetingButtonIsListening));
    }

    public event PropertyChangedEventHandler? PropertyChanged;
    public event Action<bool>? ExpansionChanged;

    // ── Observable Collections ───────────────────────────────

    public ObservableCollection<TranscriptItem> TranscriptItems { get; } = [];
    public ObservableCollection<TranscriptItem> FilteredTranscriptItems { get; } = [];
    /// <summary>Recent answers for the phone companion, oldest first.</summary>
    public IReadOnlyList<ResponseHistoryItem> RecentAnswers =>
        _answers.Recent(15);

    public IReadOnlyList<ResponseHistoryItem> EarlierResponses =>
        _answers.Preceding(includeCurrent: IsGenerating);
    public bool HasEarlierResponses => EarlierResponses.Count > 0;
    public ObservableCollection<string> FollowUpSuggestions { get; } = [];

    // ── Search & Filter ──────────────────────────────────────

    public string SearchQuery
    {
        get => _searchQuery;
        set { if (SetField(ref _searchQuery, value)) UpdateFilteredTranscripts(); }
    }

    public bool IsSearching
    {
        get => _isSearching;
        set
        {
            if (!SetField(ref _isSearching, value)) return;
            UpdateFilteredTranscripts();
            // Search results need the full transcript column.
            OnPropertyChanged(nameof(UsesTranscriptTicker));
            NotifyOverlayStateChanged();
        }
    }

    // ── Error ────────────────────────────────────────────────

    public string ErrorMessage
    {
        get => _errorMessage;
        set { if (SetField(ref _errorMessage, value)) { OnPropertyChanged(nameof(HasError)); NotifyBannerChanged(); } }
    }
    public bool HasError => !string.IsNullOrEmpty(ErrorMessage);
    private void NotifyBannerChanged()
    {
        OnPropertyChanged(nameof(ShowBanner));
        OnPropertyChanged(nameof(ShowWarningBanner));
        OnPropertyChanged(nameof(ShowReminderBanner));
        OnPropertyChanged(nameof(ShowCallBanner));
    }

    public bool ShowBanner => !IsBarMinimized && (HasError || HasWarning || HasReminder || HasCall);
    public bool ShowWarningBanner => ShowBanner && !HasError && HasWarning;

    // ── Calendar reminder ────────────────────────────────────
    // "Your meeting starts in 4 min" with a Start button (macOS UnifiedView reminder banner). It is the
    // lowest-priority banner: an error or a warning replaces it, and it returns when they clear.

    private string _reminderMessage = string.Empty;
    public string ReminderMessage
    {
        get => _reminderMessage;
        private set { if (SetField(ref _reminderMessage, value)) { OnPropertyChanged(nameof(HasReminder)); NotifyBannerChanged(); } }
    }
    public bool HasReminder => !string.IsNullOrEmpty(ReminderMessage);
    public bool ShowReminderBanner => ShowBanner && !HasError && !HasWarning && !HasCall && HasReminder;

    // ── Call detected (macOS CallDetectedBanner) ─────────────
    // "Zoom detected · Start Meeting Flow to follow along." Under the bar, inside the
    // stealth-protected overlay. Errors and warnings outrank it; it outranks reminders.

    private string _callTitle = string.Empty;
    public string CallTitle
    {
        get => _callTitle;
        private set { if (SetField(ref _callTitle, value)) { OnPropertyChanged(nameof(HasCall)); NotifyBannerChanged(); } }
    }
    private string _callDetail = string.Empty;
    public string CallDetail { get => _callDetail; private set => SetField(ref _callDetail, value); }
    public bool HasCall => !string.IsNullOrEmpty(CallTitle);
    public bool ShowCallBanner => ShowBanner && !HasError && !HasWarning && HasCall;
    public ICommand StartCallCommand { get; } = new WinUIRelayCommand(() => CallDetectionCenter.Shared.Start());
    public ICommand DismissCallCommand { get; } = new WinUIRelayCommand(() => CallDetectionCenter.Shared.NotNow());

    private Microsoft.UI.Xaml.Media.ImageSource? _callIcon;
    /// <summary>The call app's real icon; null shows the plain tile.</summary>
    public Microsoft.UI.Xaml.Media.ImageSource? CallIcon
    {
        get => _callIcon;
        private set { if (SetField(ref _callIcon, value)) OnPropertyChanged(nameof(HasCallIcon)); }
    }
    public bool HasCallIcon => CallIcon is not null;
    public bool ShowCallTile => !HasCallIcon;

    private void HandleCallChanged() => EventBus.DispatchUI(async () =>
    {
        var call = CallDetectionCenter.Shared.Current;
        CallIcon = null;
        if (call is not null && await Task.Run(() => MeetingAppIcons.PngForAsync(call)) is { } png)
        {
            var image = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage();
            using var stream = new MemoryStream(png);
            await image.SetSourceAsync(stream.AsRandomAccessStream());
            CallIcon = image;
        }
        OnPropertyChanged(nameof(ShowCallTile));
        CallDetail = call?.surface == uniffi.meeting_flow_core.MeetingSurface.Browser
            ? "In your browser. Start Meeting Flow to follow along."
            : "Start Meeting Flow to follow along.";
        CallTitle = call is null ? string.Empty : $"{call.displayName} detected";
    });
    public ICommand StartReminderCommand { get; private set; } = null!;
    public ICommand DismissReminderCommand { get; private set; } = null!;

    private void HandleReminderChanged() => EventBus.DispatchUI(() => ReminderMessage = CalendarReminderCenter.Shared.Message);

    private bool _canRetryLastResponse;
    public bool CanRetryLastResponse
    {
        get => _canRetryLastResponse;
        set => SetField(ref _canRetryLastResponse, value);
    }

    public string WarningMessage
    {
        get => _warningMessage;
        set { if (SetField(ref _warningMessage, value)) { OnPropertyChanged(nameof(HasWarning)); NotifyBannerChanged(); } }
    }
    public bool HasWarning => !string.IsNullOrEmpty(WarningMessage);

    // ── Session Confirm ──────────────────────────────────────

    public bool ShowNewSessionConfirm
    {
        get => _showNewSessionConfirm;
        set => SetField(ref _showNewSessionConfirm, value);
    }

    // ── Pinning ──────────────────────────────────────────────

    public bool IsShowingOnlyPinned
    {
        get => _isShowingOnlyPinned;
        set { if (SetField(ref _isShowingOnlyPinned, value)) UpdateFilteredTranscripts(); }
    }

    // ── Streaming State ──────────────────────────────────────

    public string StreamingQuestion
    {
        get => _streamingQuestion;
        private set
        {
            if (SetField(ref _streamingQuestion, value))
            {
                OnPropertyChanged(nameof(ActiveQuestionLine));
                OnPropertyChanged(nameof(HasActiveQuestion));
            }
        }
    }

    /// The question the current answer is for, shown as one line above it. While an
    /// earlier answer is being re-read, the question that answer was for.
    public string ActiveQuestionLine => IsBrowsingEarlierAnswer
        ? (_answers.Current?.Question ?? string.Empty).Trim()
        : (_streamingQuestion ?? string.Empty).Trim();
    public bool HasActiveQuestion => ActiveQuestionLine.Length > 0;

    public bool ShowUndoToast
    {
        get => _showUndoToast;
        private set => SetField(ref _showUndoToast, value);
    }

    public string MeetingDuration
    {
        get => _meetingDuration;
        set => SetField(ref _meetingDuration, value);
    }

    public string UsageRemainingText
    {
        get => _usageRemainingText;
        set => SetField(ref _usageRemainingText, value);
    }

    // ── Partial Transcription ────────────────────────────────

    public string CandidatePartialTranscript
    {
        get => _candidatePartialTranscript;
        set
        {
                    if (!SetField(ref _candidatePartialTranscript, value)) return;
            OnPropertyChanged(nameof(HasCandidatePartialTranscript));
            OnPropertyChanged(nameof(HasPartialTranscript));
            OnPropertyChanged(nameof(PartialTranscript));
            OnPropertyChanged(nameof(ShowCandidateLiveBubble));
            OnPropertyChanged(nameof(CandidateLiveBubbleHasText));
            OnPropertyChanged(nameof(CandidateLiveBubbleHasNoText));
            NotifyOverlayStateChanged();
        }
    }

    public string SpeakerPartialTranscript
    {
        get => _speakerPartialTranscript;
        set
        {
                    if (!SetField(ref _speakerPartialTranscript, value)) return;
            OnPropertyChanged(nameof(HasSpeakerPartialTranscript));
            OnPropertyChanged(nameof(HasPartialTranscript));
            OnPropertyChanged(nameof(PartialTranscript));
            OnPropertyChanged(nameof(ShowSpeakerLiveBubble));
            OnPropertyChanged(nameof(SpeakerLiveBubbleHasText));
            OnPropertyChanged(nameof(SpeakerLiveBubbleHasNoText));
            NotifyOverlayStateChanged();
        }
    }

    public string PartialTranscript =>
        !string.IsNullOrWhiteSpace(CandidatePartialTranscript)
            ? CandidatePartialTranscript
            : SpeakerPartialTranscript;

    // ── Transcription State ──────────────────────────────────

    public bool IsCandidateTranscribing
    {
        get => _isCandidateTranscribing;
        set => SetField(ref _isCandidateTranscribing, value);
    }

    public bool IsSpeakerTranscribing
    {
        get => _isSpeakerTranscribing;
        set => SetField(ref _isSpeakerTranscribing, value);
    }

    public bool IsCandidateCloudTranscribing
    {
        get => _isCandidateCloudTranscribing;
        set => SetField(ref _isCandidateCloudTranscribing, value);
    }

    public bool IsSpeakerCloudTranscribing
    {
        get => _isSpeakerCloudTranscribing;
        set => SetField(ref _isSpeakerCloudTranscribing, value);
    }

    // ── Computed Booleans ────────────────────────────────────

    public bool HasCandidatePartialTranscript => !string.IsNullOrWhiteSpace(CandidatePartialTranscript);
    public bool HasSpeakerPartialTranscript => !string.IsNullOrWhiteSpace(SpeakerPartialTranscript);
    public bool HasPartialTranscript => HasCandidatePartialTranscript || HasSpeakerPartialTranscript;
    public bool HasTranscriptContent => TranscriptItems.Count > 0 || HasPartialTranscript;
    public bool ShowEmptyState => !ShowTranscriptPanel && !HasResponse && !_isComposingNote;
    public bool ShowTranscriptPanel => (HasTranscriptContent || _hasShownTranscriptPane) && !UsesTranscriptTicker;

    /// The transcript folded to one line above the answer, so the answer gets the full
    /// width (macOS TranscriptTicker). It needs the answer column to sit in, and search
    /// results need the full column.
    public bool UsesTranscriptTicker =>
        AppPreferences.Shared.OverlayTranscriptMode != "column" && ShowResponsePanel && !IsSearching;

    public void ToggleTranscriptLayout()
    {
        AppPreferences.Shared.OverlayTranscriptMode = UsesTranscriptTicker ? "column" : "ticker";
        OnPropertyChanged(nameof(UsesTranscriptTicker));
        NotifyOverlayStateChanged();
        OnPropertyChanged(nameof(TranscriptTicker));
    }

    /// One entry per line on the ticker: the last few committed lines, then the words
    /// being spoken now (which may continue the last line, see SpeakerContinuationItem).
    public readonly record struct TickerSegment(string Text, bool IsSpeaker, bool IsMicrophoneOnly, bool IsLive);

    public IReadOnlyList<TickerSegment> TranscriptTicker
    {
        get
        {
            var segments = new List<TickerSegment>();
            foreach (var item in TranscriptItems.TakeLast(4))
            {
                var text = item.Text.Trim();
                var tail = item.LiveTail?.Trim();
                if (!string.IsNullOrEmpty(tail)) text = $"{text} {tail}";
                if (text.Length > 0)
                    segments.Add(new TickerSegment(text, item.IsSpeaker && !item.IsUnattributedMicrophone,
                        item.IsUnattributedMicrophone, IsLive: !string.IsNullOrEmpty(tail)));
            }
            if (ShowSpeakerLiveBubble && !string.IsNullOrWhiteSpace(SpeakerPartialTranscript))
                segments.Add(new TickerSegment(SpeakerPartialTranscript.Trim(), true, false, true));
            if (ShowCandidateLiveBubble && !string.IsNullOrWhiteSpace(CandidatePartialTranscript))
                segments.Add(new TickerSegment(CandidatePartialTranscript.Trim(), false, false, true));
            return segments;
        }
    }
    /// The answer column also stays up for a whole live meeting: it holds the composer,
    /// where Answer now and Select area live before any answer exists (macOS parity).
    public bool ShowResponsePanel => HasResponse || _isComposingNote || IsListening;
    public bool ShowAnswerEmptyState => IsListening && !HasResponse;
    public string AnswerEmptyTitle => ReplyModePolicy.Parse(AppPreferences.Shared.ReplyMode) == ReplyMode.OnRequest
        ? "Answers when you ask" : "Answers will appear here";
    public string AnswerEmptyDetail => ReplyModePolicy.Detail(ReplyModePolicy.Parse(AppPreferences.Shared.ReplyMode));
    public bool ShowContentDivider => ShowTranscriptPanel && ShowResponsePanel;
    public bool ShowOverlayEmptyState => ShowEmptyState && !ShowCodePanel;
    public int TranscriptPanelColumnSpan => ShowResponsePanel ? 1 : 3;
    public int ResponsePanelColumn => ShowTranscriptPanel ? 2 : 0;
    public int ResponsePanelColumnSpan => ShowTranscriptPanel ? 1 : 3;
    public bool ShowSpeakerLiveBubble => IsListening && HasSpeakerPartialTranscript;
    public bool ShowCandidateLiveBubble => ShouldShowCandidateLiveBubble(
        IsListening,
        HasCandidatePartialTranscript,
        IsCandidateTranscribing,
        IsCandidateCloudTranscribing,
        IsSpeechDetected);

    /// <summary>
    /// Pure predicate for candidate live-bubble visibility (testable without a VM instance).
    /// A lane opens only on real words. Processing and speech activity retain
    /// existing words via LiveTranscriptLane; they never create an empty row.
    /// </summary>
    public static bool ShouldShowCandidateLiveBubble(
        bool isListening,
        bool hasCandidatePartialTranscript,
        bool isCandidateTranscribing,
        bool isCandidateCloudTranscribing,
        bool isSpeechDetected) =>
        isListening &&
        hasCandidatePartialTranscript;

    public int PinnedCount => TranscriptItems.Count(i => i.IsPinned);
    public bool HasPinnedItems => PinnedCount > 0;

    // ── Live Bubble Text Visibility ─────────────────────────────
    // AudioLevelBars shown when bubble visible but no partial text yet;
    // InstantText shown once partial text arrives.

    public bool SpeakerLiveBubbleHasText  => !string.IsNullOrWhiteSpace(SpeakerPartialTranscript);
    public bool SpeakerLiveBubbleHasNoText => string.IsNullOrWhiteSpace(SpeakerPartialTranscript);
    public bool CandidateLiveBubbleHasText  => !string.IsNullOrWhiteSpace(CandidatePartialTranscript);
    public bool CandidateLiveBubbleHasNoText => string.IsNullOrWhiteSpace(CandidatePartialTranscript);

    // ── Audio Level Aliases ─────────────────────────────────────
    // Sourced from the EventBus-published RMS values set during transcription.

    private double _micLevel;
    private double _systemAudioLevel;

    public double MicLevel
    {
        get => _micLevel;
        set { if (SetField(ref _micLevel, Math.Clamp(value, 0, 1))) OnPropertyChanged(nameof(LiveLevel)); }
    }

    public double SystemAudioLevel
    {
        get => _systemAudioLevel;
        set { if (SetField(ref _systemAudioLevel, Math.Clamp(value, 0, 1))) OnPropertyChanged(nameof(LiveLevel)); }
    }

    /// <summary>The louder source, for the live bar's level meter (macOS LiveLevelBars).</summary>
    public double LiveLevel => Math.Max(MicLevel, SystemAudioLevel);

    // ── Live Bubble Timestamps ──────────────────────────────────

    public string SpeakerTimestampText  => "just now";
    public string CandidateTimestampText => "just now";

    // ── Cloud Transcribing Aliases ──────────────────────────────

    public bool IsSystemCloudTranscribing => IsSpeakerCloudTranscribing;
    public bool IsMicCloudTranscribing    => IsCandidateCloudTranscribing;

    // ── Model Loading ───────────────────────────────────────────

    private bool _isModelLoading;
    public bool IsModelLoading
    {
        get => _isModelLoading;
        set => SetField(ref _isModelLoading, value);
    }

    // ── Empty States ────────────────────────────────────────────

    public bool ShowNoSearchResults => IsSearching && !string.IsNullOrWhiteSpace(SearchQuery)
                                       && FilteredTranscriptItems.Count == 0;

    public bool ShowNoPinnedItems => IsShowingOnlyPinned && PinnedCount == 0;

    // ── Clear Search Command ─────────────────────────────────────

    public WinUIRelayCommand ClearSearchCommand { get; private set; } = null!;


    // ── Response ─────────────────────────────────────────────

    public string CurrentResponseText
    {
        get
        {
            if (_answers.Current is { } current)
                return _answers.IsAtNewest && _variants.ResponseId != Guid.Empty ? _variants.Displayed : current.Text;
            return _streamingBuffer;
        }
    }

    public string ActiveStreamingBuffer => IsGenerating ? _streamingBuffer : string.Empty;

    public string CompletedResponseText =>
        !IsGenerating && _answers.Current is not null
            ? CurrentResponseText
            : string.Empty;

    /// <summary>Maps overlay state to orb visual state string.</summary>
    public string OrbState =>
        !IsOnline ? "Offline" :
        HasError ? "Error" :
        IsGenerating ? "Processing" :
        IsSpeechDetected ? "Listening" :
        IsListening ? "Listening" :
        "Idle";

    public bool CanClearSession => HasTranscriptContent || HasResponse;
    public bool HasResponse => !string.IsNullOrWhiteSpace(CurrentResponseText) || IsGenerating;
    public bool HasMultipleResponses => _answers.HasMultiple;
    public bool HasFollowUps => FollowUpSuggestions.Count > 0;
    public bool ShowFollowUpSection =>
        IsProlongedSilence && !IsGenerating && (HasFollowUps || IsLoadingFollowUps);
    public bool IsProlongedSilence
    {
        get => _isProlongedSilence;
        private set
        {
            if (!SetField(ref _isProlongedSilence, value)) return;
            OnPropertyChanged(nameof(ShowFollowUpSection));
        }
    }
    public bool IsOnline => _isOnline;

    // ── Generation State ─────────────────────────────────────

    public bool IsGenerating
    {
        get => _isGenerating;
        private set
        {
            if (!SetField(ref _isGenerating, value)) return;
            UpdateThinking(value);
            NotifyOverlayStateChanged();
            OnPropertyChanged(nameof(StatusHeadline));
            OnPropertyChanged(nameof(StatusSupportingText));
            OnPropertyChanged(nameof(OrbState));
            OnPropertyChanged(nameof(ActiveStreamingBuffer));
            OnPropertyChanged(nameof(CompletedResponseText));
            NotifyGlancePresentationChanged();
            NotifyStatusPresentationChanged();
            OnPropertyChanged(nameof(ShowFollowUpSection));
            NotifyAnswerControls();
        }
    }

    public bool IsThinking => IsGenerating && string.IsNullOrWhiteSpace(ActiveStreamingBuffer);
    public string ThinkingPhaseText => IsGeneratingIntent ? "Refining answer…" : _thinkingPhase switch { 0 => "Reading the question…", 1 => "Drafting your answer…", _ => "Picking the key points…" };
    private void UpdateThinking(bool running)
    {
        _thinkingTimer?.Stop();
        if (!running) return;
        _thinkingPhase = 0;
        OnPropertyChanged(nameof(ThinkingPhaseText));
        if (_thinkingTimer is null)
        {
            _thinkingTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1.6) };
            _thinkingTimer.Tick += (_, _) =>
            {
                _thinkingPhase = Math.Min(2, _thinkingPhase + 1);
                OnPropertyChanged(nameof(ThinkingPhaseText));
                if (_thinkingPhase == 2) _thinkingTimer.Stop();
            };
        }
        _thinkingTimer.Start();
    }

    public bool IsLoadingFollowUps
    {
        get => _isLoadingFollowUps;
        private set { if (SetField(ref _isLoadingFollowUps, value)) OnPropertyChanged(nameof(ShowFollowUpSection)); }
    }

    // ── Preferences ──────────────────────────────────────────

    public bool SystemAudioEnabled => AppPreferences.Shared.EnableSystemAudio;
    public bool TeleprompterEnabled => AppPreferences.Shared.TeleprompterMode;
    public bool MetronomeEnabled => AppPreferences.Shared.MetronomeEnabled;
    public LiveAssistService LiveAssist => LiveAssistService.Shared;
    public bool ShowGlanceBullets => !IsGenerating && LiveAssist.ShowGlanceBullets;
    public bool ShowFullResponse => !ShowGlanceBullets;
    public string OverlayShortcutHint => $"Use {ShortcutCatalog.Label("toggle")} to show/hide";

    private void NotifyGlancePresentationChanged()
    {
        OnPropertyChanged(nameof(ShowGlanceBullets));
        OnPropertyChanged(nameof(ShowFullResponse));
    }

    private void HandleLiveAssistChanged(object? sender, PropertyChangedEventArgs e)
    {
        OnPropertyChanged(nameof(ShowInterviewGuidance));
        if (e.PropertyName == nameof(LiveAssistService.LiveFacts)) OnPropertyChanged(nameof(ShowLiveFacts));
        if (e.PropertyName is nameof(LiveAssistService.ShowGlanceBullets) or nameof(LiveAssistService.GlanceBullets))
            NotifyGlancePresentationChanged();
    }
    public bool ShowLiveFacts => IsListening && LiveAssist.LiveFacts.Count > 0;
    // Coverage describes the answer being given now, not an earlier one being re-read.
    public bool ShowInterviewGuidance => MeetingModePolicy.IsInterview(ProfileManager.Shared.ActiveProfile.MeetingType) && LiveAssist.HasContent && !IsBrowsingEarlierAnswer;
    public ScreenCaptureViewModel ScreenCapture => ScreenCaptureViewModel.Shared;
    public bool StealthEnabled => AppPreferences.Shared.StealthMode;
    public double TranscriptFontSize => AppPreferences.Shared.TranscriptFontSize;
    public double AdjustedTranscriptFontSize => TranscriptFontSize + (FocusMode ? 8.0 : 0.0);

    /// One point above the transcript: the answer is what gets read (macOS StreamingResponseView).
    public double AdjustedAnswerFontSize => TranscriptFontSize + (FocusMode ? 8.0 : 1.0);

    public bool FocusMode
    {
        get => AppPreferences.Shared.FocusMode;
        set
        {
            if (AppPreferences.Shared.FocusMode != value)
            {
                AppPreferences.Shared.FocusMode = value;
                OnPropertyChanged(nameof(FocusMode));
                OnPropertyChanged(nameof(AdjustedTranscriptFontSize));
                OnPropertyChanged(nameof(AdjustedAnswerFontSize));
            }
        }
    }

    public string MeetingAudioLanguageCode
    {
        get
        {
            var lang = AppPreferences.Shared.MeetingAudioLanguage;
            if (string.IsNullOrEmpty(lang) || lang == "English" || lang == "Auto") return "EN";
            return MapLanguageCode(lang).ToUpper();
        }
    }

    public bool ShowLanguageBadge => MeetingAudioLanguageCode != "EN";

    // ── Popover Settings ─────────────────────────────────────


    /// <summary>Settings › Audio Sources › "Transcribe my voice", mirrored in the gear popover.</summary>
    public bool PopoverTranscribeMicrophone
    {
        get => AppPreferences.Shared.TranscribeMicrophone;
        set
        {
            if (AppPreferences.Shared.TranscribeMicrophone == value) return;
            AppPreferences.Shared.TranscribeMicrophone = value;
            OnPropertyChanged();
            OnPropertyChanged(nameof(PopoverTranscribeMicrophoneSubtitle));
            EventBus.Shared.PublishTranscriptionConfigurationChanged();
        }
    }

    public string PopoverTranscribeMicrophoneSubtitle =>
        AppPreferences.Shared.TranscribeMicrophone ? "You and the speaker" : "Speaker only";

    public bool PopoverStealthMode
    {
        get => AppPreferences.Shared.StealthMode;
        set
        {
            AppPreferences.Shared.StealthMode = value;
            OnPropertyChanged();
            OnPropertyChanged(nameof(StealthEnabled));
            NotifyPopoverRowsChanged();
        }
    }

    // macOS ControlBarSettingsPopover.toggleRow: an icon column, a title with a
    // status subtitle, and the switch. The system-audio subtitle follows
    // SystemAudioStatus; when capture needs attention the row gains a retry
    // action and the subtitle turns brand orange.

    /// <summary>Speaker capture was requested but is not running while a meeting is.</summary>
    public bool PopoverSystemAudioNeedsAttention =>
        App.Current?.IsSessionRunning == true
        && !IsUserPaused
        && App.Current?.IsSystemAudioCapturing != true;

    private async Task ApplySystemAudioSwitchAsync(bool enabled)
    {
        try
        {
            if (App.Current is { } app) await app.SetSystemAudioEnabledAsync(enabled);
        }
        catch (Exception ex)
        {
            AppLogger.Audio.Warning($"Applying the System Audio switch failed: {ex.Message}");
        }
        finally
        {
            NotifyPopoverRowsChanged();
        }
    }

    /// <summary>Retry speaker capture from the popover's attention row.</summary>
    public void RetrySpeakerCapture() => _ = ApplySystemAudioSwitchAsync(true);

    public string PopoverSystemAudioSubtitle
    {
        get
        {
            var app = App.Current;
            if (app?.IsSystemAudioCapturing == true) return "Capturing speaker";
            if (app?.IsSystemAudioReconnecting == true) return "Reconnecting…";
            if (PopoverSystemAudioNeedsAttention) return "Capture failed";
            return "Speaker's voice";
        }
    }

    public string PopoverSystemAudioActionLabel =>
        App.Current?.IsSystemAudioReconnecting == true ? "Reconnecting speaker audio…" : "Retry speaker capture";

    // E767 Volume / E74F Mute ≈ speaker.wave.2.fill / speaker.slash.fill
    public string PopoverSystemAudioGlyph => PopoverSystemAudioNeedsAttention ? "" : "";

    public SolidColorBrush PopoverSystemAudioSubtitleBrush =>
        PopoverSystemAudioNeedsAttention
            ? Brush(0xFF, 0xFF, 0x55, 0x00)
            : Brush(0xFF, 0x9A, 0x9A, 0x9A);

    public string PopoverStealthSubtitle =>
        AppPreferences.Shared.StealthMode ? "Hidden from screen shares" : "Visible in screen shares";

    // ED1A Hide / E7B3 RedEye ≈ eye.slash.fill / eye.fill
    public string PopoverStealthGlyph => AppPreferences.Shared.StealthMode ? "" : "";

    public SolidColorBrush PopoverStealthSubtitleBrush =>
        AppPreferences.Shared.StealthMode
            ? Brush(0xFF, 0x62, 0xCF, 0x91)
            // Off is a risk the user should notice: warning amber, not grey.
            : Brush(0xFF, 0xFB, 0xBF, 0x24);

    public void NotifyPopoverRowsChanged()
    {
        OnPropertyChanged(nameof(PopoverSystemAudioNeedsAttention));
        OnPropertyChanged(nameof(PopoverSystemAudioSubtitle));
        OnPropertyChanged(nameof(PopoverSystemAudioActionLabel));
        OnPropertyChanged(nameof(PopoverSystemAudioGlyph));
        OnPropertyChanged(nameof(PopoverSystemAudioSubtitleBrush));
        OnPropertyChanged(nameof(PopoverStealthSubtitle));
        OnPropertyChanged(nameof(PopoverStealthGlyph));
        OnPropertyChanged(nameof(PopoverStealthSubtitleBrush));
    }

    public bool IsSettingsPopupOpen
    {
        get => _isSettingsPopupOpen;
        set => SetField(ref _isSettingsPopupOpen, value);
    }

    // ── ControlBar: Auth & Profile (macOS ControlBarView parity) ─

    /// <summary>True when Supabase session is active. Drives Meeting button vs Sign In display.</summary>
    public bool IsAuthenticated => SupabaseService.Shared.IsAuthenticated;

    /// <summary>True while auth state is loading (spinner state in macOS ControlBarView).</summary>
    public bool IsAuthLoading => SupabaseService.Shared.IsLoading;

    internal static (bool Loading, bool SignedOut, bool SignedIn) ResolveAuthControlVisibility(
        bool isLoading,
        bool isAuthenticated) =>
        isLoading ? (true, false, false) :
        isAuthenticated ? (false, false, true) :
        (false, true, false);

    public bool ShowAuthLoading =>
        ResolveAuthControlVisibility(IsAuthLoading, IsAuthenticated).Loading;

    public bool ShowSignIn =>
        ResolveAuthControlVisibility(IsAuthLoading, IsAuthenticated).SignedOut;

    public bool ShowMeetingButton =>
        ResolveAuthControlVisibility(IsAuthLoading, IsAuthenticated).SignedIn;

    /// <summary>Email of the signed-in user; shown in Settings flyout.</summary>
    public string CurrentUserEmail => SupabaseService.Shared.CurrentUser?.Email ?? string.Empty;

    /// <summary>Profile list for Profile flyout (macOS ControlBarProfilePopover).</summary>
    public ObservableCollection<UserProfileModel> Profiles => ProfileManager.Shared.Profiles;

    /// <summary>
    /// The profile popover's rows: macOS marks only the active profile (a filled blue check and a
    /// tinted row); every other row is plain text.
    /// </summary>
    public ObservableCollection<ProfileChoice> ProfileChoices { get; } = new();

    public bool ShowManageProfiles => ProfileManager.Shared.Profiles.Count > 1;

    public void RefreshProfileChoices()
    {
        OnPropertyChanged(nameof(MeetingActions));
        OnPropertyChanged(nameof(MeetingActionChips));
        OnPropertyChanged(nameof(ShowInterviewGuidance));
        var activeId = ProfileManager.Shared.ActiveProfile.Id;
        ProfileChoices.Clear();
        foreach (var profile in ProfileManager.Shared.Profiles)
            ProfileChoices.Add(new ProfileChoice(profile.Id, profile.ProfileName, profile.Id == activeId));
        OnPropertyChanged(nameof(ShowManageProfiles));
        OnPropertyChanged(nameof(CanCreateProfile));
    }

    /// <summary>Active profile name shown on the Profile chip.</summary>
    public IReadOnlyList<MeetingAction> MeetingActions => MeetingModePolicy.Actions(ProfileManager.Shared.ActiveProfile.MeetingType);

    /// <summary>
    /// The refine chips with their Ctrl+Alt number. Numbered only while a meeting runs; the number shows while
    /// Ctrl+Alt is held (macOS NumberBadge), in a slot that is always there, so no chip changes width.
    /// </summary>
    public IReadOnlyList<MeetingActionChip> MeetingActionChips => MeetingActions
        .Select((action, index) => MeetingActionChip.For(action, index, IsListening && index < HotkeyService.RefineShortcutCount, _isShortcutHintVisible))
        .ToArray();

    /// <summary>Ctrl+Alt+6: More responses or Generate alternates — the number after the refine chips.</summary>
    public const int AlternatesNumber = 6;
    public bool ShowAlternatesNumber => IsListening && _isShortcutHintVisible;
    public double AlternatesIconOpacity => ShowAlternatesNumber ? 0 : 1;

    /// <summary>Ctrl+Alt+6: the next alternative answer, or asks for alternatives when there are none yet.</summary>
    public void AlternatesFromShortcut()
    {
        if (ShowMoreResponses) CycleAlternatesCommand.Execute(null);
        else if (ShowGenerateAlternates && CanGenerateAlternates)
        {
            GenerateAlternatesCommand.Execute(null);
            ShowShortcutFeedback("Finding other answers", "\uE734");
        }
        else ShowShortcutFeedback("No other answers for this one", "\uE8B7");
    }

    public string ActiveProfileName => ProfileManager.Shared.ActiveProfile.ProfileName;

    // ── ControlBar: Meeting button text/state ────────────────
    public string MeetingButtonTooltip => IsStopArmed
        ? "Click again to end the meeting and build the report"
        : ShortcutCatalog.StartStopHelp(IsListening);
    // macOS: "Start Meeting" / "Stop Meeting" capsule, orange / red
    public string MeetingButtonText =>
        IsAuthLoading ? "Connecting..." :
        !IsAuthenticated ? "Sign In" :
        IsListening ? "Stop Meeting" : "Start Meeting";

    public bool MeetingButtonIsListening => IsListening && IsAuthenticated;

    // ── Stop confirmation (macOS StopMeetingConfirmation) ────
    // Ending a meeting cannot be taken back, so every stop control asks twice: the first press
    // arms ("End now?" and a draining countdown), a second inside the window ends it, and left
    // alone it disarms itself. One state, so the bar, the minimized pill and Ctrl+Alt+G agree.
    public static readonly TimeSpan StopConfirmWindow = TimeSpan.FromSeconds(3);
    /// <summary>A second pointer press this soon is the same accidental double-click, not a decision.</summary>
    public static readonly TimeSpan StopPointerSettle = TimeSpan.FromMilliseconds(350);

    private DateTime _stopArmedAt = DateTime.MinValue;
    private DispatcherTimer? _stopArmTimer;

    public bool IsStopArmed { get; private set; }
    public double MeetingButtonLabelOpacity => IsStopArmed ? 0 : 1;
    public double MeetingButtonArmedOpacity => IsStopArmed ? 1 : 0;
    public double MinimizedStopSquareOpacity => IsStopArmed ? 0 : 1;
    public double MinimizedStopCheckOpacity => IsStopArmed ? 1 : 0;

    /// <summary>Registers a stop press. True when it confirms an armed stop.</summary>
    public bool ConfirmStop(TimeSpan settle)
    {
        if (IsStopArmed)
        {
            if (DateTime.UtcNow - _stopArmedAt < settle) return false;
            DisarmStop();
            return true;
        }
        _stopArmedAt = DateTime.UtcNow;
        SetStopArmed(true);
        _stopArmTimer?.Stop();
        _stopArmTimer = new DispatcherTimer { Interval = StopConfirmWindow };
        _stopArmTimer.Tick += (_, _) => DisarmStop();
        _stopArmTimer.Start();
        return false;
    }

    public void DisarmStop()
    {
        _stopArmTimer?.Stop();
        _stopArmTimer = null;
        SetStopArmed(false);
    }

    private void SetStopArmed(bool armed)
    {
        if (IsStopArmed == armed) return;
        IsStopArmed = armed;
        OnPropertyChanged(nameof(IsStopArmed));
        OnPropertyChanged(nameof(MeetingButtonLabelOpacity));
        OnPropertyChanged(nameof(MeetingButtonArmedOpacity));
        OnPropertyChanged(nameof(MinimizedStopSquareOpacity));
        OnPropertyChanged(nameof(MinimizedStopCheckOpacity));
        OnPropertyChanged(nameof(MeetingButtonTooltip));
    }

    /// <summary>Ends the meeting once the stop has been confirmed (the shortcut's second press).</summary>
    public void EndMeetingConfirmed()
    {
        if (!IsListening || _isMeetingTransitioning) return;
        BeginMeetingToggle(shouldStart: false);
    }
    public bool CanToggleMeeting => !_isMeetingTransitioning;

    // ── ControlBar: transcript toggle ────────────────────────
    // macOS ControlBarView labels this button for the action it performs and swaps the
    // icon between the hollow and filled speech bubble. The Windows port showed a static
    // "Show/Hide" with one icon, so the control never told you which way it would go.
    public string TranscriptButtonText => IsExpanded ? "Hide Transcript" : "Show Transcript";

    /// <summary>The word of <see cref="TranscriptButtonText"/> that changes; the button draws "Transcript" separately.</summary>
    public string TranscriptButtonHead => IsExpanded ? "Hide" : "Show";

    /// <summary>Segoe Fluent equivalents of SF Symbols text.bubble.fill / text.bubble.</summary>
    public string TranscriptButtonGlyph => IsExpanded ? "\uE90A-fill" : "\uE90A"; // text.bubble.fill ↔ text.bubble

    /// <summary>
    /// macOS shows a brand-orange dot on the transcript button when an answer landed while
    /// the overlay was closed — the cue that makes it safe to keep the panel hidden.
    /// </summary>
    public bool ShowAnswerReadyDot => HasUnseenAnswer && !IsExpanded;

    public bool HasUnseenAnswer
    {
        get => _hasUnseenAnswer;
        set
        {
            if (!SetField(ref _hasUnseenAnswer, value)) return;
            OnPropertyChanged(nameof(ShowAnswerReadyDot));
            OnPropertyChanged(nameof(MinimizedDotBrushKeyIsBrand));
        }
    }

    /// <summary>
    /// macOS minimizedBar tints the live dot brand-orange while an answer waits, so the
    /// collapsed pill can carry the answer-ready cue on its own.
    /// </summary>
    public bool MinimizedDotBrushKeyIsBrand => _hasUnseenAnswer;

    /// <summary>Elapsed meeting time is shown in both bar states while listening.</summary>
    public bool ShowMeetingElapsed => IsListening;

    private bool _hasUnseenAnswer;

    // ── ControlBar: Silence Coach heading ───────────────────
    // macOS dynamically switches: "SUGGESTED FOLLOW-UPS" vs "YOU MIGHT EXPLORE"
    public string SilenceCoachHeading =>
        FollowUpSuggestions.Count > 0 && FollowUpSuggestions[0].Length > 60
            ? "YOU MIGHT EXPLORE"
            : "SUGGESTED FOLLOW-UPS";

    // ── ControlBar Commands ──────────────────────────────────
    public WinUIRelayCommand<Guid> SetActiveProfileCommand { get; private set; } = null!;
    public WinUIRelayCommand OpenFullSettingsCommand { get; private set; } = null!;
    public WinUIRelayCommand OpenProfileSettingsCommand { get; private set; } = null!;
    public WinUIRelayCommand NewProfileCommand { get; private set; } = null!;
    public bool CanCreateProfile => SubscriptionService.Shared.CanCreateProfile;
    public WinUIRelayCommand ShowAuthGateCommand { get; private set; } = null!;

    // ── Meeting Report (macOS MeetingReportView parity) ──────
    public bool ShowMeetingReport
    {
        get => _showMeetingReport;
        set
        {
            if (!SetField(ref _showMeetingReport, value)) return;
            OnPropertyChanged(nameof(ShowFooter));
            OnPropertyChanged(nameof(ShowHeaderActions));
        }
    }

    public MeetingReportModel? CurrentMeetingReport
    {
        get => _currentMeetingReport;
        set
        {
            if (!SetField(ref _currentMeetingReport, value)) return;
            if (value is not null) ShowMeetingReport = true;
        }
    }

    public void PresentReport(MeetingReportModel report)
    {
        // A different report starts without the previous one's insight state.
        if (_currentMeetingReport is null || _currentMeetingReport.Id != report.Id)
        {
            _isLoadingInsights = false;
            _insightsError = null;
        }
        CurrentMeetingReport = report;
        IsExpanded = true;
    }

    private bool _isLoadingInsights;
    private string? _insightsError;

    /// <summary>True while the paid AI-insights request for the shown report is running.</summary>
    public bool IsLoadingInsights => _isLoadingInsights;

    /// <summary>Why insights could not be produced, shown in place of the feedback.</summary>
    public string? InsightsError => _insightsError;

    private void ApplyInsightsUpdate(MeetingInsightsUpdate update)
    {
        // Updates arrive only for the report that was just presented; a dismissed
        // or replaced report ignores them.
        if (_currentMeetingReport is null || _currentMeetingReport.Id != update.Report.Id) return;
        _isLoadingInsights = update.IsLoading;
        _insightsError = update.Error;
        OnPropertyChanged(nameof(IsLoadingInsights));
        OnPropertyChanged(nameof(InsightsError));
        // Re-render the panel through the existing report-changed path.
        OnPropertyChanged(nameof(CurrentMeetingReport));
    }

    // Process-only visual fixtures. No recording, provider request or history write.
    internal void LoadLayoutPreview(bool report)
    {
        if (!RuntimeLaunchOptions.ReviewUI) return;
        TranscriptItems.Add(new TranscriptItem
        {
            Speaker = SpeakerLabel.Interviewer,
            Text = "Layout preview: explain how you would design a reliable event-processing service. Include ordering, retries, duplicate delivery, and the tradeoffs you would discuss with the team.",
            Timestamp = DateTime.Now.AddSeconds(-20)
        });
        TranscriptItems.Add(new TranscriptItem
        {
            Speaker = SpeakerLabel.Candidate,
            Text = "I would begin with the delivery guarantees and an idempotent consumer, then describe the recovery path and observable failure states. This sample checks wrapping inside the transcript pane.",
            Timestamp = DateTime.Now.AddSeconds(-10)
        });
        _answers.Record(new ResponseHistoryItem
        {
            Text = "## Layout preview\n\nStart with **delivery guarantees** and explicit failure handling.\n\n- Use durable events and idempotent consumers.\n- Preserve ordering within the required scope.\n- Bound retries and expose failed work for recovery.\n\nDiscuss throughput, latency, and operating costs before choosing the final design.",
            Category = "System design", LatencyMs = 800
        }, replacesLatest: false);
        QuestionCategory = "System design";
        NotifyResponseChanged();
        OnPropertyChanged(nameof(CompletedResponseText));
        OnPropertyChanged(nameof(ShowFullResponse));
        IsExpanded = true;
        if (report) PresentReport(new MeetingReportModel
        {
            ProfileName = "Layout preview — sample report", DurationSeconds = 1245,
            TotalTurns = 13, InterviewerQuestions = 7, CandidateResponses = 6,
            AiResponsesGenerated = 8, AvgResponseLatencyMs = 800, AvgConfidence = 0.86f,
            CandidateWordTotal = 585, SpeakerWordTotal = 60, CandidateWordsPerMinute = 150,
            ShortestAnswerWords = 45, LongestAnswerWords = 216,
            QuestionsAsked = Enumerable.Range(0, 7).Select(i => new ReportQuestionModel(
                $"Sample question {i + 1}: explain the recovery path and design tradeoffs.",
                i % 2 == 0 ? "Technical" : "Behavioral", i * 35, i == 6 ? 0 : 95 + i, i == 6 ? 35 : 0)).ToArray(),
            AvgCandidateWordCount = 97, TopCategory = "system_design",
            CategoryBreakdown = new() { ["behavioral"] = 3, ["technical"] = 1, ["culture_fit"] = 1, ["system_design"] = 2 },
            AiInsights = "This is a local visual fixture, not a saved meeting.\nExplain design tradeoffs with concrete examples.\nMake recovery and observability part of the initial design."
        });
    }

    public void DismissReport()
    {
        ShowMeetingReport = false;
        CurrentMeetingReport = null;
    }

    // ── Session Status ───────────────────────────────────────

    public ICommand GenerateAlternatesCommand { get; private set; } = null!;
    public ICommand CycleAlternatesCommand { get; private set; } = null!;
    private bool IsLatestAnswer => _answers.IsAtNewest && _variants.ResponseId != Guid.Empty;
    public bool ShowMoreResponses => IsLatestAnswer && _variants.Alternatives.Count > 0 && !IsGenerating && !IsGeneratingIntent;
    public bool ShowAlternatesLoading => IsLatestAnswer && _alternativesLoading;
    public bool ShowGenerateAlternates => IsLatestAnswer && !IsGenerating && !IsGeneratingIntent && !_alternativesLoading && _variants.Alternatives.Count == 0;
    public bool CanGenerateAlternates => ShowGenerateAlternates && IsOnline && SubscriptionService.Shared.CanStartBillableRequest;
    public string AlternateIndexText => $"{_variants.SelectedIndex + 1}/{_variants.Alternatives.Count + 1}";
    public string? AlternativesError => _alternativesError;
    private void HandleAlternativesUpdated(AlternativesEvent state)
    {
        if (state.ResponseId != _variants.ResponseId) return;
        _alternativesLoading = state.IsLoading;
        _alternativesError = state.Error;
        if (!state.IsLoading) _variants.Apply(state.ResponseId, state.Texts);
        NotifyAlternatives();
    }
    private void NotifyAlternatives()
    {
        OnPropertyChanged(nameof(ShowMoreResponses)); OnPropertyChanged(nameof(ShowAlternatesLoading));
        OnPropertyChanged(nameof(ShowGenerateAlternates)); OnPropertyChanged(nameof(CanGenerateAlternates));
        OnPropertyChanged(nameof(AlternateIndexText)); OnPropertyChanged(nameof(AlternativesError));
        OnPropertyChanged(nameof(ShowFooter));
        OnPropertyChanged(nameof(ShowRegenerate)); OnPropertyChanged(nameof(RegenerateToolTip));
    }

    /// Text size, search, capture and clear belong to a live answer panel, not the report.
    public bool ShowHeaderActions => !ShowMeetingReport;

    /// The footer only carries answer alternates now; with the category chip
    /// moved to the answer header, it would otherwise be an empty strip.
    public bool ShowFooter => !ShowMeetingReport && HasResponse
        && (ShowMoreResponses || ShowAlternatesLoading || ShowGenerateAlternates || !string.IsNullOrEmpty(AlternativesError));
    public string TranscriptToggleText => IsExpanded ? "Hide" : "Show/Hide";
    public string ToggleButtonText => IsListening ? "Stop Meeting" : "Start Meeting";
    public string ToggleButtonIcon => IsListening ? "Pause" : "Play";
    public string ResponseIndexText => _answers.IndexText;
    public string QuestionsAnsweredText => $"{_questionsAnswered} answered";

    public string StatusHeadline =>
        IsGenerating ? "Generating" :
        IsListening ? "Listening..." :
        !IsOnline ? "Offline" :
        "TRANSCRIPT";

    public string StatusSupportingText =>
        IsGenerating ? "Streaming response" :
        IsListening ? (SystemAudioEnabled ? "Meeting Audio" : "Microphone only") :
        !IsOnline ? "Check network" :
        "CTRL+SHIFT+SPACE";

    // macOS OverlayView.emptyState copy, verbatim.
    // macOS OverlayView.emptyState copy, verbatim.
    public string EmptyStateTitle => IsUserPaused ? "Paused" : IsListening ? "Listening for your question…" : "Ready to start";
    public string EmptyStateSubtitle => IsUserPaused ? "Not listening and not using credits. Click Resume to continue." : IsListening
        ? "Speak naturally to generate real-time AI answers"
        : "Click 'Start Meeting' above to begin transcription";
    /// <summary>
    /// The shortcut hint must name a key this keyboard has. This read "\u2325Space" \u2014 the macOS
    /// Option glyph \u2014 which is not a Windows key and does not match what HotkeyService registers.
    /// </summary>
    // Keycap labels (macOS Keycap). From the catalog, so a rebound key is the one shown.
    public string StartStopKeyLabel => ShortcutCatalog.Label("startStop");
    public string ToggleKeyLabel => ShortcutCatalog.Label("toggle");
    public string PauseKeyLabel => ShortcutCatalog.Label("pause");
    public string AnswerNowKeyLabel => ShortcutCatalog.Label("answerNow");
    public string CaptureKeyLabel => ShortcutCatalog.Label("capture");
    public string SelectAreaKeyLabel => ShortcutCatalog.Label("selectArea");
    /// <summary>Start's keycap shows only before a meeting; Stop's key is pressed twice, so it stays in the tooltip.</summary>
    public bool ShowStartKeycap => !IsListening && _showBarKeycaps;
    private bool _showBarKeycaps = true;

    /// <summary>Set by the overlay's width rule (UpdateControlBarDensity): the bar shows keycaps only when they fit.</summary>
    public void SetBarKeycapsFit(bool fit)
    {
        if (_showBarKeycaps == fit) return;
        _showBarKeycaps = fit;
        OnPropertyChanged(nameof(ShowStartKeycap));
    }

    public string EmptyStateTip =>
        $"Tip: Use {ShortcutCatalog.Label("toggle")} to show or hide the transcript panel";

    public string StatusLabel =>
        IsUserPaused ? "Listening paused" :
        IsGenerating ? "Generating response" :
        IsListening ? (SystemAudioEnabled ? "Listening to meeting" : "Listening (mic)") :
        !IsOnline ? "Offline" :
        "Ready";

    /// <summary>
    /// Shared on-device Whisper download/load state. Bound directly by the overlay
    /// download chip (PropertyChanged is raised on the UI thread). macOS WhisperState parity.
    /// </summary>
    public WhisperState Whisper => WhisperState.Shared;

    public string StatusGlyph =>
        IsUserPaused ? "\uE769" :
        IsGenerating ? "\uE9D9" :
        IsListening ? "\uE720" :
        !IsOnline ? "\uE783" :
        "\uE73E";

    public SolidColorBrush StatusAccentBrush
    {
        get
        {
            if (IsUserPaused) return Brush(0xFF, 0xFF, 0xA5, 0x50);
            if (IsGenerating) return Brush(0xFF, 0x5B, 0x9B, 0xFF);
            if (IsListening) return Brush(0xFF, 0x62, 0xCF, 0x91);
            if (!IsOnline) return Brush(0xFF, 0xFF, 0x5F, 0x56);
            return ThemeManager.IsDark
                ? Brush(0x99, 0xFF, 0xFF, 0xFF)
                : Brush(0xFF, 0x6B, 0x72, 0x80);
        }
    }

    public SolidColorBrush StatusTextBrush
    {
        get
        {
            if (!ThemeManager.IsDark)
                return Brush(0xFF, 0x4B, 0x55, 0x63);
            if (IsGenerating || IsListening || !IsOnline)
                return Brush(0xF0, 0xFF, 0xFF, 0xFF);
            return Brush(0x99, 0xFF, 0xFF, 0xFF);
        }
    }

    // ── Response Metadata ────────────────────────────────────

    public string QuestionCategory
    {
        get => _questionCategory;
        set => SetField(ref _questionCategory, value);
    }

    public double ResponseConfidence
    {
        get => _responseConfidence;
        set => SetField(ref _responseConfidence, value);
    }

    public string ModelName
    {
        get => _modelName;
        set => SetField(ref _modelName, value);
    }

    public string LatencyText
    {
        get => _latencyText;
        set => SetField(ref _latencyText, value);
    }

    public string TokenCountText
    {
        get => _tokenCountText;
        set => SetField(ref _tokenCountText, value);
    }

    public string StatusText
    {
        get => _statusText;
        set => SetField(ref _statusText, value);
    }

    // ── Listening / Speech ───────────────────────────────────

    public bool IsListening
    {
        get => _isListening;
        set
        {
            if (!SetField(ref _isListening, value)) return;
            OnPropertyChanged(nameof(ShowDeviceFallingBehind));
            OnPropertyChanged(nameof(ToggleButtonText));
            OnPropertyChanged(nameof(ToggleButtonIcon));
            NotifyOverlayStateChanged();
            OnPropertyChanged(nameof(StatusHeadline));
            OnPropertyChanged(nameof(StatusSupportingText));
            OnPropertyChanged(nameof(EmptyStateTitle));
            OnPropertyChanged(nameof(EmptyStateSubtitle));
            OnPropertyChanged(nameof(ShowSpeakerLiveBubble));
            OnPropertyChanged(nameof(ShowCandidateLiveBubble));
            OnPropertyChanged(nameof(MeetingButtonText));
            OnPropertyChanged(nameof(MeetingButtonTooltip));
            OnPropertyChanged(nameof(MeetingButtonIsListening));
            OnPropertyChanged(nameof(ShowMeetingElapsed));
            OnPropertyChanged(nameof(ShowStartKeycap));
            OnPropertyChanged(nameof(ShowAlternatesNumber));
            OnPropertyChanged(nameof(AlternatesIconOpacity));
            NotifyStatusPresentationChanged();
            NotifyAnswerControls();

            if (value) StartMeetingTimer();
            else
            {
                StopMeetingTimer();
                DisarmStop();
            }
        }
    }

    public bool IsSpeechDetected
    {
        get => _isSpeechDetected;
        set { if (SetField(ref _isSpeechDetected, value)) OnPropertyChanged(nameof(ShowCandidateLiveBubble)); }
    }

    public bool IsExpanded
    {
        get => _isExpanded;
        set
        {
            if (_isExpanded == value) return;

            var clearedMinimizedState = value && _isBarMinimized;
            if (clearedMinimizedState)
            {
                _isBarMinimized = false;
                AppPreferences.Shared.ControlBarMinimized = false;
            }

            _isExpanded = value;
            AppPreferences.Shared.OverlayExpanded = value;
            if (value)
                LiveAssist.MarkAnswerSeen();

            ExpansionChanged?.Invoke(value);
            OnPropertyChanged();
            OnPropertyChanged(nameof(TranscriptToggleText));
            OnPropertyChanged(nameof(TranscriptButtonText));
            OnPropertyChanged(nameof(TranscriptButtonHead));
            OnPropertyChanged(nameof(TranscriptButtonGlyph));
            OnPropertyChanged(nameof(ShowAnswerReadyDot));
            if (clearedMinimizedState)
            {
                OnPropertyChanged(nameof(IsBarMinimized));
                OnPropertyChanged(nameof(ShowExpandedBar));
            }
        }
    }

    public bool IsBarMinimized
    {
        get => _isBarMinimized;
        set
        {
            if (!SetField(ref _isBarMinimized, value)) return;
            AppPreferences.Shared.ControlBarMinimized = value;
            NotifyBannerChanged();
            OnPropertyChanged(nameof(ShowExpandedBar));
            BarMinimizedChanged?.Invoke(value);
        }
    }

    public bool ShowExpandedBar => !_isBarMinimized;

    public event Action<bool>? BarMinimizedChanged;

    // ── Usage Limits ─────────────────────────────────────────

    public bool ShowUsageNearLimitHint
    {
        get => _showUsageNearLimitHint;
        set => SetField(ref _showUsageNearLimitHint, value);
    }

    public bool ShowUsageApproachingLimitBanner
    {
        get => _showUsageApproachingLimitBanner;
        set => SetField(ref _showUsageApproachingLimitBanner, value);
    }

    // ── Commands ─────────────────────────────────────────────

    public ICommand ToggleListeningCommand { get; private set; } = null!;
    public ICommand TogglePauseCommand { get; private set; } = null!;
    private bool _isPauseTransitioning;
    public bool CanPauseMeeting => IsListening && !_isPauseTransitioning && !_isMeetingTransitioning;
    private bool _isUserPaused;
    public bool IsUserPaused
    {
        get => _isUserPaused;
        private set
        {
            if (!SetField(ref _isUserPaused, value)) return;
            OnPropertyChanged(nameof(ShowDeviceFallingBehind));
            OnPropertyChanged(nameof(PauseButtonText));
            OnPropertyChanged(nameof(PauseButtonTooltip));
            OnPropertyChanged(nameof(PauseButtonGlyph));
            OnPropertyChanged(nameof(StatusLabel));
            OnPropertyChanged(nameof(EmptyStateTitle));
            OnPropertyChanged(nameof(EmptyStateSubtitle));
            NotifyStatusPresentationChanged();
        }
    }
    public string PauseButtonText => IsUserPaused ? "Resume" : "Pause";
    public string PauseButtonTooltip => ShortcutCatalog.PauseHelp(IsUserPaused);
    public string PauseButtonGlyph => IsUserPaused ? "\uE768" : "\uE769";
    public ICommand ClearHistoryCommand { get; private set; } = null!;
    public ICommand ConfirmNewSessionCommand { get; private set; } = null!;
    public ICommand CancelNewSessionCommand { get; private set; } = null!;
    public ICommand NextResponseCommand { get; private set; } = null!;
    public ICommand PrevResponseCommand { get; private set; } = null!;
    public ICommand ToggleExpandedCommand { get; private set; } = null!;
    public ICommand ToggleBarMinimizedCommand { get; private set; } = null!;
    public ICommand CopyResponseCommand { get; private set; } = null!;
    public ICommand ToggleSettingsPopupCommand { get; private set; } = null!;
    public ICommand TogglePinCommand { get; private set; } = null!;
    public ICommand ToggleSearchCommand { get; private set; } = null!;
    public ICommand ToggleShowOnlyPinnedCommand { get; private set; } = null!;
    public ICommand ToggleGlanceCommand { get; private set; } = null!;
    public ICommand ToggleFocusCommand { get; private set; } = null!;
    public ICommand UndoClearCommand { get; private set; } = null!;
    public ICommand ToggleReasoningHintsCommand { get; private set; } = null!;
    public ICommand DismissErrorCommand { get; private set; } = null!;
    public ICommand RetryLastResponseCommand { get; private set; } = null!;
    public ICommand DismissWarningCommand { get; private set; } = null!;
    public ICommand RequestScreenCaptureCommand { get; private set; } = null!;
    public ICommand RequestIntentResponseCommand { get; private set; } = null!;
    public ICommand ReturnToLatestAnswerCommand { get; private set; } = null!;

    // ── Answer controls (macOS AnswerControls.swift parity) ──────

    private bool _isComposingNote;

    /// <summary>Ctrl+Alt+1…5: run the refine chip with that number.</summary>
    public void RunMeetingAction(int index)
    {
        var actions = MeetingActions;
        if (!ShowInteractionBubbles || index < 0 || index >= actions.Count) return;
        RequestIntentResponseCommand.Execute(actions[index].Key);
    }

    public bool IsBrowsingEarlierAnswer =>
        !IsGenerating && _answers.IsBrowsingEarlier;
    public bool ShowAnswerPager => _answers.HasMultiple && !IsGenerating && !IsGeneratingIntent;
    public string AnswerPositionText => _answers.PositionText;
    public bool CanGoToEarlierAnswer => _answers.CanGoEarlier;
    public bool CanGoToNewerAnswer => _answers.CanGoNewer;
    public bool HighlightKeyLines => AppPreferences.Shared.HighlightKeyLines;

    /// <summary>The question of the latest answer can be corrected while nothing is running.</summary>
    public bool CanCorrectQuestion =>
        HasActiveQuestion && !IsBrowsingEarlierAnswer && !IsGenerating && !IsGeneratingIntent && _answers.Count > 0;

    public void CorrectQuestion(string corrected)
    {
        var clean = corrected.Trim();
        var original = ActiveQuestionLine;
        if (!CanCorrectQuestion || clean.Length == 0 || clean == original) return;
        // The transcript row shows the corrected words too; the saved meeting gets them
        // from the conversation history the engine corrects.
        if (TranscriptItems.LastOrDefault(item => item.IsSpeaker && item.Text.Trim() == original) is { } row) row.Text = clean;
        StreamingQuestion = clean;
        EventBus.Shared.PublishQuestionCorrectionRequested(clean);
    }

    /// <summary>Fixing this line also re-answers it: it is the question behind the answer on screen.</summary>
    public bool FixReanswers(TranscriptItem item) =>
        item.IsSpeaker && CanCorrectQuestion && item.Text.Trim() == ActiveQuestionLine &&
        ReferenceEquals(TranscriptItems.LastOrDefault(row => row.IsSpeaker), item);

    /// <summary>
    /// Fix misheard words on any transcript line (macOS correctTranscriptLine): the question
    /// behind the current answer is answered again; any other line is only corrected, free.
    /// </summary>
    public void CorrectTranscriptLine(TranscriptItem item, string corrected)
    {
        var clean = corrected.Trim();
        var original = item.Text;
        if (clean.Length == 0 || clean == original.Trim()) return;
        if (FixReanswers(item) && CanSendNote)
        {
            CorrectQuestion(clean);
            return;
        }
        ConversationContextManager.Shared.CorrectTurnText(original, clean);
        item.Text = clean;
    }

    /// <summary>With an answer on screen a note steers it; before any answer it is a question.</summary>
    public bool NoteSteersCurrentAnswer => _answers.Count > 0 && !string.IsNullOrWhiteSpace(CurrentResponseText);
    public string AnswerNotePlaceholder => NoteSteersCurrentAnswer
        ? "Ask anything, or tell AI what to change in this answer"
        : "Ask anything about the meeting or your screen";

    /// <summary>A question about a selected screen area (macOS askAboutImage).</summary>
    public void AskAboutImage(string question, string imageBase64)
    {
        if (!CanSendNote) return;
        var clean = question.Trim();
        StreamingQuestion = clean.Length == 0 ? "About the selected area" : clean;
        EventBus.Shared.PublishImageQuestionRequested(clean, imageBase64);
    }
    public bool ShowAnswerNote => (IsListening || _isComposingNote) && !IsBrowsingEarlierAnswer;
    public bool CanSendNote => IsOnline && !IsGenerating && !IsGeneratingIntent && SubscriptionService.Shared.CanStartBillableRequest;

    public void SendNote(string note)
    {
        var clean = note.Trim();
        if (clean.Length == 0 || !CanSendNote) return;
        if (clean.Length > 600) clean = clean[..600];
        if (NoteSteersCurrentAnswer)
        {
            EventBus.Shared.PublishIntentResponseRequested(WindowsResponseManager.NoteIntentPrefix + clean, CurrentResponseText, _variants.ResponseId);
        }
        else
        {
            StreamingQuestion = clean;
            EventBus.Shared.PublishTypedQuestionRequested(clean);
        }
    }

    /// <summary>Ctrl+Alt+N before any answer: open the answer column with just the note field.</summary>
    public void BeginComposingNote()
    {
        if (_isComposingNote) return;
        _isComposingNote = true;
        NotifyResponseChanged();
    }

    public void EndComposingNote()
    {
        if (!_isComposingNote) return;
        _isComposingNote = false;
        NotifyResponseChanged();
    }

    private void NotifyAnswerControls()
    {
        OnPropertyChanged(nameof(IsBrowsingEarlierAnswer));
        OnPropertyChanged(nameof(ShowAnswerPager));
        OnPropertyChanged(nameof(AnswerPositionText));
        OnPropertyChanged(nameof(CanGoToEarlierAnswer));
        OnPropertyChanged(nameof(CanGoToNewerAnswer));
        OnPropertyChanged(nameof(ActiveQuestionLine));
        OnPropertyChanged(nameof(HasActiveQuestion));
        OnPropertyChanged(nameof(CanCorrectQuestion));
        OnPropertyChanged(nameof(NoteSteersCurrentAnswer));
        OnPropertyChanged(nameof(AnswerNotePlaceholder));
        OnPropertyChanged(nameof(ShowAnswerNote));
        OnPropertyChanged(nameof(CanSendNote));
        OnPropertyChanged(nameof(ShowInteractionBubbles));
        OnPropertyChanged(nameof(MeetingActionChips));
        OnPropertyChanged(nameof(ShowInterviewGuidance));
        OnPropertyChanged(nameof(ShowAnswerEmptyState));
        OnPropertyChanged(nameof(AnswerEmptyTitle));
        OnPropertyChanged(nameof(AnswerEmptyDetail));
        OnPropertyChanged(nameof(ShowResponsePanel));
        OnPropertyChanged(nameof(UsesTranscriptTicker));
        NotifyOverlayStateChanged();
        // Stepping between answers changes the text in the answer slot.
        OnPropertyChanged(nameof(CompletedResponseText));
    }
    public ICommand SendFollowUpCommand { get; private set; } = null!;

    private void ToggleOverlayExpanded()
    {
        if (IsExpanded)
        {
            IsExpanded = false;
            return;
        }

        IsExpanded = true;
    }

    private void ToggleBarMinimized()
    {
        if (!IsBarMinimized && IsExpanded)
            IsExpanded = false;

        IsBarMinimized = !IsBarMinimized;
    }

    // ── Reasoning Hints ───────────────────────────────────────

    public ObservableCollection<string> ReasoningHints { get; } = [];

    public bool ShowReasoningHints
    {
        get => _showReasoningHints;
        set => SetField(ref _showReasoningHints, value);
    }

    public bool HasReasoningHints => ReasoningHints.Count > 0;

    // ── Code Panel ────────────────────────────────────────────

    public bool ShowCodePanel
    {
        get => _showCodePanel;
        set
        {
            if (!SetField(ref _showCodePanel, value)) return;
            OnPropertyChanged(nameof(ShowOverlayEmptyState));
        }
    }

    // ── Confidence Coach ──────────────────────────────────────

    public double ConfidenceScore
    {
        get => _confidenceScore;
        set
        {
            if (!SetField(ref _confidenceScore, value)) return;
            OnPropertyChanged(nameof(ShowConfidenceCoach));
            OnPropertyChanged(nameof(ConfidenceColor));
        }
    }

    public string ConfidenceLabel
    {
        get => _confidenceLabel;
        set => SetField(ref _confidenceLabel, value);
    }

    public bool ShowConfidenceCoach => IsListening && ConfidenceScore > 0 && ConfidenceScore < 0.88;

    public bool IsMicrophoneMuted
    {
        get => _isMicrophoneMuted;
        private set
        {
            if (!SetField(ref _isMicrophoneMuted, value)) return;
            OnPropertyChanged(nameof(ShowMicrophoneMuted));
        }
    }

    public bool ShowMicrophoneMuted => IsListening && IsMicrophoneMuted;

    /// <summary>
    /// Live audio has been reaching the app late for about 15 s (macOS
    /// <c>DeviceLagChip</c>). A passive header chip, never a banner: it takes
    /// free header space, so nothing below it shifts mid-meeting.
    /// </summary>
    public bool IsDeviceFallingBehind
    {
        get => _isDeviceFallingBehind;
        private set
        {
            if (!SetField(ref _isDeviceFallingBehind, value)) return;
            OnPropertyChanged(nameof(ShowDeviceFallingBehind));
        }
    }

    public bool ShowDeviceFallingBehind => IsListening && !IsUserPaused && IsDeviceFallingBehind;

    public string DeviceFallingBehindTooltip =>
        "This PC is falling behind on live audio, so captions and answers may arrive late. " +
        "Closing heavy apps helps. If it keeps happening, switch to cloud transcription in Settings › Audio & Models.";

    /// <summary>
    /// The on-device model could not be set up or was paused for memory (macOS
    /// <c>ModelRecoveryNotice</c> in the live overlay): "Retry setup" and
    /// "Download again". Shared with Settings so both cards always agree.
    /// </summary>
    public OfflineModelRecovery OfflineModel => OfflineModelRecovery.Shared;

    public string ConfidenceColor => ConfidenceScore >= 0.75 ? "#34D399" : ConfidenceScore >= 0.5 ? "#FBBF24" : "#F87171";

    // ── Metronome ─────────────────────────────────────────────

    public string MetronomeLabel
    {
        get => _metronomeLabel;
        set => SetField(ref _metronomeLabel, value);
    }

    public bool ShowMetronomeDot
    {
        get => _showMetronomeDot;
        set => SetField(ref _showMetronomeDot, value);
    }

    // ── Interaction Bubbles ───────────────────────────────────

    private void HandleRefinementCreditsChanged(object? sender, PropertyChangedEventArgs e) { OnPropertyChanged(nameof(ShowInteractionBubbles)); NotifyAlternatives(); }

    public bool ShowInteractionBubbles => _answers.IsAtNewest && HasResponse && !IsGenerating && !IsLoadingFollowUps && !IsGeneratingIntent && SubscriptionService.Shared.CanStartBillableRequest;

    private void HandleIntentGenerationState(bool running) => IsGeneratingIntent = running;

    public bool IsGeneratingIntent
    {
        get => _isGeneratingIntent;
        set
        {
            if (!SetField(ref _isGeneratingIntent, value)) return;
            OnPropertyChanged(nameof(ThinkingPhaseText));
            OnPropertyChanged(nameof(ShowInteractionBubbles));
            NotifyAlternatives();
            NotifyAnswerControls();
        }
    }

    // ── Paused State ──────────────────────────────────────────

    public bool IsPausedForCandidate
    {
        get => _isPausedForCandidate;
        set => SetField(ref _isPausedForCandidate, value);
    }

    // ── Command Handlers ─────────────────────────────────────

    private void ToggleListening()
    {
        // macOS parity: the Start/Stop button drives the real capture pipeline.
        // Require auth first (mirrors ControlBarView.toggleMeeting → showAuthGate).
        if (!IsAuthenticated)
        {
            EventBus.Shared.PublishOpenAuthRequested();
            return;
        }

        if (_isMeetingTransitioning)
        {
            return;
        }

        // Ask the App composition root (which owns the MeetingSessionService) to
        // start/stop capture. IsListening is then driven by the SessionEvent
        // (Started/Stopped) in HandleSessionEvent, keeping UI and pipeline in sync.
        var shouldStart = !IsListening;
        // A stray click must not end the interview: the first press only arms.
        if (!shouldStart && !ConfirmStop(StopPointerSettle)) return;
        BeginMeetingToggle(shouldStart);
    }

    private void BeginMeetingToggle(bool shouldStart)
    {
        _isMeetingTransitioning = true;
        OnPropertyChanged(nameof(CanToggleMeeting));
        StatusText = shouldStart ? "Starting…" : "Stopping…";
        EventBus.Shared.PublishMeetingToggleRequested(shouldStart);
    }

    private void RequestClearHistory()
    {
        if (IsListening)
        {
            ShowNewSessionConfirm = true;
            return;
        }
        PerformClearWithUndo();
    }

    private void ConfirmNewSession()
    {
        ShowNewSessionConfirm = false;
        PerformClearWithUndo();
    }

    private void PerformClearWithUndo()
    {
        _undoSnapshot = (
            items: [.. TranscriptItems],
            responses: [.. _answers.Snapshot()],
            question: _streamingQuestion
        );
        _undoQuestionsAnswered = _questionsAnswered;
        _restoreSession = ClearSessionWithUndo?.Invoke();
        ClearHistory();
        ShowUndoToastImpl();
    }

    private void ShowUndoToastImpl()
    {
        _undoTimer?.Stop();
        ShowUndoToast = true;
        _undoTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(5) };
        _undoTimer.Tick += (_, _) =>
        {
            _undoTimer?.Stop();
            _undoTimer = null;
            ShowUndoToast = false;
            _undoSnapshot = null;
            _restoreSession = null;
        };
        _undoTimer.Start();
    }

    private void UndoClear()
    {
        if (_undoSnapshot is not { } snapshot) return;

        _undoTimer?.Stop();
        _undoTimer = null;
        ShowUndoToast = false;
        _undoSnapshot = null;

        _restoreSession?.Invoke();
        _restoreSession = null;
        _questionsAnswered = _undoQuestionsAnswered;
        OnPropertyChanged(nameof(QuestionsAnsweredText));
        OnPropertyChanged(nameof(ShowFooter));
        TranscriptItems.Clear();
        foreach (var item in snapshot.items) TranscriptItems.Add(item);

        _variants.Reset(Guid.Empty, "");
        _alternativesLoading = false; _alternativesError = null; NotifyAlternatives();
        _answers.Restore(snapshot.responses);
        StreamingQuestion = snapshot.question;
        _streamingBuffer = _answers.Count > 0 ? string.Empty : _streamingBuffer;

        ApplyHistoryItem();
        NotifyResponseChanged();
        UpdateFilteredTranscripts();
        OnPropertyChanged(nameof(PinnedCount));
        OnPropertyChanged(nameof(HasPinnedItems));
    }

    public void ResetForAccountChange()
    {
        _undoTimer?.Stop();
        _undoTimer = null;
        _undoSnapshot = null;
        _restoreSession = null;
        ShowUndoToast = false;
        ClearHistory();
    }

    private void ClearHistory()
    {
        _hasShownTranscriptPane = false;
        TranscriptItems.Clear();
        _variants.Reset(Guid.Empty, "");
        _alternativesLoading = false; _alternativesError = null; NotifyAlternatives();
        _answers.Clear();
        _streamingBuffer = string.Empty;
        StreamingQuestion = string.Empty;
        IsGenerating = false;
        IsLoadingFollowUps = false;
        ResetTranscriptPresence();
        FollowUpSuggestions.Clear();
        LatencyText = string.Empty;
        TokenCountText = string.Empty;
        QuestionCategory = "General";
        _questionsAnswered = 0;
        NotifyResponseChanged();
        OnPropertyChanged(nameof(PinnedCount));
        OnPropertyChanged(nameof(HasPinnedItems));
        OnPropertyChanged(nameof(HasFollowUps));
        OnPropertyChanged(nameof(QuestionsAnsweredText));
        OnPropertyChanged(nameof(ShowFooter));
    }

    private void NextResponse()
    {
        if (!_answers.StepNewer()) return;
        ApplyHistoryItem();
    }

    private void PrevResponse()
    {
        if (!_answers.StepEarlier()) return;
        ApplyHistoryItem();
    }

    private void CopyCurrentResponse()
    {
        if (string.IsNullOrWhiteSpace(CurrentResponseText)) return;
        var package = new DataPackage();
        package.SetText(CurrentResponseText);
        Clipboard.SetContent(package);
        StatusText = "Response copied";
    }

    // ── Shortcut feedback and cheat sheet ─────────────────────
    // A global key press has no button to flash, so "Answer copied" is the only sign it worked
    // (macOS ShortcutFeedback). Both the toast and the cheat sheet are drawn inside the overlay,
    // so Stealth Mode hides them with everything else.

    private string _shortcutToastText = string.Empty;
    private string _shortcutToastGlyph = ToastCheckGlyph;
    private DispatcherTimer? _shortcutToastTimer;
    private bool _isCheatSheetOpen;

    private const string ToastCheckGlyph = "\uE73E";

    public string ShortcutToastText => _shortcutToastText;
    public string ShortcutToastGlyph => _shortcutToastGlyph;
    /// <summary>The toast steps aside while the cheat sheet covers the answer.</summary>
    public bool ShowShortcutToast => _shortcutToastText.Length > 0 && !_isCheatSheetOpen;

    public bool IsCheatSheetOpen
    {
        get => _isCheatSheetOpen;
        set
        {
            if (!SetField(ref _isCheatSheetOpen, value)) return;
            // Read on open, so a changed show/hide shortcut is listed as it now is.
            if (value)
            {
                OnPropertyChanged(nameof(ShortcutGroupsLeft));
                OnPropertyChanged(nameof(ShortcutGroupsRight));
            }
            OnPropertyChanged(nameof(ShowShortcutToast));
            OnPropertyChanged(nameof(ShowShortcutHints));
        }
    }

    /// <summary>The same groups Settings lists, from <see cref="ShortcutCatalog"/>.</summary>
    public IReadOnlyList<ShortcutGroup> ShortcutGroups => ShortcutCatalog.Groups();
    /// <summary>Anytime, on-screen and screen-panel shortcuts, the cheat sheet's left column (macOS layout).</summary>
    public IReadOnlyList<ShortcutGroup> ShortcutGroupsLeft => [.. ShortcutGroups.Where(group => !IsRightColumn(group.Scope))];
    public IReadOnlyList<ShortcutGroup> ShortcutGroupsRight => [.. ShortcutGroups.Where(group => IsRightColumn(group.Scope))];
    private static bool IsRightColumn(ShortcutScope scope) => scope is ShortcutScope.Meeting or ShortcutScope.AnswerWriting;

    private bool _isShortcutHintVisible;

    /// <summary>Ctrl+Alt held for a moment: the overlay lists its keys (macOS ShortcutHintState).</summary>
    public bool IsShortcutHintVisible
    {
        get => _isShortcutHintVisible;
        set
        {
            if (!SetField(ref _isShortcutHintVisible, value)) return;
            if (value) OnPropertyChanged(nameof(ShortcutHints));
            OnPropertyChanged(nameof(ShowShortcutHints));
            OnPropertyChanged(nameof(MeetingActionChips));
            OnPropertyChanged(nameof(ShowAlternatesNumber));
            OnPropertyChanged(nameof(AlternatesIconOpacity));
        }
    }

    /// <summary>The strip steps aside while the cheat sheet lists everything.</summary>
    public bool ShowShortcutHints => _isShortcutHintVisible && !_isCheatSheetOpen;

    /// <summary>Read when the strip opens, so it matches what can be done right now.</summary>
    public IReadOnlyList<ShortcutHint> ShortcutHints => ShortcutCatalog.HintStrip(IsListening, IsGenerating || IsGeneratingIntent);

    /// <summary>
    /// Esc while an answer is being written: stop it and keep what streamed as the answer (macOS
    /// stopGenerating). A stopped refine leaves the answer it was reshaping on screen.
    /// </summary>
    public void StopAnswerFromShortcut()
    {
        if (!IsGenerating && !IsGeneratingIntent) return;
        EventBus.Shared.PublishStopAnswerRequested();
        if (IsGenerating)
            HandleResponseComplete(new ResponseCompleteEvent(_activeResponseId, _streamingBuffer.Trim(), QuestionCategory, 0, 0, 0, [], []));
        ShowShortcutFeedback("Answer stopped", "\uE71A");
    }

    public ICommand CloseCheatSheetCommand => new WinUIRelayCommand(() => IsCheatSheetOpen = false);

    public void ShowShortcutFeedback(string text, string glyph = ToastCheckGlyph, double seconds = 2.2)
    {
        _shortcutToastText = text;
        _shortcutToastGlyph = glyph;
        OnPropertyChanged(nameof(ShortcutToastText));
        OnPropertyChanged(nameof(ShortcutToastGlyph));
        OnPropertyChanged(nameof(ShowShortcutToast));
        _shortcutToastTimer?.Stop();
        _shortcutToastTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(seconds) };
        _shortcutToastTimer.Tick += (_, _) =>
        {
            _shortcutToastTimer?.Stop();
            _shortcutToastTimer = null;
            _shortcutToastText = string.Empty;
            OnPropertyChanged(nameof(ShortcutToastText));
            OnPropertyChanged(nameof(ShowShortcutToast));
        };
        _shortcutToastTimer.Start();
    }

    /// <summary>Ctrl+Alt+/: open or close the cheat sheet, with the overlay expanded under it.</summary>
    public void ToggleCheatSheet()
    {
        if (!IsCheatSheetOpen) IsExpanded = true;
        IsCheatSheetOpen = !IsCheatSheetOpen;
    }

    /// <summary>Ctrl+Alt+C: copy the answer without the mouse, so it can be pasted into the meeting chat.</summary>
    public void CopyAnswerFromShortcut()
    {
        if (string.IsNullOrWhiteSpace(CurrentResponseText))
        {
            ShowShortcutFeedback("No answer to copy yet", "\uE8C8");
            return;
        }
        CopyCurrentResponse();
        ShowShortcutFeedback("Answer copied");
    }

    /// <summary>Ctrl+Alt+L: pause or resume listening, as the Pause button does.</summary>
    public void TogglePauseFromShortcut()
    {
        if (!CanPauseMeeting) return;
        var wasPaused = IsUserPaused;
        TogglePauseCommand.Execute(null);
        if (wasPaused) ShowShortcutFeedback("Listening again", "\uE768");
        else ShowShortcutFeedback($"Paused · {ShortcutCatalog.Label("pause")} to resume", "\uE769");
    }

    /// <summary>Ctrl+Alt+B: key points instead of full answers. Same setting as the Glance button and Settings.</summary>
    public void ToggleGlanceFromShortcut()
    {
        LiveAssist.IsGlanceMode = !LiveAssist.IsGlanceMode;
        ShowShortcutFeedback(LiveAssist.IsGlanceMode ? "Glance mode on · key points only" : "Glance mode off", "\uE8FD");
    }

    private void ToggleSearch()
    {
        IsSearching = !IsSearching;
        if (!IsSearching) SearchQuery = string.Empty;
    }

    private void ApplyHistoryItem()
    {
        if (_answers.Current is not { } item) return;
        QuestionCategory = item.Category;
        LatencyText = $"{item.LatencyMs:F0} ms";
        TokenCountText = $"{item.EstimatedTokens} tokens";
        NotifyResponseChanged();
    }

    // ── Meeting Timer ────────────────────────────────────────

    private void StartMeetingTimer()
    {
        _meetingStartTime = DateTime.Now;
        // macOS MeetingElapsedLabel.formatted uses "%02d:%02d" — zero-padded minutes, so the
        // label does not change width as it ticks past 9:59 and shove the bar's layout.
        MeetingDuration = "00:00";
        _meetingTimer?.Stop();
        _meetingTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        _meetingTimer.Tick += (_, _) =>
        {
            var elapsed = DateTime.Now - _meetingStartTime;
            MeetingDuration = elapsed.TotalHours >= 1
                ? $"{(int)elapsed.TotalHours}:{elapsed.Minutes:D2}:{elapsed.Seconds:D2}"
                : $"{elapsed.Minutes:D2}:{elapsed.Seconds:D2}";
        };
        _meetingTimer.Start();
    }

    private void StopMeetingTimer()
    {
        _meetingTimer?.Stop();
        _meetingTimer = null;
    }

    private void StartSilenceTimer()
    {
        StopSilenceTimer();
        _lastSpeechActivityUtc = DateTime.UtcNow;
        IsProlongedSilence = false;
        _silenceTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        _silenceTimer.Tick += HandleSilenceTimerTick;
        _silenceTimer.Start();
    }

    private void StopSilenceTimer()
    {
        if (_silenceTimer is not null)
        {
            _silenceTimer.Tick -= HandleSilenceTimerTick;
            _silenceTimer.Stop();
            _silenceTimer = null;
        }
        IsProlongedSilence = false;
        IsLoadingFollowUps = false;
        ReplaceFollowUpSuggestions([]);
    }

    private void HandleSilenceTimerTick(object? sender, object e)
    {
        var gate = new SilenceGateContext(
            IsListening,
            IsSpeechDetected || _isSpeakerSpeechActive,
            IsProlongedSilence,
            (DateTime.UtcNow - _lastSpeechActivityUtc).TotalSeconds);
        if (!ShouldEnterProlongedSilence(gate))
        {
            return;
        }

        IsProlongedSilence = true;
        bool hasCandidateParticipation = TranscriptItems.Any(item => item.Speaker == SpeakerLabel.Candidate);
        if (!hasCandidateParticipation)
        {
            return;
        }
        IsLoadingFollowUps = true;
        ReplaceFollowUpSuggestions([]);
        EventBus.Shared.PublishSilenceSuggestionsRequested();
    }

    internal static bool ShouldEnterProlongedSilence(SilenceGateContext context) =>
        context.IsListening &&
        !context.IsSpeechActive &&
        !context.IsAlreadyProlonged &&
        context.ElapsedSilenceSeconds > AppConfig.ProlongedSilenceSeconds;

    private bool IsSilenceCoachIdle =>
        !IsProlongedSilence &&
        !IsLoadingFollowUps &&
        FollowUpSuggestions.Count == 0;

    private void MarkSpeechActivity()
    {
        _lastSpeechActivityUtc = DateTime.UtcNow;
        if (IsSilenceCoachIdle)
        {
            return;
        }
        IsProlongedSilence = false;
        IsLoadingFollowUps = false;
        ReplaceFollowUpSuggestions([]);
    }

    // ── EventBus Handlers ────────────────────────────────────

    private readonly TranscriptLedger _ledger;

    private void HandleSpeakerLabel(Guid id, string name, bool allVoice) => _ledger.NameSpeaker(id, name, allVoice);

    /// <summary>macOS shows one bubble per merged turn: the continuing line folds into the earlier bubble.</summary>
    private void HandleTurnContinued(Guid continuedId, Guid incomingId, string text) =>
        _ledger.ContinueTurn(continuedId, incomingId, text);

    /// <summary>The speaker's echo was cut from the user's committed line: show what is left.</summary>
    private void HandleTurnTextReplaced(Guid turnId, string text) => _ledger.ReplaceText(turnId, text);

    /// <summary>Repeats of the speaker's last line stay off the transcript.</summary>
    private void HandleTurnDropped(Guid turnId) => _ledger.DropTurn(turnId);

    private void HandleTranscription(TranscriptionEvent evt)
    {
        MarkSpeechActivity();
        var outcome = _ledger.Commit(
            new CommittedLine(evt.Text, evt.Speaker, evt.TurnId, evt.SpeakerIdentityId,
                evt.Source == TranscriptSource.MicrophoneOnly, evt.AudioStartedAt),
            id => ConversationContextManager.Shared.History.FirstOrDefault(t => t.Id == id)?.Text);
        if (outcome != LedgerOutcome.Added)
        {
            // A repeat or a continuation: no bubble, but the line still counts as heard.
            if (evt.Speaker == SpeakerLabel.Interviewer) _speakerPresence.Commit(evt.Text, evt.AudioStartedAt);
            else _candidatePresence.Commit(evt.Text, evt.AudioStartedAt);
            PublishTranscriptPresence();
            return;
        }

        if (evt.Speaker == SpeakerLabel.Candidate)
        {
            _candidatePresence.Commit(evt.Text, evt.AudioStartedAt);
            // The turn is over; the next one is paced from its own start.
            _voiceDelivery.Reset();
            UpdateVoiceDeliveryIndicator();
        }
        else if (evt.Speaker == SpeakerLabel.Interviewer)
        {
            StreamingQuestion = evt.Text;
            _speakerPresence.Commit(evt.Text, evt.AudioStartedAt);
        }
        PublishTranscriptPresence();

        StatusText = evt.Speaker == SpeakerLabel.Interviewer ? "Generating response..." : "Listening...";
    }

    private void HandlePartialTranscription(PartialTranscriptionEvent evt)
    {
        if (!string.IsNullOrWhiteSpace(evt.Text)) MarkSpeechActivity();
        if (evt.Speaker == SpeakerLabel.Interviewer)
            _speakerPresence.Update(evt.Text, _isSpeakerSpeechActive || IsSpeakerTranscribing || IsSpeakerCloudTranscribing, DateTimeOffset.UtcNow);
        else if (evt.Speaker == SpeakerLabel.Candidate)
        {
            _candidatePresence.Update(evt.Text, IsSpeechDetected || IsCandidateTranscribing || IsCandidateCloudTranscribing, DateTimeOffset.UtcNow);
            if (!string.IsNullOrWhiteSpace(evt.Text) && IsListening && !IsUserPaused)
            {
                _voiceDelivery.RecordDraft(evt.Text, DateTime.UtcNow);
                UpdateVoiceDeliveryIndicator();
            }
        }
        PublishTranscriptPresence();
    }

    // ── Speaking metronome (macOS voiceDeliveryState) ────────

    private readonly VoiceDeliveryMonitor _voiceDelivery = new();

    private void HandleAudioPitch(float pitch)
    {
        if (!IsListening || IsUserPaused || !IsSpeechDetected)
        {
            _voiceDelivery.Suspend();
        }
        else
        {
            _voiceDelivery.RecordPitch(pitch, DateTime.UtcNow);
        }
        UpdateVoiceDeliveryIndicator();
    }

    /// <summary>
    /// Shown only while the candidate is speaking and something is off, like the
    /// macOS indicator; "pace: good" is never displayed.
    /// </summary>
    private void UpdateVoiceDeliveryIndicator()
    {
        var state = _voiceDelivery.State;
        // Not tied to the voice detector: it flipped every second or two and
        // reflowed the status row each time (macOS shownDelivery).
        bool show = AppPreferences.Shared.MetronomeEnabled && IsListening && !IsUserPaused &&
                    state != VoiceDeliveryState.Good;
        string cue = show ? state switch
        {
            VoiceDeliveryState.TooFast => "SLOW DOWN",
            VoiceDeliveryState.Monotone => "VARY TONE",
            _ => string.Empty,
        } : string.Empty;
        SteadyDeliveryCue(cue);
    }

    private string _pendingDeliveryCue = string.Empty;
    private DispatcherTimer? _deliveryCueTimer;

    /// <summary>A cue must hold for a second to appear and a second and a half to go.</summary>
    private void SteadyDeliveryCue(string cue)
    {
        string shown = ShowMetronomeDot ? MetronomeLabel : string.Empty;
        if (cue == shown) { _deliveryCueTimer?.Stop(); _pendingDeliveryCue = cue; return; }
        if (cue == _pendingDeliveryCue && _deliveryCueTimer?.IsEnabled == true) return;
        _pendingDeliveryCue = cue;
        _deliveryCueTimer ??= new DispatcherTimer();
        _deliveryCueTimer.Stop();
        _deliveryCueTimer.Interval = TimeSpan.FromSeconds(cue.Length == 0 ? 1.5 : 1.0);
        _deliveryCueTimer.Tick -= ApplyDeliveryCue;
        _deliveryCueTimer.Tick += ApplyDeliveryCue;
        _deliveryCueTimer.Start();
    }

    private void ApplyDeliveryCue(object? sender, object e)
    {
        _deliveryCueTimer?.Stop();
        if (_pendingDeliveryCue.Length > 0) MetronomeLabel = _pendingDeliveryCue;
        ShowMetronomeDot = _pendingDeliveryCue.Length > 0;
    }

    private void HandleTranscriptionState(TranscriptionStateEvent evt)
    {
        if (evt.Speaker == SpeakerLabel.Interviewer)
        {
            IsSpeakerTranscribing = evt.IsTranscribing;
            IsSpeakerCloudTranscribing = evt.IsCloudProcessing;
        }
        else
        {
            IsCandidateTranscribing = evt.IsTranscribing;
            IsCandidateCloudTranscribing = evt.IsCloudProcessing;
        }
        OnPropertyChanged(nameof(ShowSpeakerLiveBubble));
        OnPropertyChanged(nameof(ShowCandidateLiveBubble));
        RefreshTranscriptActivity();
    }

    private void RefreshTranscriptActivity()
    {
        var now = DateTimeOffset.UtcNow;
        _candidatePresence.Update(string.Empty, IsSpeechDetected || IsCandidateTranscribing || IsCandidateCloudTranscribing, now);
        _speakerPresence.Update(string.Empty, _isSpeakerSpeechActive || IsSpeakerTranscribing || IsSpeakerCloudTranscribing, now);
        PublishTranscriptPresence();
    }

    private TranscriptItem? _liveTailItem;

    private void PublishTranscriptPresence()
    {
        CandidatePartialTranscript = _candidatePresence.Text;
        // macOS speakerContinuationID: a speaker line that starts within the merge
        // window of their last commit, with no one in between, streams inside that
        // bubble. The merge then changes nothing on screen.
        var tailItem = SpeakerContinuationItem();
        if (_liveTailItem is { } previous && previous != tailItem) previous.LiveTail = null;
        _liveTailItem = tailItem;
        if (tailItem is not null) tailItem.LiveTail = _speakerPresence.Text;
        SpeakerPartialTranscript = tailItem is null ? _speakerPresence.Text : string.Empty;
        // A continued line changes only the item's tail, which no other property reports.
        if (tailItem is not null) OnPropertyChanged(nameof(TranscriptTicker));
        if (_candidatePresence.IsPendingHide || _speakerPresence.IsPendingHide)
        {
            if (_presenceTimer is null)
            {
                _presenceTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(50) };
                _presenceTimer.Tick += HandlePresenceTick;
            }
            _presenceTimer.Start();
        }
        else _presenceTimer?.Stop();
    }

    private TranscriptItem? SpeakerContinuationItem()
    {
        if (!_speakerPresence.IsVisible) return null;
        if (ConversationContextManager.Shared.ContinuableTurn("interviewer") is not { } target) return null;
        if (_speakerPresence.StartedAt.UtcDateTime - target.AddedAt > TimeSpan.FromSeconds(TurnContinuationPolicy.MaxOnsetAfterCommit))
            return null;
        var last = TranscriptItems.LastOrDefault();
        return last is not null && last.TurnId == target.Id ? last : null;
    }

    private void HandlePresenceTick(object? sender, object e)
    {
        var now = DateTimeOffset.UtcNow;
        _candidatePresence.Tick(now);
        _speakerPresence.Tick(now);
        PublishTranscriptPresence();
    }

    private void ResetTranscriptPresence()
    {
        _presenceTimer?.Stop();
        _candidatePresence.Reset();
        _speakerPresence.Reset();
        CandidatePartialTranscript = SpeakerPartialTranscript = string.Empty;
        IsCandidateTranscribing = IsSpeakerTranscribing = false;
        IsCandidateCloudTranscribing = IsSpeakerCloudTranscribing = false;
        _isSpeakerSpeechActive = false;
    }

    private void HandleResponseStarted(Guid responseId)
    {
        _variants.Reset(Guid.Empty, ""); _alternativesLoading = false; _alternativesError = null; NotifyAlternatives();
        _activeResponseId = responseId;
        _streamingBuffer = string.Empty;
        ReplaceFollowUpSuggestions([]);
        IsLoadingFollowUps = false;
        IsGenerating = true;
        ErrorMessage = string.Empty;
        CanRetryLastResponse = false;
        StatusText = "Generating response...";
        NotifyResponseChanged();
    }

    private void HandleResponseStreamText(string previewText)
    {
        // macOS setStreamingText: the whole normalized answer so far replaces the
        // buffer; raw deltas would show **bold** markers and list bullets.
        _streamingBuffer = previewText;
        OnPropertyChanged(nameof(CurrentResponseText));
        OnPropertyChanged(nameof(ActiveStreamingBuffer));
        OnPropertyChanged(nameof(HasResponse));
        OnPropertyChanged(nameof(ShowFooter));
    }

    private void HandleResponseComplete(ResponseCompleteEvent evt)
    {
        if (string.IsNullOrWhiteSpace(evt.FullText))
        {
            _streamingBuffer = string.Empty;
            IsGenerating = false;
            NotifyResponseChanged();
            OnPropertyChanged(nameof(ActiveStreamingBuffer));
            OnPropertyChanged(nameof(CompletedResponseText));
            return;
        }
        _activeResponseId = evt.ResponseId;
        // A refinement replaces the answer it reshapes and keeps that answer's question.
        var refinedQuestion = evt.IsRefinement ? _answers.Latest?.Question : null;
        var primaryResponse = new ResponseHistoryItem
        {
            Text = evt.FullText,
            Question = refinedQuestion ?? ActiveQuestionLine,
            Category = evt.QuestionCategory,
            LatencyMs = evt.LatencyMs,
            EstimatedTokens = evt.EstimatedOutputTokens
        };
        _answers.Record(primaryResponse, replacesLatest: evt.IsRefinement || evt.ReplacesPrevious);
        _answerShownAt = DateTime.UtcNow;

        _variants.Reset(evt.ResponseId, evt.FullText, evt.AlternativeTexts);
        _alternativesLoading = false; _alternativesError = null;
        NotifyAlternatives();

        _streamingBuffer = string.Empty;
        IsGenerating = false;
        _isComposingNote = false;
        CanRetryLastResponse = false;
        QuestionCategory = evt.QuestionCategory;
        LatencyText = $"{evt.LatencyMs:F0} ms";
        TokenCountText = $"{evt.EstimatedOutputTokens} tokens";
        ModelName = AppPreferences.Shared.SelectedModel;
        StatusText = "Listening...";
        if (!evt.IsRefinement && !evt.ReplacesPrevious) _questionsAnswered++;
        IsLoadingFollowUps = false;

        NotifyResponseChanged();
        OnPropertyChanged(nameof(CompletedResponseText));
        OnPropertyChanged(nameof(ActiveStreamingBuffer));
        OnPropertyChanged(nameof(ShowInteractionBubbles));
        ReplaceFollowUpSuggestions([]);
        OnPropertyChanged(nameof(QuestionsAnsweredText));
        OnPropertyChanged(nameof(ShowFooter));

        // Populate reasoning hints if available
        ReasoningHints.Clear();
        if (evt.ReasoningHints is { Count: > 0 })
        {
            foreach (var hint in evt.ReasoningHints)
                ReasoningHints.Add(hint);
        }
        OnPropertyChanged(nameof(HasReasoningHints));
    }

    private void HandleFollowUpSuggestionsUpdated(FollowUpSuggestionsEvent evt)
    {
        if (evt.ResponseId != _activeResponseId) return;
        if (!IsProlongedSilence) return;
        IsLoadingFollowUps = false;
        ReplaceFollowUpSuggestions(evt.Suggestions);
    }

    private void HandleSilenceSuggestionsUpdated(SilenceSuggestionsEvent evt)
    {
        if (!IsProlongedSilence) return;
        IsLoadingFollowUps = false;
        ReplaceFollowUpSuggestions(evt.Suggestions);
    }

    private void HandleSpeechDetection(SpeechDetectionEvent evt)
    {
        if (evt.Speaker == SpeakerLabel.Candidate)
        {
            IsSpeechDetected = evt.IsSpeechActive;
            if (evt.IsSpeechActive) MarkSpeechActivity();
            else _voiceDelivery.Suspend();
            UpdateVoiceDeliveryIndicator();
            RefreshTranscriptActivity();
            return;
        }

        if (evt.Speaker != SpeakerLabel.Interviewer)
        {
            return;
        }

        var wasActive = _isSpeakerSpeechActive;
        _isSpeakerSpeechActive = evt.IsSpeechActive;
        if (wasActive != _isSpeakerSpeechActive)
            OnPropertyChanged(nameof(ShowCandidateLiveBubble));
        if (evt.IsSpeechActive) MarkSpeechActivity();
        RefreshTranscriptActivity();
    }

    private void HandleError(ErrorEvent evt)
    {
        IsGenerating = false;
        _streamingBuffer = string.Empty;
        NotifyResponseChanged();
        OnPropertyChanged(nameof(ActiveStreamingBuffer));
        OnPropertyChanged(nameof(CompletedResponseText));
        IsLoadingFollowUps = false;
        var message = evt.Exception is null ? evt.Message : ErrorPresentation.Message(evt.Exception,
            evt.Source == "STT" ? "Transcription stopped. Check your audio device and Audio & Models settings, then retry." : "Couldn’t complete this action. Check your connection and try again.");
        StatusText = "Needs attention";
        WarningMessage = string.Empty;
        ErrorMessage = message;
        CanRetryLastResponse = string.Equals(evt.Source, "AI", StringComparison.Ordinal);
    }

    private void HandleWarning(WarningEvent evt)
    {
        if (HasError)
        {
            return;
        }
        // The meeting top-up bar already says this and holds the fix.
        if (evt.Message == MeetingCreditStages.CaptionsStoppedWarning
            && MeetingFlow.WinUI.Controls.MeetingTopUpBar.ShouldOffer)
        {
            return;
        }
        WarningMessage = evt.Message;
    }

    private void HandleSessionEvent(SessionEvent evt)
    {
        _isPauseTransitioning = false;
        _isMeetingTransitioning = false;
        OnPropertyChanged(nameof(CanToggleMeeting));

        // Pace and tone are per speaking turn; no lifecycle change carries one over.
        _voiceDelivery.Reset();

        switch (evt.Type)
        {
            case SessionEventType.Started:
                IsUserPaused = false;
                ResetTranscriptPresence();
                DismissReport();
                IsListening = true;
                IsExpanded = true;
                StatusText = "Listening...";
                ErrorMessage = string.Empty;
                CanRetryLastResponse = false;
                StartSilenceTimer();
                IsMicrophoneMuted = MicrophoneMuteMonitor.Shared.IsMuted;
                break;
            case SessionEventType.Stopped:
                IsUserPaused = false;
                IsListening = false;
                IsGenerating = false;
                IsLoadingFollowUps = false;
                IsSpeechDetected = false;
                ResetTranscriptPresence();
                StatusText = "Stopped";
                StopSilenceTimer();
                IsMicrophoneMuted = false;
                break;
            case SessionEventType.Paused:
                IsUserPaused = true;
                IsSpeechDetected = false;
                ResetTranscriptPresence();
                StopSilenceTimer();
                break;
            case SessionEventType.Resumed:
                IsUserPaused = false;
                StartSilenceTimer();
                break;
            case SessionEventType.Cleared:
                ResetTranscriptPresence();
                IsLoadingFollowUps = false;
                StatusText = "New session";
                ErrorMessage = string.Empty;
                StopSilenceTimer();
                break;
        }

        UpdateVoiceDeliveryIndicator();
        OnPropertyChanged(nameof(QuestionsAnsweredText));
        OnPropertyChanged(nameof(ShowFooter));
        OnPropertyChanged(nameof(CanPauseMeeting));
    }

    /// <summary>The lane that fell back streams again, so its banner is no longer true.</summary>
    private void HandleLiveTranscriptionRestored()
    {
        if (FluxReconnectPolicy.IsLaneFallbackWarning(WarningMessage)) WarningMessage = string.Empty;
    }

    private void HandleNetworkStatusChanged(bool isOnline)
    {
        _isOnline = isOnline;
        // Say plainly that the connection is the problem, and take it back down
        // when the connection returns. An error already on screen keeps priority.
        if (!isOnline && IsListening && !HasError)
            WarningMessage = ConnectivityNotices.OfflineWarningFor(WindowsSpeechPipeline.AnyLaneUsesCloudTranscription);
        else if (isOnline && ConnectivityNotices.IsOfflineWarning(WarningMessage))
            WarningMessage = string.Empty;
        NotifyAlternatives();
        OnPropertyChanged(nameof(IsOnline));
        OnPropertyChanged(nameof(StatusHeadline));
        OnPropertyChanged(nameof(StatusSupportingText));
        NotifyStatusPresentationChanged();
    }

    // ── Helpers ──────────────────────────────────────────────

    private void ReplaceFollowUpSuggestions(IEnumerable<string> suggestions)
    {
        FollowUpSuggestions.Clear();
        foreach (var suggestion in suggestions) FollowUpSuggestions.Add(suggestion);
        OnPropertyChanged(nameof(HasFollowUps));
        OnPropertyChanged(nameof(ShowFollowUpSection));
    }

    private void NotifyResponseChanged()
    {
        NotifyAlternatives();
        LiveAssist.UpdateDisplayedResponse(CurrentResponseText);
        OnPropertyChanged(nameof(CurrentResponseText));
        OnPropertyChanged(nameof(HasResponse));
        OnPropertyChanged(nameof(ShowFooter));
        OnPropertyChanged(nameof(ShowResponsePanel));
        OnPropertyChanged(nameof(UsesTranscriptTicker));
        OnPropertyChanged(nameof(ShowTranscriptPanel));
        OnPropertyChanged(nameof(ShowContentDivider));
        OnPropertyChanged(nameof(ShowOverlayEmptyState));
        OnPropertyChanged(nameof(TranscriptPanelColumnSpan));
        OnPropertyChanged(nameof(ResponsePanelColumn));
        OnPropertyChanged(nameof(ResponsePanelColumnSpan));
        OnPropertyChanged(nameof(HasMultipleResponses));
        OnPropertyChanged(nameof(EarlierResponses));
        OnPropertyChanged(nameof(HasEarlierResponses));
        OnPropertyChanged(nameof(ResponseIndexText));
        NotifyAnswerControls();
        NotifyOverlayStateChanged();
    }

    private void NotifyOverlayStateChanged()
    {
        if (HasTranscriptContent) _hasShownTranscriptPane = true;
        OnPropertyChanged(nameof(HasTranscriptContent));
        OnPropertyChanged(nameof(ShowEmptyState));
        OnPropertyChanged(nameof(ShowTranscriptPanel));
        OnPropertyChanged(nameof(ShowContentDivider));
        OnPropertyChanged(nameof(ShowOverlayEmptyState));
        OnPropertyChanged(nameof(TranscriptPanelColumnSpan));
        OnPropertyChanged(nameof(ResponsePanelColumn));
        OnPropertyChanged(nameof(ResponsePanelColumnSpan));
        OnPropertyChanged(nameof(OrbState));
        OnPropertyChanged(nameof(TranscriptTicker));
    }

    private void NotifyStatusPresentationChanged()
    {
        OnPropertyChanged(nameof(StatusLabel));
        OnPropertyChanged(nameof(StatusGlyph));
        OnPropertyChanged(nameof(StatusAccentBrush));
        OnPropertyChanged(nameof(StatusTextBrush));
        NotifyPopoverRowsChanged();
    }

    public void RefreshThemePresentation() => NotifyStatusPresentationChanged();

    private static SolidColorBrush Brush(byte a, byte r, byte g, byte b) =>
        new(Color.FromArgb(a, r, g, b));

    private void HandleTranscriptItemsChanged(object? sender, NotifyCollectionChangedEventArgs e)
    {
        UpdateFilteredTranscripts();
        NotifyOverlayStateChanged();
    }

    private void UpdateFilteredTranscripts()
    {
        FilteredTranscriptItems.Clear();
        // Newest first everywhere, aligned with the current AI answer. Search and
        // pinned views used to switch to oldest first, so opening search turned
        // the transcript upside down.
        var items = TranscriptItems.Reverse();
        foreach (var item in items)
        {
            if (TranscriptFilterPolicy.Includes(item, SearchQuery, IsShowingOnlyPinned))
                FilteredTranscriptItems.Add(item);
        }
        OnPropertyChanged(nameof(SearchMatchText));
    }

    /// "3 lines" / "No matches" beside the search field (macOS parity).
    public string SearchMatchText
    {
        get
        {
            if (!IsSearching || string.IsNullOrWhiteSpace(SearchQuery)) return string.Empty;
            var count = TranscriptItems.Count(item =>
                item.Text.IndexOf(SearchQuery, StringComparison.OrdinalIgnoreCase) >= 0);
            return count == 0 ? "No matches" : $"{count} {(count == 1 ? "line" : "lines")}";
        }
    }

    private static string MapLanguageCode(string languageName) => OverlayLanguageCodes.ForName(languageName);

    // ── INotifyPropertyChanged ───────────────────────────────

    private void OnPropertyChanged([CallerMemberName] string? name = null)
    {
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
        if (name == nameof(ActiveStreamingBuffer)) PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(IsThinking)));
        if (name is nameof(HasResponse) or nameof(HasTranscriptContent)) PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(CanClearSession)));
    }

    private bool SetField<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return false;
        field = value;
        OnPropertyChanged(name);
        return true;
    }

    // ── Cleanup ──────────────────────────────────────────────

    public void Dispose()
    {
        _undoTimer?.Stop();
        _shortcutToastTimer?.Stop();
        _restoreSession = null;
        ClearSessionWithUndo = null;
        _thinkingTimer?.Stop();
        ResetTranscriptPresence();
        if (_presenceTimer is not null) _presenceTimer.Tick -= HandlePresenceTick;
        StopMeetingTimer();
        StopSilenceTimer();
        EventBus.Shared.OnTranscriptionComplete -= HandleTranscription;
        EventBus.Shared.OnSpeakerLabelChanged -= HandleSpeakerLabel;
        EventBus.Shared.OnPartialTranscription -= HandlePartialTranscription;
        ConversationContextManager.Shared.TurnContinued -= HandleTurnContinued;
        ConversationContextManager.Shared.TurnDropped -= HandleTurnDropped;
        ConversationContextManager.Shared.TurnTextReplaced -= HandleTurnTextReplaced;
        EventBus.Shared.OnTranscriptionState -= HandleTranscriptionState;
        EventBus.Shared.OnResponseStreamText -= HandleResponseStreamText;
        EventBus.Shared.OnResponseComplete -= HandleResponseComplete;
        EventBus.Shared.OnAlternativesUpdated -= HandleAlternativesUpdated;
        EventBus.Shared.OnIntentGenerationStateChanged -= HandleIntentGenerationState;
        EventBus.Shared.OnFollowUpSuggestionsUpdated -= HandleFollowUpSuggestionsUpdated;
        EventBus.Shared.OnSilenceSuggestionsUpdated -= HandleSilenceSuggestionsUpdated;
        EventBus.Shared.OnResponseGenerationStarted -= HandleResponseStarted;
        EventBus.Shared.OnSpeechDetection -= HandleSpeechDetection;
        EventBus.Shared.OnError -= HandleError;
        EventBus.Shared.OnWarning -= HandleWarning;
        EventBus.Shared.OnLiveTranscriptionRestored -= HandleLiveTranscriptionRestored;
        EventBus.Shared.OnSessionEvent -= HandleSessionEvent;
        CalendarReminderCenter.Shared.Changed -= HandleReminderChanged;
        CallDetectionCenter.Shared.Changed -= HandleCallChanged;
        EventBus.Shared.OnSystemAudioStateChanged -= NotifyPopoverRowsChanged;
        EventBus.Shared.OnNetworkStatusChanged -= HandleNetworkStatusChanged;
        EventBus.Shared.OnMeetingReportReady -= PresentReport;
        EventBus.Shared.OnMeetingInsightsChanged -= ApplyInsightsUpdate;
        EventBus.Shared.OnAudioPitchReady -= HandleAudioPitch;
        AppPreferences.Shared.PropertyChanged -= HandlePreferencesChanged;
        SupabaseService.Shared.PropertyChanged -= HandleAuthStateChanged;
        TranscriptItems.CollectionChanged -= HandleTranscriptItemsChanged;
        MicrophoneMuteMonitor.Shared.MuteChanged -= HandleMicrophoneMuteChanged;
        PipelineLagState.Shared.Changed -= HandlePipelineLagChanged;
        LiveAssist.PropertyChanged -= HandleLiveAssistChanged;
        SubscriptionService.Shared.PropertyChanged -= HandleRefinementCreditsChanged;
    }

    private void HandleMicrophoneMuteChanged(bool muted)
    {
        IsMicrophoneMuted = muted;
    }

    // Raised on an audio worker thread, and only when the verdict flips.
    private void HandlePipelineLagChanged(bool fallingBehind) =>
        EventBus.DispatchUI(() => IsDeviceFallingBehind = fallingBehind);

}

/// <summary>A refine chip as drawn: its label plus the number Ctrl+Alt runs it with.</summary>
public sealed record MeetingActionChip(string Key, string Label, string Number, string ToolTip, bool Revealed = false)
{
    public bool HasNumber => Number.Length > 0;
    /// <summary>The number shows only while Ctrl+Alt is held; its slot is kept either way.</summary>
    public double NumberOpacity => Revealed ? 1 : 0;

    public static MeetingActionChip For(MeetingAction action, int index, bool numbered, bool revealed = false) =>
        numbered
            ? new(action.Key, action.Label, (index + 1).ToString(), $"{action.Label} (Ctrl+Alt+{index + 1})", revealed)
            : new(action.Key, action.Label, string.Empty, action.Label);
}
