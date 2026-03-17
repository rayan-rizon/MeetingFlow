using System;
using System.Collections.Generic;
using System.Collections.Specialized;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Windows;
using System.Windows.Input;
using System.Windows.Threading;
using MeetingFlow.Windows.Controls;
using MeetingFlow.Windows.Services;

namespace MeetingFlow.Windows.ViewModels;

/// <summary>
/// ViewModel for the unified Windows overlay.
/// Handles compact/expanded presentation, transcript state, streamed responses,
/// follow-ups, footer metadata, and auth-aware session controls.
/// </summary>
public sealed class OverlayViewModel : INotifyPropertyChanged, IDisposable
{
    private readonly MeetingSessionService _session;
    private readonly List<ResponseHistoryItem> _responseHistory = [];
    private int _currentResponseIndex = -1;
    private string _streamingBuffer = string.Empty;
    private string _candidatePartialTranscript = string.Empty;
    private string _speakerPartialTranscript = string.Empty;
    private bool _isCandidateTranscribing;
    private bool _isSpeakerTranscribing;
    private bool _isCandidateCloudTranscribing;
    private bool _isSpeakerCloudTranscribing;
    private string _questionCategory = "General";
    private double _responseConfidence = 85;
    private string _modelName = AppPreferences.Shared.SelectedModel;
    private string _latencyText = string.Empty;
    private string _tokenCountText = string.Empty;
    private string _statusText = SupabaseService.Shared.IsAuthenticated ? "Ready" : "Sign in to start an interview";
    private bool _isListening;
    private bool _isSpeechDetected;
    private bool _isGenerating;
    private bool _isLoadingFollowUps;
    private bool _isOnline = true;
    private bool _isExpanded = AppPreferences.Shared.OverlayExpanded;
    private bool _isSettingsPopupOpen;
    private string _searchQuery = string.Empty;
    private bool _isSearching = false;
    private Guid _activeResponseId = Guid.Empty;
    private string _errorMessage = string.Empty;
    private bool _focusMode = AppPreferences.Shared.FocusMode;
    private bool _showNewSessionConfirm;
    private bool _isShowingOnlyPinned;
    private string _streamingQuestion = string.Empty;
    private bool _showUndoToast;
    private DispatcherTimer? _undoTimer;
    private (List<TranscriptItem> items, List<ResponseHistoryItem> responses, string question)? _undoSnapshot;
    private string _meetingDuration = string.Empty;
    private DateTime _meetingStartTime;
    private DispatcherTimer? _meetingTimer;
    private string _usageRemainingText = string.Empty;

    public OverlayViewModel(MeetingSessionService session)
    {
        _session = session;

        ToggleListeningCommand = new RelayCommand(ToggleListening);
        ClearHistoryCommand = new RelayCommand(RequestClearHistory);
        ConfirmNewSessionCommand = new RelayCommand(ConfirmNewSession);
        CancelNewSessionCommand = new RelayCommand(() => ShowNewSessionConfirm = false);
        UndoClearCommand = new RelayCommand(UndoClear);
        NextResponseCommand = new RelayCommand(NextResponse, () => _currentResponseIndex < _responseHistory.Count - 1);
        PrevResponseCommand = new RelayCommand(PrevResponse, () => _currentResponseIndex > 0);
        ToggleExpandedCommand = new RelayCommand(() => IsExpanded = !IsExpanded);
        CopyResponseCommand = new RelayCommand(CopyCurrentResponse);
        ToggleSettingsPopupCommand = new RelayCommand(() => IsSettingsPopupOpen = !IsSettingsPopupOpen);
        OpenFullSettingsCommand = new RelayCommand(() =>
        {
            IsSettingsPopupOpen = false;
            if (Application.Current is App app)
            {
                app.OpenSettingsWindow(SettingsViewModel.AudioTabIndex);
            }
        });
        QuitAppCommand = new RelayCommand(() => Application.Current.Shutdown());
        SignInCommand = new RelayCommand(() =>
        {
            IsSettingsPopupOpen = false;
            if (Application.Current is App app)
            {
                app.ShowAuthWindow();
            }
        });
        SignOutCommand = new RelayCommand(async () =>
        {
            await SupabaseService.Shared.SignOutAsync();
            IsSettingsPopupOpen = false;
        });
        TogglePinCommand = new RelayCommand(obj =>
        {
            if (obj is TranscriptItem item)
            {
                item.IsPinned = !item.IsPinned;
                if (!item.IsPinned && PinnedCount == 0)
                {
                    IsShowingOnlyPinned = false;
                }
                UpdateFilteredTranscripts();
                OnPropertyChanged(nameof(PinnedCount));
                OnPropertyChanged(nameof(HasPinnedItems));
                SyncPinnedTurnsBridge();
            }
        });
        ToggleSearchCommand = new RelayCommand(ToggleSearch);
        ToggleShowOnlyPinnedCommand = new RelayCommand(() => IsShowingOnlyPinned = !IsShowingOnlyPinned);
        ToggleFocusCommand = new RelayCommand(() => FocusMode = !FocusMode);

        EventBus.Shared.OnTranscriptionComplete += HandleTranscription;
        EventBus.Shared.OnPartialTranscription += HandlePartialTranscription;
        EventBus.Shared.OnTranscriptionState += HandleTranscriptionState;
        EventBus.Shared.OnResponseToken += HandleResponseToken;
        EventBus.Shared.OnResponseComplete += HandleResponseComplete;
        EventBus.Shared.OnFollowUpSuggestionsUpdated += HandleFollowUpSuggestionsUpdated;
        EventBus.Shared.OnResponseGenerationStarted += HandleResponseStarted;
        EventBus.Shared.OnSpeechDetection += HandleSpeechDetection;
        EventBus.Shared.OnError += HandleError;
        EventBus.Shared.OnSessionEvent += HandleSessionEvent;
        EventBus.Shared.OnNetworkStatusChanged += HandleNetworkStatusChanged;
        SupabaseService.Shared.PropertyChanged += HandleAuthStateChanged;
        TranscriptItems.CollectionChanged += HandleTranscriptItemsChanged;

        // Screen capture / code analysis integration
        CaptureScreenCommand = new RelayCommand(
            async () => await ScreenCaptureViewModel.Shared.TriggerCaptureAsync(),
            () => ScreenCaptureViewModel.Shared.IsAvailableForUser && !ScreenCaptureViewModel.Shared.IsBusy);
        DismissCodePanelCommand = new RelayCommand(() => ScreenCaptureViewModel.Shared.DismissCodePanel());

        EventBus.Shared.OnScreenContextUpdated += ctx =>
        {
            OnPropertyChanged(nameof(ScreenContextText));
            OnPropertyChanged(nameof(HasScreenContext));
        };
        ScreenCaptureViewModel.Shared.PropertyChanged += (_, _) =>
        {
            OnPropertyChanged(nameof(IsCaptureAvailable));
            OnPropertyChanged(nameof(IsCapturing));
        };
    }

    public event PropertyChangedEventHandler? PropertyChanged;
    public event Action<bool>? ExpansionChanged;

    public SpeechConfidenceAnalyzer SpeechCoach => SpeechConfidenceAnalyzer.Shared;

    public ObservableCollection<TranscriptItem> TranscriptItems { get; } = [];
    public ObservableCollection<TranscriptItem> FilteredTranscriptItems { get; } = [];
    public ObservableCollection<string> FollowUpSuggestions { get; } = [];

    public string SearchQuery
    {
        get => _searchQuery;
        set
        {
            if (SetField(ref _searchQuery, value))
            {
                UpdateFilteredTranscripts();
            }
        }
    }

    public bool IsSearching
    {
        get => _isSearching;
        set => SetField(ref _isSearching, value);
    }

    public string ErrorMessage
    {
        get => _errorMessage;
        set
        {
            if (SetField(ref _errorMessage, value))
            {
                OnPropertyChanged(nameof(HasError));
            }
        }
    }

    public bool HasError => !string.IsNullOrEmpty(ErrorMessage);

    public bool ShowNewSessionConfirm
    {
        get => _showNewSessionConfirm;
        set => SetField(ref _showNewSessionConfirm, value);
    }

    public bool IsShowingOnlyPinned
    {
        get => _isShowingOnlyPinned;
        set
        {
            if (SetField(ref _isShowingOnlyPinned, value))
            {
                UpdateFilteredTranscripts();
            }
        }
    }

    /// <summary>Text of the last Speaker question — shown above streaming/completed response.</summary>
    public string StreamingQuestion
    {
        get => _streamingQuestion;
        private set => SetField(ref _streamingQuestion, value);
    }

    /// <summary>True while the 5-second undo toast is visible after a session clear.</summary>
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

    public string CandidatePartialTranscript
    {
        get => _candidatePartialTranscript;
        set
        {
            if (!SetField(ref _candidatePartialTranscript, value))
            {
                return;
            }

            OnPropertyChanged(nameof(HasCandidatePartialTranscript));
            OnPropertyChanged(nameof(HasPartialTranscript));
            OnPropertyChanged(nameof(PartialTranscript));
            OnPropertyChanged(nameof(ShowCandidateLiveBubble));
            NotifyOverlayStateChanged();
        }
    }

    public string SpeakerPartialTranscript
    {
        get => _speakerPartialTranscript;
        set
        {
            if (!SetField(ref _speakerPartialTranscript, value))
            {
                return;
            }

            OnPropertyChanged(nameof(HasSpeakerPartialTranscript));
            OnPropertyChanged(nameof(HasPartialTranscript));
            OnPropertyChanged(nameof(PartialTranscript));
            OnPropertyChanged(nameof(ShowSpeakerLiveBubble));
            NotifyOverlayStateChanged();
        }
    }

    public string PartialTranscript =>
        !string.IsNullOrWhiteSpace(CandidatePartialTranscript)
            ? CandidatePartialTranscript
            : SpeakerPartialTranscript;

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

    public bool HasCandidatePartialTranscript => !string.IsNullOrWhiteSpace(CandidatePartialTranscript);
    public bool HasSpeakerPartialTranscript => !string.IsNullOrWhiteSpace(SpeakerPartialTranscript);
    public bool HasPartialTranscript => HasCandidatePartialTranscript || HasSpeakerPartialTranscript;
    public bool HasTranscriptContent => TranscriptItems.Count > 0 || HasPartialTranscript || IsListening;
    public bool ShowEmptyState => !HasTranscriptContent && !HasResponse;
    public bool ShowSpeakerLiveBubble => IsListening && (HasSpeakerPartialTranscript || IsSpeakerTranscribing);
    public bool ShowCandidateLiveBubble => ShouldShowCandidateLiveBubble(
        IsListening,
        HasCandidatePartialTranscript,
        IsCandidateTranscribing,
        IsCandidateCloudTranscribing,
        IsSpeechDetected);
    public int PinnedCount => TranscriptItems.Count(i => i.IsPinned);
    public bool HasPinnedItems => PinnedCount > 0;

    public string CurrentResponseText
    {
        get
        {
            if (_currentResponseIndex >= 0 && _currentResponseIndex < _responseHistory.Count)
            {
                return _responseHistory[_currentResponseIndex].Text;
            }

            return _streamingBuffer;
        }
    }

    /// <summary>Returns the streaming buffer only during active generation (for typewriter display).</summary>
    public string ActiveStreamingBuffer => IsGenerating ? _streamingBuffer : string.Empty;

    /// <summary>Returns the completed/finalized response text (for formatted markdown display).</summary>
    public string CompletedResponseText =>
        !IsGenerating && _currentResponseIndex >= 0 && _currentResponseIndex < _responseHistory.Count
            ? _responseHistory[_currentResponseIndex].Text
            : string.Empty;

    /// <summary>Current question text that triggered the response.</summary>
    public string CurrentQuestion => _currentResponseIndex >= 0 ? string.Empty : string.Empty; // TODO: wire from event

    /// <summary>Maps overlay state to PulsingOrb visual state.</summary>
    public PulsingOrb.OrbStateEnum OrbState =>
        !IsOnline ? PulsingOrb.OrbStateEnum.Offline :
        HasError ? PulsingOrb.OrbStateEnum.Error :
        IsGenerating ? PulsingOrb.OrbStateEnum.Processing :
        IsSpeechDetected ? PulsingOrb.OrbStateEnum.Listening :
        IsListening ? PulsingOrb.OrbStateEnum.Listening :
        PulsingOrb.OrbStateEnum.Idle;

    public bool HasResponse => _currentResponseIndex >= 0 || !string.IsNullOrWhiteSpace(_streamingBuffer) || IsGenerating;
    public bool HasMultipleResponses => _responseHistory.Count > 1;
    public bool HasFollowUps => FollowUpSuggestions.Count > 0;
    public bool ShowFollowUpSection => HasFollowUps || IsLoadingFollowUps;
    public bool IsOnline => _isOnline;
    public bool IsAuthenticated => SupabaseService.Shared.IsAuthenticated;
    public bool IsAuthLoading => SupabaseService.Shared.IsLoading;
    public bool IsGenerating
    {
        get => _isGenerating;
        private set
        {
            if (!SetField(ref _isGenerating, value))
            {
                return;
            }

            NotifyOverlayStateChanged();
            OnPropertyChanged(nameof(StatusHeadline));
            OnPropertyChanged(nameof(StatusSupportingText));
            OnPropertyChanged(nameof(OrbState));
            OnPropertyChanged(nameof(ActiveStreamingBuffer));
            OnPropertyChanged(nameof(CompletedResponseText));
        }
    }

    public bool IsLoadingFollowUps
    {
        get => _isLoadingFollowUps;
        private set
        {
            if (!SetField(ref _isLoadingFollowUps, value))
            {
                return;
            }

            OnPropertyChanged(nameof(ShowFollowUpSection));
        }
    }

    public bool SystemAudioEnabled => AppPreferences.Shared.EnableSystemAudio;
    public bool TeleprompterEnabled => AppPreferences.Shared.TeleprompterMode;
    public bool MetronomeEnabled => AppPreferences.Shared.MetronomeEnabled;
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
            }
        }
    }
    public bool StealthEnabled => AppPreferences.Shared.StealthMode;
    public double TranscriptFontSize => AppPreferences.Shared.TranscriptFontSize;
    public double AdjustedTranscriptFontSize => TranscriptFontSize + (FocusMode ? 8.0 : 0.0);

    public string MeetingAudioLanguageCode
    {
        get
        {
            var lang = AppPreferences.Shared.MeetingAudioLanguage;
            if (string.IsNullOrEmpty(lang) || lang == "English" || lang == "Auto" || lang == "auto") return "EN";
            return MapLanguageCode(lang).ToUpper();
        }
    }

    public bool ShowLanguageBadge => MeetingAudioLanguageCode != "EN";

    private static string MapLanguageCode(string languageName) => languageName switch
    {
        "Spanish" => "es",
        "French" => "fr",
        "German" => "de",
        "Japanese" => "ja",
        "Chinese (Simplified)" => "zh",
        "Hindi" => "hi",
        "Portuguese" => "pt",
        "Arabic" => "ar",
        "Korean" => "ko",
        "Italian" => "it",
        "Dutch" => "nl",
        "Russian" => "ru",
        "Turkish" => "tr",
        "Polish" => "pl",
        "Swedish" => "sv",
        "Danish" => "da",
        "Norwegian" => "no",
        "Finnish" => "fi",
        "Bengali" => "bn",
        _ => "en"
    };

    public bool PopoverSystemAudioEnabled
    {
        get => AppPreferences.Shared.EnableSystemAudio;
        set
        {
            AppPreferences.Shared.EnableSystemAudio = value;
            OnPropertyChanged();
            OnPropertyChanged(nameof(SystemAudioEnabled));
        }
    }

    public bool PopoverStealthMode
    {
        get => AppPreferences.Shared.StealthMode;
        set
        {
            AppPreferences.Shared.StealthMode = value;
            OnPropertyChanged();
            OnPropertyChanged(nameof(StealthEnabled));
            WindowStealthManager.ApplyToAll();
        }
    }

    public bool IsSettingsPopupOpen
    {
        get => _isSettingsPopupOpen;
        set => SetField(ref _isSettingsPopupOpen, value);
    }

    public string CurrentUserEmail => SupabaseService.Shared.CurrentUser?.Email ?? string.Empty;
    public bool ShowFooter => HasResponse || _session.QuestionsAnswered > 0;
    public string TranscriptToggleText => IsExpanded ? "Hide" : "Show/Hide";
    public string ToggleButtonText => !IsAuthenticated ? "Sign In" : (IsListening ? "Stop Meeting" : "Start Meeting");
    public string ToggleButtonIcon => IsListening ? "Pause" : "Play";
    public string ResponseIndexText => _responseHistory.Count > 0 ? $"{_currentResponseIndex + 1}/{_responseHistory.Count}" : string.Empty;
    public string QuestionsAnsweredText => $"{_session.QuestionsAnswered} answered";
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

    public string EmptyStateTitle => IsListening ? "Listening for your question..." : "Ready to start";
    public string EmptyStateSubtitle => IsListening
        ? "Speak naturally to generate real-time AI answers"
        : "Click 'Start Meeting' to begin transcription";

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

    public bool IsListening
    {
        get => _isListening;
        set
        {
            if (!SetField(ref _isListening, value))
            {
                return;
            }

            OnPropertyChanged(nameof(ToggleButtonText));
            OnPropertyChanged(nameof(ToggleButtonIcon));
            NotifyOverlayStateChanged();
            OnPropertyChanged(nameof(StatusHeadline));
            OnPropertyChanged(nameof(StatusSupportingText));
            OnPropertyChanged(nameof(EmptyStateTitle));
            OnPropertyChanged(nameof(EmptyStateSubtitle));
            OnPropertyChanged(nameof(ShowSpeakerLiveBubble));
            OnPropertyChanged(nameof(ShowCandidateLiveBubble));

            if (value)
            {
                StartMeetingTimer();
            }
            else
            {
                StopMeetingTimer();
            }
        }
    }

    public bool IsSpeechDetected
    {
        get => _isSpeechDetected;
        set
        {
            if (!SetField(ref _isSpeechDetected, value))
            {
                return;
            }

            OnPropertyChanged(nameof(ShowCandidateLiveBubble));
        }
    }

    internal static bool ShouldShowCandidateLiveBubble(
        bool isListening,
        bool hasCandidatePartialTranscript,
        bool isCandidateTranscribing,
        bool isCandidateCloudTranscribing,
        bool isSpeechDetected)
        => isListening && (
            hasCandidatePartialTranscript ||
            isCandidateTranscribing ||
            isCandidateCloudTranscribing ||
            isSpeechDetected);

    public bool IsExpanded
    {
        get => _isExpanded;
        set
        {
            if (!SetField(ref _isExpanded, value))
            {
                return;
            }

            AppPreferences.Shared.OverlayExpanded = value;
            OnPropertyChanged(nameof(TranscriptToggleText));
            ExpansionChanged?.Invoke(value);
        }
    }

    public ICommand ToggleListeningCommand { get; }
    public ICommand ClearHistoryCommand { get; }
    public ICommand ConfirmNewSessionCommand { get; }
    public ICommand CancelNewSessionCommand { get; }
    public ICommand NextResponseCommand { get; }
    public ICommand PrevResponseCommand { get; }
    public ICommand ToggleExpandedCommand { get; }
    public ICommand CopyResponseCommand { get; }
    public ICommand ToggleSettingsPopupCommand { get; }
    public ICommand OpenFullSettingsCommand { get; }
    public ICommand QuitAppCommand { get; }
    public ICommand SignInCommand { get; }
    public ICommand SignOutCommand { get; }
    public ICommand TogglePinCommand { get; }
    public ICommand ToggleSearchCommand { get; }
    public ICommand ToggleShowOnlyPinnedCommand { get; }
    public ICommand ToggleFocusCommand { get; }
    public ICommand UndoClearCommand { get; }

    // ── Screen Capture Commands ────────────────────────────────
    public ICommand CaptureScreenCommand { get; }
    public ICommand DismissCodePanelCommand { get; }

    // ── Screen Capture State (forwarded from ScreenCaptureViewModel) ──
    public ScreenCaptureViewModel ScreenCaptureVM => ScreenCaptureViewModel.Shared;

    /// <summary>True when the capture button should be enabled.</summary>
    public bool IsCaptureAvailable => ScreenCaptureViewModel.Shared.IsAvailableForUser;

    /// <summary>True while any capture/analyze phase is active (shows spinner).</summary>
    public bool IsCapturing => ScreenCaptureViewModel.Shared.IsBusy;

    /// <summary>Non-empty screen context string from last capture.</summary>
    public string ScreenContextText => WindowsScreenContextBridge.SharedContext;

    /// <summary>True if there is screen context to show in the header badge.</summary>
    public bool HasScreenContext => !string.IsNullOrWhiteSpace(ScreenContextText);

    private async void ToggleListening()
    {
        if (!IsAuthenticated)
        {
            if (Application.Current is App app)
            {
                app.ShowAuthWindow();
            }
            return;
        }

        if (IsListening)
        {
            _session.StopSession();
            IsListening = false;
            StatusText = "Stopped";
            return;
        }

        await _session.StartSessionAsync(AppPreferences.Shared.EnableSystemAudio);
        IsListening = _session.IsRunning;
        StatusText = IsListening ? "Listening..." : "Failed to start";
    }

    private void RequestClearHistory()
    {
        if (IsListening)
        {
            // Confirm dialog for active sessions (more disruptive)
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
            responses: [.. _responseHistory],
            question: _streamingQuestion
        );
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
        };
        _undoTimer.Start();
    }

    private void UndoClear()
    {
        if (_undoSnapshot is not { } snapshot)
        {
            return;
        }

        _undoTimer?.Stop();
        _undoTimer = null;
        ShowUndoToast = false;
        _undoSnapshot = null;

        TranscriptItems.Clear();
        foreach (var item in snapshot.items)
        {
            TranscriptItems.Add(item);
        }

        _responseHistory.Clear();
        _responseHistory.AddRange(snapshot.responses);
        _currentResponseIndex = _responseHistory.Count - 1;
        StreamingQuestion = snapshot.question;
        _streamingBuffer = _currentResponseIndex >= 0 ? string.Empty : _streamingBuffer;

        NotifyResponseChanged();
        UpdateFilteredTranscripts();
        OnPropertyChanged(nameof(PinnedCount));
        OnPropertyChanged(nameof(HasPinnedItems));
    }

    private void ClearHistory()
    {
        TranscriptItems.Clear();
        _responseHistory.Clear();
        _currentResponseIndex = -1;
        _streamingBuffer = string.Empty;
        StreamingQuestion = string.Empty;
        IsGenerating = false;
        IsLoadingFollowUps = false;
        CandidatePartialTranscript = string.Empty;
        SpeakerPartialTranscript = string.Empty;
        FollowUpSuggestions.Clear();
        LatencyText = string.Empty;
        TokenCountText = string.Empty;
        QuestionCategory = "General";
        _session.ClearHistory();
        NotifyResponseChanged();
        OnPropertyChanged(nameof(PinnedCount));
        OnPropertyChanged(nameof(HasPinnedItems));
        OnPropertyChanged(nameof(HasFollowUps));
        OnPropertyChanged(nameof(QuestionsAnsweredText));
        OnPropertyChanged(nameof(ShowFooter));
    }

    private void StartMeetingTimer()
    {
        _meetingStartTime = DateTime.Now;
        MeetingDuration = "0:00";
        _meetingTimer?.Stop();
        _meetingTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        _meetingTimer.Tick += (_, _) =>
        {
            var elapsed = DateTime.Now - _meetingStartTime;
            MeetingDuration = elapsed.TotalHours >= 1
                ? $"{(int)elapsed.TotalHours}:{elapsed.Minutes:D2}:{elapsed.Seconds:D2}"
                : $"{elapsed.Minutes}:{elapsed.Seconds:D2}";
        };
        _meetingTimer.Start();
        UpdateUsageRemaining();
    }

    private void StopMeetingTimer()
    {
        _meetingTimer?.Stop();
        _meetingTimer = null;
    }

    private void UpdateUsageRemaining()
    {
        var sub = SubscriptionService.Shared;
        if (sub.MinutesLimit <= 0)
        {
            UsageRemainingText = string.Empty;
            ShowUsageNearLimitHint = false;
            ShowUsageApproachingLimitBanner = false;
            return;
        }

        var remaining = Math.Max(0, sub.MinutesLimit - sub.MinutesUsed);
        UsageRemainingText = remaining >= 60
            ? $"{(int)(remaining / 60)}h {(int)(remaining % 60)}m left"
            : $"{(int)remaining} min left";

        var percent = sub.MinutesLimit > 0 ? sub.MinutesUsed / sub.MinutesLimit : 0.0;
        ShowUsageApproachingLimitBanner = percent >= 0.90 && percent < 1.0;
        ShowUsageNearLimitHint = percent >= 0.80 && percent < 0.90;
    }

    private bool _showUsageNearLimitHint;
    public bool ShowUsageNearLimitHint
    {
        get => _showUsageNearLimitHint;
        set => SetField(ref _showUsageNearLimitHint, value);
    }

    private bool _showUsageApproachingLimitBanner;
    public bool ShowUsageApproachingLimitBanner
    {
        get => _showUsageApproachingLimitBanner;
        set => SetField(ref _showUsageApproachingLimitBanner, value);
    }

    private void NextResponse()
    {
        if (_currentResponseIndex >= _responseHistory.Count - 1)
        {
            return;
        }

        _currentResponseIndex += 1;
        ApplyHistoryItem();
    }

    private void PrevResponse()
    {
        if (_currentResponseIndex <= 0)
        {
            return;
        }

        _currentResponseIndex -= 1;
        ApplyHistoryItem();
    }

    private void CopyCurrentResponse()
    {
        if (string.IsNullOrWhiteSpace(CurrentResponseText))
        {
            return;
        }

        Clipboard.SetText(CurrentResponseText);
        StatusText = "Response copied";
    }

    private void ToggleSearch()
    {
        IsSearching = !IsSearching;
        if (!IsSearching)
        {
            SearchQuery = string.Empty;
        }
        else
        {
            // Focus the search textbox in the view (could be handled via attached behavior or code-behind)
        }
    }

    private void ApplyHistoryItem()
    {
        if (_currentResponseIndex < 0 || _currentResponseIndex >= _responseHistory.Count)
        {
            return;
        }

        var item = _responseHistory[_currentResponseIndex];
        QuestionCategory = item.Category;
        LatencyText = $"{item.LatencyMs:F0} ms";
        TokenCountText = $"{item.EstimatedTokens} tokens";
        NotifyResponseChanged();
    }

    private void HandleTranscription(TranscriptionEvent evt)
    {
        TranscriptItems.Add(new TranscriptItem
        {
            Text = evt.Text,
            Speaker = evt.Speaker,
            Timestamp = DateTime.Now
        });

        if (evt.Speaker == SpeakerLabel.Candidate)
        {
            CandidatePartialTranscript = string.Empty;
        }
        else if (evt.Speaker == SpeakerLabel.Interviewer)
        {
            StreamingQuestion = evt.Text; // Track last question for response header
            SpeakerPartialTranscript = string.Empty;
        }

        StatusText = evt.Speaker == SpeakerLabel.Interviewer ? "Generating response..." : "Listening...";
    }

    private void HandlePartialTranscription(PartialTranscriptionEvent evt)
    {
        if (evt.Speaker == SpeakerLabel.Interviewer)
        {
            SpeakerPartialTranscript = evt.Text;
        }
        else
        {
            CandidatePartialTranscript = evt.Text;
        }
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
    }

    private void HandleResponseStarted(Guid responseId)
    {
        _activeResponseId = responseId;
        _streamingBuffer = string.Empty;
        ReplaceFollowUpSuggestions([]);
        IsLoadingFollowUps = false;
        IsGenerating = true;
        StatusText = "Generating response...";
        NotifyResponseChanged();
    }

    private void HandleResponseToken(string token)
    {
        _streamingBuffer += token;
        OnPropertyChanged(nameof(CurrentResponseText));
        OnPropertyChanged(nameof(ActiveStreamingBuffer));
        OnPropertyChanged(nameof(HasResponse));
        OnPropertyChanged(nameof(ShowFooter));
    }

    private void HandleResponseComplete(ResponseCompleteEvent evt)
    {
        _activeResponseId = evt.ResponseId;
        int mainIndex = _responseHistory.Count;

        _responseHistory.Add(new ResponseHistoryItem
        {
            Text = evt.FullText,
            Category = evt.QuestionCategory,
            LatencyMs = evt.LatencyMs,
            EstimatedTokens = evt.EstimatedOutputTokens
        });

        foreach (var alternative in evt.AlternativeTexts)
        {
            _responseHistory.Add(new ResponseHistoryItem
            {
                Text = alternative,
                Category = evt.QuestionCategory,
                LatencyMs = evt.LatencyMs,
                EstimatedTokens = Math.Max(1, alternative.Length / 4)
            });
        }

        _currentResponseIndex = mainIndex;
        _streamingBuffer = string.Empty;
        IsGenerating = false;
        QuestionCategory = evt.QuestionCategory;
        LatencyText = $"{evt.LatencyMs:F0} ms";
        TokenCountText = $"{evt.EstimatedOutputTokens} tokens";
        ModelName = AppPreferences.Shared.SelectedModel;
        StatusText = "Listening...";
        IsLoadingFollowUps = evt.FollowUpSuggestions.Count == 0 && IsAuthenticated && IsOnline;

        NotifyResponseChanged();
        OnPropertyChanged(nameof(CompletedResponseText));
        OnPropertyChanged(nameof(ActiveStreamingBuffer));
        ReplaceFollowUpSuggestions(evt.FollowUpSuggestions);
        OnPropertyChanged(nameof(QuestionsAnsweredText));
        OnPropertyChanged(nameof(ShowFooter));
        UpdateUsageRemaining();
    }

    private void HandleFollowUpSuggestionsUpdated(FollowUpSuggestionsEvent evt)
    {
        if (evt.ResponseId != _activeResponseId)
        {
            return;
        }

        IsLoadingFollowUps = false;
        ReplaceFollowUpSuggestions(evt.Suggestions);
    }

    private void HandleSpeechDetection(SpeechDetectionEvent evt)
    {
        if (evt.Speaker == SpeakerLabel.Candidate)
        {
            IsSpeechDetected = evt.IsSpeechActive;
        }
    }

    private void HandleError(ErrorEvent evt)
    {
        IsGenerating = false;
        IsLoadingFollowUps = false;
        StatusText = $"Error: {evt.Message}";
        ErrorMessage = evt.Message;
    }

    private void HandleSessionEvent(SessionEvent evt)
    {
        switch (evt.Type)
        {
            case SessionEventType.Started:
                IsListening = true;
                IsExpanded = true;
                StatusText = "Listening...";
                ErrorMessage = string.Empty;
                break;
            case SessionEventType.Stopped:
                IsListening = false;
                IsGenerating = false;
                IsLoadingFollowUps = false;
                IsSpeechDetected = false;
                CandidatePartialTranscript = string.Empty;
                SpeakerPartialTranscript = string.Empty;
                StatusText = IsAuthenticated ? "Stopped" : "Sign in to start an interview";
                break;
            case SessionEventType.Cleared:
                IsLoadingFollowUps = false;
                StatusText = "New session";
                ErrorMessage = string.Empty;
                break;
        }

        OnPropertyChanged(nameof(QuestionsAnsweredText));
        OnPropertyChanged(nameof(ShowFooter));
    }

    private void HandleNetworkStatusChanged(bool isOnline)
    {
        _isOnline = isOnline;
        OnPropertyChanged(nameof(IsOnline));
        OnPropertyChanged(nameof(StatusHeadline));
        OnPropertyChanged(nameof(StatusSupportingText));
    }

    private void HandleAuthStateChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (!string.IsNullOrEmpty(e.PropertyName) &&
            e.PropertyName != nameof(SupabaseService.IsAuthenticated) &&
            e.PropertyName != nameof(SupabaseService.IsLoading) &&
            e.PropertyName != nameof(SupabaseService.CurrentUser))
        {
            return;
        }

        OnPropertyChanged(nameof(IsAuthenticated));
        OnPropertyChanged(nameof(IsAuthLoading));
        OnPropertyChanged(nameof(CurrentUserEmail));
        OnPropertyChanged(nameof(ToggleButtonText));
        OnPropertyChanged(nameof(StatusHeadline));
        OnPropertyChanged(nameof(StatusSupportingText));
        if (!IsListening)
        {
            StatusText = IsAuthenticated ? "Ready" : "Sign in to start an interview";
        }
    }

    private void ReplaceFollowUpSuggestions(IEnumerable<string> suggestions)
    {
        FollowUpSuggestions.Clear();
        foreach (var suggestion in suggestions)
        {
            FollowUpSuggestions.Add(suggestion);
        }

        OnPropertyChanged(nameof(HasFollowUps));
        OnPropertyChanged(nameof(ShowFollowUpSection));
    }

    private void NotifyResponseChanged()
    {
        OnPropertyChanged(nameof(CurrentResponseText));
        OnPropertyChanged(nameof(HasResponse));
        OnPropertyChanged(nameof(HasMultipleResponses));
        OnPropertyChanged(nameof(ResponseIndexText));
        NotifyOverlayStateChanged();
    }

    private void NotifyOverlayStateChanged()
    {
        OnPropertyChanged(nameof(HasTranscriptContent));
        OnPropertyChanged(nameof(ShowEmptyState));
        OnPropertyChanged(nameof(OrbState));
    }

    private void HandleTranscriptItemsChanged(object? sender, NotifyCollectionChangedEventArgs e)
    {
        _ = e;
        Application.Current?.Dispatcher.Invoke(() => UpdateFilteredTranscripts());
        NotifyOverlayStateChanged();
    }

    private void SyncPinnedTurnsBridge()
    {
        var pinned = TranscriptItems
            .Where(i => i.IsPinned)
            .Select(i => (i.IsSpeaker ? "Interviewer" : "You", i.Text));
        WindowsPinnedTurnsBridge.Update(pinned);
    }

    private void UpdateFilteredTranscripts()
    {
        FilteredTranscriptItems.Clear();
        foreach (var item in TranscriptItems)
        {
            if (IsShowingOnlyPinned && !item.IsPinned)
            {
                continue;
            }

            bool matchesSearch = string.IsNullOrWhiteSpace(SearchQuery) || 
                               item.Text.IndexOf(SearchQuery, StringComparison.OrdinalIgnoreCase) >= 0;
            
            if (IsShowingOnlyPinned)
            {
                if (matchesSearch)
                {
                    FilteredTranscriptItems.Add(item);
                }
            }
            else
            {
                if (matchesSearch || item.IsPinned)
                {
                    FilteredTranscriptItems.Add(item);
                }
            }
        }
    }

    public void Dispose()
    {
        StopMeetingTimer();
        EventBus.Shared.OnTranscriptionComplete -= HandleTranscription;
        EventBus.Shared.OnPartialTranscription -= HandlePartialTranscription;
        EventBus.Shared.OnResponseToken -= HandleResponseToken;
        EventBus.Shared.OnResponseComplete -= HandleResponseComplete;
        EventBus.Shared.OnFollowUpSuggestionsUpdated -= HandleFollowUpSuggestionsUpdated;
        EventBus.Shared.OnResponseGenerationStarted -= HandleResponseStarted;
        EventBus.Shared.OnSpeechDetection -= HandleSpeechDetection;
        EventBus.Shared.OnError -= HandleError;
        EventBus.Shared.OnSessionEvent -= HandleSessionEvent;
        EventBus.Shared.OnNetworkStatusChanged -= HandleNetworkStatusChanged;
        SupabaseService.Shared.PropertyChanged -= HandleAuthStateChanged;
        TranscriptItems.CollectionChanged -= HandleTranscriptItemsChanged;
        ScreenCaptureViewModel.Shared.Dispose();
    }

    private void OnPropertyChanged([CallerMemberName] string? name = null)
        => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));

    private bool SetField<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value))
        {
            return false;
        }

        field = value;
        OnPropertyChanged(name);
        return true;
    }
}

/// <summary>A single transcript entry displayed in the overlay.</summary>
public class TranscriptItem : INotifyPropertyChanged
{
    private bool _isPinned;

    public string Text { get; set; } = string.Empty;
    public SpeakerLabel Speaker { get; set; } = SpeakerLabel.Candidate;
    public DateTime Timestamp { get; set; } = DateTime.Now;
    public string TimestampText
    {
        get
        {
            var delta = DateTime.Now - Timestamp;
            if (delta.TotalSeconds < 5) return "just now";
            if (delta.TotalSeconds < 60) return $"{(int)delta.TotalSeconds}s ago";
            if (delta.TotalMinutes < 60) return $"{(int)delta.TotalMinutes}m ago";
            return $"{(int)delta.TotalHours}h ago";
        }
    }
    public bool IsSpeaker => Speaker == SpeakerLabel.Interviewer;

    public bool IsPinned
    {
        get => _isPinned;
        set
        {
            if (_isPinned != value)
            {
                _isPinned = value;
                PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(IsPinned)));
            }
        }
    }

    public event PropertyChangedEventHandler? PropertyChanged;
}

/// <summary>A historical AI response for response navigation.</summary>
public class ResponseHistoryItem
{
    public string Text { get; set; } = string.Empty;
    public string Category { get; set; } = "General";
    public double LatencyMs { get; set; }
    public int EstimatedTokens { get; set; }
}

/// <summary>Simple relay command implementation for WPF viewmodels.</summary>
public class RelayCommand : ICommand
{
    private readonly Action<object?> _execute;
    private readonly Predicate<object?>? _canExecute;

    public RelayCommand(Action execute, Func<bool>? canExecute = null)
        : this(_ => execute(), canExecute is null ? null : new Predicate<object?>(_ => canExecute()))
    {
    }

    public RelayCommand(Action<object?> execute, Predicate<object?>? canExecute = null)
    {
        _execute = execute;
        _canExecute = canExecute;
    }

    public event EventHandler? CanExecuteChanged
    {
        add => CommandManager.RequerySuggested += value;
        remove => CommandManager.RequerySuggested -= value;
    }

    public bool CanExecute(object? parameter) => _canExecute?.Invoke(parameter) ?? true;
    public void Execute(object? parameter) => _execute(parameter);
}
