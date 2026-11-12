using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Threading.Tasks;
using System.Windows.Input;
using Microsoft.UI.Xaml;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.ViewModels;

/// <summary>
/// Settings surface for the WinUI 3 shell.
/// Mirrors macOS SettingsView (8 tabs) and WPF SettingsViewModel.
/// </summary>
public sealed class SettingsViewModel : INotifyPropertyChanged, IDisposable
{
    // ── Tab indices — must match the 6-item sidebar order in SettingsWindow.xaml ──
    //   0 Meetings · 1 Interview Setup · 2 Audio & Models ·
    //   3 Overlay & Assistance · 4 Phone Companion · 5 Plan & Billing
    // (macOS parity: Meetings leads, apart from the settings pages.)
    public const int HistoryTabIndex = 0;
    public const int ProfileTabIndex = 1;
    public const int AudioTabIndex = 2;
    public const int AppearanceTabIndex = 3;
    public const int MobileSyncTabIndex = 4;
    public const int SubscriptionTabIndex = 5;
    public const int DataPrivacyTabIndex = 6;
    public const int AboutTabIndex = 7;

    // Settings still opens on Interview Setup, not on Meetings.
    private int _selectedTabIndex = ProfileTabIndex;
    private string _promoCode = string.Empty;
    private string _promoMessage = string.Empty;
    private bool _promoIsSuccess;
    private bool _isApplyingPromo;
    private bool _isParsingProfile;
    private string _profileParseStatus = string.Empty;
    private double _whisperDownloadProgress;
    private bool _isDownloadingWhisper;
    private bool _isAnnualBilling = true;

    public SettingsViewModel()
    {
        SignInCommand = new WinUIRelayCommand(OpenAuthWindow);
        SignOutCommand = new WinUIRelayCommand(SignOut);
        ClearCacheCommand = new WinUIRelayCommand(ClearCache);
        RetrySavingHistoryCommand = new WinUIRelayCommand(() =>
        {
            SessionStore.Shared.RetryFailedSaves();
            StorageMessage = SessionStore.Shared.HasFailedSaves
                ? "History still could not be saved. Check storage space and permissions, then retry. Keep Meeting Flow open before signing out."
                : "History saved.";
        });
        EventBus.Shared.OnWarning += HandleStorageWarning;
        ApplyPromoCodeCommand = new WinUIRelayCommand(ApplyPromoCode);
        RefreshSubscriptionCommand = new WinUIRelayCommand(RefreshSubscription);
        UpgradePlanCommand = new WinUIRelayCommand<string>(planId =>
        {
            if (!string.IsNullOrWhiteSpace(planId))
                _ = OpenUpgradeUrlAsync(planId);
        });
        BuyCreditPackCommand = new WinUIRelayCommand<string>(packId =>
        {
            if (!string.IsNullOrWhiteSpace(packId))
                _ = OpenCreditPackCheckoutAsync(packId);
        });
        OpenBillingPortalCommand = new WinUIRelayCommand(() => _ = OpenBillingPortalAsync());

        DeleteSessionCommand = new WinUIRelayCommand<SessionHistoryItem>(item =>
        {
            if (item is null) return;
            SessionStore.Shared.Delete(item.Session.Id);
            Sessions.Remove(item);
            if (SelectedSession?.Session.Id == item.Session.Id)
                SelectedSession = null;
            NotifyHistoryChanged();
        });

        SelectSessionCommand = new WinUIRelayCommand<SessionHistoryItem>(item =>
        {
            SelectedSession = item;
        });

        CopyConnectionLinkCommand = new WinUIRelayCommand(CopyConnectionLink);
        CheckForUpdatesCommand = new WinUIRelayCommand(CheckForUpdatesOrRestart);
        EmailSupportCommand = new WinUIRelayCommand(() => OpenExternal(AppSupport.SupportEmailUri(DiagnosticsText())));
        OpenLinkCommand = new WinUIRelayCommand<string>(url => { if (Uri.TryCreate(url, UriKind.Absolute, out var uri)) OpenExternal(uri); });
        CopyDiagnosticsCommand = new WinUIRelayCommand(CopyDiagnostics);
        if (App.Current?.Updates is { } updates) updates.StatusChanged += HandleUpdateStatusChanged;
        _shownUpdateKey = UpdateStateKey;
        CommitUpdateText();
        OpenCompanionBrowserCommand = new WinUIRelayCommand(async () =>
        {
            if (LocalWebServer.Shared.IsRunning && LocalWebServer.Shared.LocalUrl is { } url)
                await Windows.System.Launcher.LaunchUriAsync(url);
        });

        SupabaseService.Shared.PropertyChanged += HandleSupabaseStateChanged;
        SubscriptionService.Shared.PropertyChanged += HandleSubscriptionChanged;
        ProfileManager.Shared.PropertyChanged += HandleProfileManagerChanged;
        ProfileManager.Shared.Profiles.CollectionChanged += HandleProfilesChanged;
        LocalWebServer.Shared.PropertyChanged += HandleCompanionServerChanged;
        EventBus.Shared.OnResponseComplete += HandleSessionStatsEvent;
        EventBus.Shared.OnSessionEvent += HandleSessionStatsEvent;
        EventBus.Shared.OnSystemAudioStateChanged += HandleSystemAudioStateChanged;

        RebuildPlanCards();
    }

    private void HandleSessionStatsEvent(ResponseCompleteEvent _) => OnPropertyChanged(nameof(SessionStatsText));
    private void HandleSessionStatsEvent(SessionEvent _)
    {
        OnPropertyChanged(nameof(SessionStatsText));
        OnPropertyChanged(nameof(MicrophoneStatus));
        OnPropertyChanged(nameof(MicrophoneDeviceLine));
        OnPropertyChanged(nameof(SystemAudioStatus));
    }

    public string MicrophoneStatus => App.Current?.IsMicrophoneCapturing == true ? "Listening"
        : App.Current?.IsSessionRunning == true ? "Unavailable" : "Idle";
    public string SystemAudioStatus => App.Current?.IsSystemAudioCapturing == true ? "Capturing"
        : App.Current?.IsSystemAudioReconnecting == true ? "Reconnecting…"
        : App.Current?.IsSessionRunning == true ? "Unavailable" : "Idle";

    // Interrupted, recovered or given up: re-read the pill.
    private void HandleSystemAudioStateChanged() => OnPropertyChanged(nameof(SystemAudioStatus));

    /// <summary>Load sessions from disk — call when the History tab becomes visible.</summary>
    public void LoadSessions()
    {
        var timer = System.Diagnostics.Stopwatch.StartNew();
        var selectedId = SelectedSession?.Session.Id;
        Task.Run(() => SessionStore.Shared.LoadAll()).ContinueWith(t =>
        {
            if (t.IsFaulted || t.IsCanceled) return;
            var all = t.Result;
            _uiQueue?.TryEnqueue(() =>
            {
                Sessions.Clear();
                AppLogger.Core.Info($"History: loaded {all.Count} sessions from disk in {timer.ElapsedMilliseconds} ms");
                foreach (var s in all)
                {
                    Sessions.Add(new SessionHistoryItem(s));
                }
                // Publish the new list before choosing a row: the ListView drops its selection whenever its
                // items are replaced, which used to leave the detail pane on "Select a session" after loading.
                NotifyHistoryChanged();
                var visible = VisibleSessions;
                SelectedSession = selectedId is { } id
                    ? visible.FirstOrDefault(item => item.Session.Id == id) ?? visible.FirstOrDefault()
                    : visible.FirstOrDefault();
                OnPropertyChanged(nameof(SessionCountText));
                OnPropertyChanged(nameof(SavedMeetingsLine));
                OnPropertyChanged(nameof(HasAnySessions));
                AppLogger.Core.Info($"History: list ready in {timer.ElapsedMilliseconds} ms");
            });
        });
    }

    public event PropertyChangedEventHandler? PropertyChanged;

    // ── Tab Selection ─────────────────────────────────────────
    public int SelectedTabIndex
    {
        get => _selectedTabIndex;
        set => SetField(ref _selectedTabIndex, value);
    }

    // ── Commands ──────────────────────────────────────────────
    public ICommand SignInCommand { get; }
    public ICommand SignOutCommand { get; }
    public ICommand ClearCacheCommand { get; }
    public ICommand ApplyPromoCodeCommand { get; }
    public ICommand RefreshSubscriptionCommand { get; }
    public ICommand UpgradePlanCommand { get; }
    public ICommand BuyCreditPackCommand { get; }
    public ICommand OpenBillingPortalCommand { get; }

    // ── Session History ───────────────────────────────────────
    public ObservableCollection<string> SessionHistory { get; } = [];
    public ObservableCollection<SessionHistoryItem> Sessions { get; } = [];
    public string SessionCountText => $"{Sessions.Count} sessions";
    public string SavedMeetingsLine => $"{Sessions.Count} meeting{(Sessions.Count == 1 ? "" : "s")} with transcripts, notes and reports, encrypted on this PC.";
    private string _historySearchQuery = string.Empty;
    private int _historyFilterIndex;
    public List<string> HistoryFilterOptions { get; } = ["All sessions", "With reports", "With transcripts"];
    public string HistorySearchQuery
    {
        get => _historySearchQuery;
        set
        {
            if (!SetField(ref _historySearchQuery, value)) return;
            NotifyHistoryChanged();
        }
    }

    public int HistoryFilterIndex
    {
        get => _historyFilterIndex;
        set
        {
            if (!SetField(ref _historyFilterIndex, value)) return;
            OnPropertyChanged(nameof(IsHistoryFilterActive));
            OnPropertyChanged(nameof(HistoryFilterLabel));
            NotifyHistoryChanged();
        }
    }

    public IReadOnlyList<SessionHistoryItem> VisibleSessions => Sessions.Where(item =>
    {
        var query = HistorySearchQuery.Trim();
        bool matchesQuery = query.Length == 0
            || item.DisplayTitle.Contains(query, StringComparison.OrdinalIgnoreCase)
            || item.ProfileName.Contains(query, StringComparison.OrdinalIgnoreCase);
        bool matchesFilter = HistoryFilterIndex switch
        {
            1 => item.HasReport,
            2 => item.Session.Turns.Count > 0,
            _ => true,
        };
        return matchesQuery && matchesFilter;
    }).ToList();

    public string VisibleSessionCountText => VisibleSessions.Count.ToString();
    public string HistorySummaryText
    {
        get
        {
            var meetings = Sessions.Count;
            var reports = Sessions.Count(s => s.HasReport);
            return $"{meetings} {(meetings == 1 ? "meeting" : "meetings")} · {reports} {(reports == 1 ? "report" : "reports")} ready";
        }
    }

    public string HistoryFilterLabel => HistoryFilterIndex switch { 1 => "Reports", 2 => "Transcripts", _ => "All" };
    public string SessionStatsText => $"Cache: {ResponseCache.Shared.Count} entries";
    public string CacheStatusText => $"{ResponseCache.Shared.Count} entries | {ResponseCache.Shared.EstimatedSizeBytes / 1024.0:F0} KB";

    private SessionHistoryItem? _selectedSession;
    public SessionHistoryItem? SelectedSession
    {
        get => _selectedSession;
        set
        {
            if (SetField(ref _selectedSession, value))
            {
                OnPropertyChanged(nameof(HasSelectedSession));
                OnPropertyChanged(nameof(SelectedTranscriptTurns));
                OnPropertyChanged(nameof(SelectedReport));
                OnPropertyChanged(nameof(SelectedReportAvailable));
                OnPropertyChanged(nameof(SelectedSessionProfile));
                OnPropertyChanged(nameof(SelectedSessionDateLine));
                OnPropertyChanged(nameof(SelectedSessionDateText));
                OnPropertyChanged(nameof(SelectedSessionStartedText));
                OnPropertyChanged(nameof(SelectedSessionTurnsText));
                OnPropertyChanged(nameof(SelectedSessionQuestionsText));
                OnPropertyChanged(nameof(SelectedSessionReportStatusText));
                SelectedSessionTab = 0; // Reset to transcript tab
            }
        }
    }

    private int _selectedSessionTab;
    public int SelectedSessionTab
    {
        get => _selectedSessionTab;
        set => SetField(ref _selectedSessionTab, value);
    }

    public bool HasSelectedSession => _selectedSession is not null;
    public bool HasAnySessions => Sessions.Count > 0;
    public string SelectedSessionProfile => _selectedSession?.DisplayTitle ?? string.Empty;
    public string SelectedSessionDateLine => _selectedSession is { } s
        ? $"{s.DateText} · {s.QuestionCountText}" : string.Empty;
    public string SelectedSessionDateText
    {
        get
        {
            if (_selectedSession is null) return string.Empty;
            var date = _selectedSession.Date.ToString("MMM d, yyyy, h:mm tt");
            var profile = (_selectedSession.ProfileName ?? string.Empty).Trim();
            return profile.Length == 0 || profile == "Default Profile" ? date : $"{date} · {profile}";
        }
    }
    public bool IsHistoryFilterActive => HistoryFilterIndex != 0;
    public string SelectedSessionStartedText => _selectedSession?.TimeText ?? "—";
    public string SelectedSessionTurnsText => _selectedSession is { } s ? s.Session.Turns.Count.ToString() : "—";
    public string SelectedSessionQuestionsText => _selectedSession?.QuestionCount.ToString() ?? "—";
    public string SelectedSessionReportStatusText => _selectedSession?.HasReport == true ? "Ready" : "Not ready";
    public IReadOnlyList<ConversationTurn> SelectedTranscriptTurns => HistoryTranscript.Expand(_selectedSession?.Session.Turns ?? []);
    public MeetingReportModel? SelectedReport => _selectedSession?.Report;
    public bool SelectedReportAvailable => _selectedSession?.Report is not null;

    private void NotifyHistoryChanged()
    {
        OnPropertyChanged(nameof(SessionCountText));
        OnPropertyChanged(nameof(SavedMeetingsLine));
        OnPropertyChanged(nameof(HasAnySessions));
        OnPropertyChanged(nameof(VisibleSessions));
        OnPropertyChanged(nameof(VisibleSessionCountText));
        OnPropertyChanged(nameof(HistorySummaryText));
    }

    public ICommand DeleteSessionCommand { get; }
    public ICommand SelectSessionCommand { get; }

    // ── Profile ───────────────────────────────────────────────
    //
    // IMPORTANT: Interview-setup / persona fields are persisted to the ACTIVE
    // PROFILE (ProfileManager), not to AppPreferences. The AI runtime
    // (ConversationContextManager + WindowsResponseManager) reads exclusively from
    // ProfileManager.Shared.ActiveProfile, so writing here is what actually shapes
    // generated responses — matching macOS, where the settings panel binds directly
    // to the active UserProfile. (Previously these wrote to AppPreferences and never
    // reached the AI.)

    /// <summary>Mutate the active profile in place, persist it, and invalidate the
    /// cached system prompt so the next response reflects the change immediately.</summary>
    private static void UpdateActiveProfile(Action<UserProfileModel> mutate)
    {
        var profile = ProfileManager.Shared.ActiveProfile;
        mutate(profile);
        ProfileManager.Shared.SaveProfile(profile);
        ConversationContextManager.Shared.InvalidateSystemPromptCache();
    }

    /// <summary>Re-raise change notifications for every profile-backed field.
    /// Called after resume auto-fill mutates the active profile out-of-band.</summary>
    public void RefreshProfileFields()
    {
        OnPropertyChanged(nameof(Role));
        OnPropertyChanged(nameof(ExperienceLevel));
        OnPropertyChanged(nameof(Industry));
        OnPropertyChanged(nameof(CompanyName));
        OnPropertyChanged(nameof(JobDescription));
        OnPropertyChanged(nameof(JobPostURL));
        OnPropertyChanged(nameof(ResumeText));
        OnPropertyChanged(nameof(CanParseProfile));
        OnPropertyChanged(nameof(ExtraContext));
        OnPropertyChanged(nameof(Tone));
        OnPropertyChanged(nameof(ResponseLength));
        OnPropertyChanged(nameof(MeetingType));
        NotifyMeetingContext();
        NotifyQuickFacts();
        OnPropertyChanged(nameof(ShowResponseStyleOptions));
        OnPropertyChanged(nameof(ShowClientCallStyleNote));
        OnPropertyChanged(nameof(InterviewLanguage));
        OnPropertyChanged(nameof(AnswerLanguageSupportText));
        OnPropertyChanged(nameof(SelectedOutputLanguageOption));
        OnPropertyChanged(nameof(UseBulletPoints));
        OnPropertyChanged(nameof(SimpleLanguage));
        OnPropertyChanged(nameof(AnswerFormat));
        OnPropertyChanged(nameof(SelectedAnswerFormat));
        OnPropertyChanged(nameof(UsesFullAnswer));
        OnPropertyChanged(nameof(AnswerDelivery));
        OnPropertyChanged(nameof(SpokenStyle));
        OnPropertyChanged(nameof(AnswerContextScope));
        OnPropertyChanged(nameof(RememberConversation));
        OnPropertyChanged(nameof(AnswerMissingDetails));
        OnPropertyChanged(nameof(SelectedMissingDetails));
        NotifyStylePreview();
    }

    public string ProfileName
    {
        get => ProfileManager.Shared.ActiveProfile.ProfileName;
        set
        {
            var name = value?.Trim();
            if (string.IsNullOrWhiteSpace(name)) return;
            UpdateActiveProfile(p => p.ProfileName = name);
            OnPropertyChanged();
            OnPropertyChanged(nameof(ActiveProfileName));
        }
    }

    /// <summary>Profile picker state used by the Windows settings header.</summary>
    public ObservableCollection<UserProfileModel> Profiles => ProfileManager.Shared.Profiles;
    public UserProfileModel ActiveProfile => ProfileManager.Shared.ActiveProfile;
    public string ActiveProfileName => ActiveProfile.ProfileName;
    public bool CanDeleteActiveProfile => Profiles.Count > 1;
    public bool CanCreateProfile => SubscriptionService.Shared.CanCreateProfile;
    public string ProfileLimitDescription
        => SubscriptionService.Shared.MaxProfiles < 0
            ? "Unlimited saved profiles on Premium"
            : $"{Profiles.Count} of {SubscriptionService.Shared.MaxProfiles} saved profiles used";

    public void SetActiveProfile(Guid id)
    {
        ProfileManager.Shared.SetActiveProfile(id);
        RefreshProfileFields();
        OnPropertyChanged(nameof(ActiveProfile));
        OnPropertyChanged(nameof(ActiveProfileName));
        OnPropertyChanged(nameof(ProfileName));
        OnPropertyChanged(nameof(CanDeleteActiveProfile));
    }

    public async Task<(bool Success, string Error)> TryCreateProfileAsync(string name)
    {
        var trimmed = name.Trim();
        if (string.IsNullOrWhiteSpace(trimmed))
        {
            return (false, "Enter a profile name.");
        }
        if (!CanCreateProfile)
        {
            return (false, ProfileLimitDescription);
        }

        try
        {
            await ProfileManager.Shared.CreateProfileAsync(trimmed);
            RefreshProfileFields();
            NotifyProfileStateChanged();
            return (true, string.Empty);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Profile creation failed: {ex.Message}");
            return (false, ErrorPresentation.Message(ex, "Couldn’t create this profile. Check your connection and try again."));
        }
    }

    public void RenameActiveProfile(string name)
    {
        var trimmed = (name ?? string.Empty).Trim();
        if (trimmed.Length == 0) return;
        UpdateActiveProfile(p => p.ProfileName = trimmed);
        RefreshProfileFields();
        NotifyProfileStateChanged();
    }

    public void DeleteActiveProfile()
    {
        if (!CanDeleteActiveProfile) return;
        ProfileManager.Shared.DeleteProfile(ActiveProfile.Id);
        RefreshProfileFields();
        NotifyProfileStateChanged();
    }

    public string Role
    {
        get => ProfileManager.Shared.ActiveProfile.Role;
        set { UpdateActiveProfile(p => p.Role = value ?? string.Empty); OnPropertyChanged(); }
    }

    public string ExperienceLevel
    {
        get => ProfileManager.Shared.ActiveProfile.ExperienceLevel;
        set { UpdateActiveProfile(p => p.ExperienceLevel = value ?? string.Empty); OnPropertyChanged(); }
    }

    public string Industry
    {
        get => ProfileManager.Shared.ActiveProfile.Industry;
        set { UpdateActiveProfile(p => p.Industry = value ?? string.Empty); OnPropertyChanged(); }
    }

    public string CompanyName
    {
        get => ProfileManager.Shared.ActiveProfile.CompanyName;
        set { UpdateActiveProfile(p => p.CompanyName = value ?? string.Empty); OnPropertyChanged(); }
    }

    public string JobDescription
    {
        get => ProfileManager.Shared.ActiveProfile.JobDescription;
        set { UpdateActiveProfile(p => p.JobDescription = value ?? string.Empty); OnPropertyChanged(); }
    }

    public string JobPostURL
    {
        get => ProfileManager.Shared.ActiveProfile.JobPostURL;
        set { UpdateActiveProfile(p => p.JobPostURL = value ?? string.Empty); OnPropertyChanged(); }
    }

    public string ResumeText
    {
        get => ProfileManager.Shared.ActiveProfile.ResumeText;
        set { UpdateActiveProfile(p => p.ResumeText = value ?? string.Empty); OnPropertyChanged(); OnPropertyChanged(nameof(CanParseProfile)); }
    }

    public string ExtraContext
    {
        get => ProfileManager.Shared.ActiveProfile.ExtraContext;
        set { UpdateActiveProfile(p => p.ExtraContext = value ?? string.Empty); OnPropertyChanged(); }
    }

    // ── AI Model Options (macOS GeminiModel.allCases parity) ──
    public List<string> ModelOptions { get; } = [.. AppConfig.SelectableAnswerModels];

    public IReadOnlyList<ModelOptionItem> ModelOptionItems => ModelOptions
        .Select(rawValue => new ModelOptionItem(
            rawValue,
            AppConfig.AnswerModelDisplayName(rawValue) + LockSuffix(rawValue),
            IsModelSelectable(rawValue)))
        .ToList();

    private string LockSuffix(string rawValue)
    {
        if (IsModelSelectable(rawValue)) return string.Empty;
        return AppConfig.IsPremiumAnswerModel(rawValue) ? " (Premium)" : " (Locked)";
    }

    public sealed record ModelOptionItem(string RawValue, string DisplayName, bool IsSelectable);

    private bool IsModelSelectable(string rawValue) =>
        Sub.CurrentPlan is null || Sub.IsModelAllowed(rawValue);

    public void ClampSelectedModelToPlan()
    {
        var clamped = Sub.EffectiveModel(AppPreferences.Shared.SelectedModel);
        if (clamped != AppPreferences.Shared.SelectedModel)
            AppPreferences.Shared.SelectedModel = clamped;
        OnPropertyChanged(nameof(SelectedModel));
        OnPropertyChanged(nameof(ModelOptionItems));
        NotifyModelInfoChanged();
    }

    public string SelectedModel
    {
        get => AppPreferences.Shared.SelectedModel;
        set
        {
            if (value is null) return;
            AppPreferences.Shared.SelectedModel = Sub.EffectiveModel(value);
            OnPropertyChanged();
            NotifyModelInfoChanged();
        }
    }

    // ── Per-model speed / quality / use-case hints (macOS AudioModelSettingsView parity) ──
    public string SelectedModelSpeed => SelectedModel switch
    {
        AppConfig.FallbackGeminiModel or AppConfig.DeepSeekV41FlashModel => "Fastest",
        AppConfig.ClaudeSonnetModel => "Steady",
        _ => "Fast",
    };

    public string SelectedModelQuality => SelectedModel switch
    {
        AppConfig.FallbackGeminiModel or AppConfig.DeepSeekV41FlashModel or AppConfig.Glm53FlashModel => "Strong",
        AppConfig.ClaudeSonnetModel => "Top",
        _ => "Best",
    };

    // macOS GeminiModel.useCaseHint parity.
    public string SelectedModelUseCaseHint => SelectedModel switch
    {
        AppConfig.FallbackGeminiModel => "Faster first word, less accurate. Used automatically if GPT-6 Luna is unavailable.",
        AppConfig.ClaudeHaikuModel => "Anthropic's fast model. Fuller, natural answers at a similar cost.",
        AppConfig.DeepSeekV41FlashModel => "Quickest first word. Good for short, simple questions.",
        AppConfig.Glm53FlashModel => "Low-cost alternative for everyday questions.",
        AppConfig.ClaudeSonnetModel => "Best for coding and hard problems. About 3–6 credits per answer; the others use under 1.",
        _ => "Recommended — accurate, fast answers.",
    };

    private void NotifyModelInfoChanged()
    {
        OnPropertyChanged(nameof(CanChangeAdaptiveRouting));
        OnPropertyChanged(nameof(SelectedModelSpeed));
        OnPropertyChanged(nameof(SelectedModelQuality));
        OnPropertyChanged(nameof(SelectedModelUseCaseHint));
    }

    // macOS parity: routing is fixed when the model has no faster step down.
    public bool CanChangeAdaptiveRouting
    {
        get
        {
            var model = CoreMappings.ParseGeminiModel(SelectedModel);
            return uniffi.meeting_flow_core.MeetingFlowCoreMethods.LatencyFallback(model) != model;
        }
    }

    public bool AdaptiveModelSelection
    {
        get => AppPreferences.Shared.AdaptiveModelSelection;
        set { AppPreferences.Shared.AdaptiveModelSelection = value; OnPropertyChanged(); }
    }

    public bool AutoSuggest
    {
        get => AppPreferences.Shared.AutoSuggest;
        set { AppPreferences.Shared.AutoSuggest = value; OnPropertyChanged(); }
    }

    // ── Response Style (macOS ResponseTone.allCases parity) ───
    // Labels over the persisted values (macOS ResponseTone.pickerOrder / displayName).
    public IReadOnlyList<string> ToneOptions { get; } = MeetingModePolicy.ToneLabels;

    // macOS ResponseLength.allCases
    public IReadOnlyList<string> ResponseLengthOptions { get; } = MeetingModePolicy.LengthLabels;

    // macOS MeetingType.allCases (7 cases) — display names.
    public List<string> MeetingTypeOptions { get; } =
    [
        "Interview", "Business Meeting", "Client / Support Call",
        "Presentation / Workshop", "Casual Conversation",
        "Brainstorming / Ideation", "General"
    ];

    public string Tone
    {
        get => ProfileManager.Shared.ActiveProfile.Tone;
        set { if (value is not null) { UpdateActiveProfile(p => p.Tone = value); OnPropertyChanged(); } }
    }

    /// <summary>
    /// Apply a tone selection coming from the ComboBox SelectionChanged handler.
    /// Code-behind drives this (rather than a TwoWay x:Bind SelectedItem) so the model
    /// write never re-enters the binding engine synchronously inside SelectionChanged —
    /// that re-entrancy was crashing the Settings window.
    /// </summary>
    public void SetTone(string? value)
    {
        if (string.IsNullOrEmpty(value)) return;
        var tone = MeetingModePolicy.ToneValue(value);
        if (tone == ProfileManager.Shared.ActiveProfile.Tone) return;
        UpdateActiveProfile(p => p.Tone = tone);
    }

    public string ResponseLength
    {
        get => ProfileManager.Shared.ActiveProfile.ResponseLength;
        set { if (value is not null) { UpdateActiveProfile(p => p.ResponseLength = value); OnPropertyChanged(); } }
    }

    public void SetResponseLength(string? value)
    {
        if (string.IsNullOrEmpty(value)) return;
        var length = MeetingModePolicy.LengthValue(value);
        if (length == ProfileManager.Shared.ActiveProfile.ResponseLength) return;
        UpdateActiveProfile(p => p.ResponseLength = length);
    }

    public string MeetingType
    {
        get => ProfileManager.Shared.ActiveProfile.MeetingType;
        set
        {
            if (value is null) return;
            UpdateActiveProfile(p => p.MeetingType = value);
            OnPropertyChanged();
            NotifyMeetingContext();
            OnPropertyChanged(nameof(ShowResponseStyleOptions));
            OnPropertyChanged(nameof(ShowClientCallStyleNote));
            NotifyStylePreview();
        }
    }

    public bool IsInterviewSetup => MeetingModePolicy.IsInterview(MeetingType);
    public bool ShowMeetingContext => !IsInterviewSetup;

    // ── Quick facts (every mode, macOS parity) ───
    public string QuickName { get => QuickFact(f => f.Name); set => SetQuickFact((f, v) => f.Name = v, value); }
    public string QuickCurrentRole { get => QuickFact(f => f.CurrentRole); set => SetQuickFact((f, v) => f.CurrentRole = v, value); }
    public string QuickLocation { get => QuickFact(f => f.Location); set => SetQuickFact((f, v) => f.Location = v, value); }
    public string QuickNoticePeriod { get => QuickFact(f => f.NoticePeriod); set => SetQuickFact((f, v) => f.NoticePeriod = v, value); }
    public string QuickSalaryExpectation { get => QuickFact(f => f.SalaryExpectation); set => SetQuickFact((f, v) => f.SalaryExpectation = v, value); }
    public string QuickInterests { get => QuickFact(f => f.Interests); set => SetQuickFact((f, v) => f.Interests = v, value); }

    private static string QuickFact(Func<QuickFactsData, string> read)
        => ProfileManager.Shared.ActiveProfile.QuickFacts is { } facts ? read(facts) : "";

    private void SetQuickFact(Action<QuickFactsData, string> write, string? value)
    {
        var clean = (value ?? "")[..System.Math.Min(QuickFactsData.FieldLimit, (value ?? "").Length)];
        UpdateActiveProfile(p =>
        {
            p.QuickFacts ??= new QuickFactsData();
            write(p.QuickFacts, clean);
            if (p.QuickFacts.IsEmpty) p.QuickFacts = null;
        });
    }

    private void NotifyQuickFacts()
    {
        foreach (var name in new[] { nameof(QuickName), nameof(QuickCurrentRole), nameof(QuickLocation), nameof(QuickNoticePeriod), nameof(QuickSalaryExpectation), nameof(QuickInterests) })
            OnPropertyChanged(name);
    }
    public string MeetingContextTitle => MeetingModePolicy.ContextTitle(MeetingType);
    public string MeetingGoalPlaceholder => MeetingModePolicy.GoalPlaceholder(MeetingType);
    public string MeetingReferencePlaceholder => MeetingModePolicy.ReferencePlaceholder(MeetingType);
    public string MeetingGoal { get => ProfileManager.Shared.ActiveProfile.MeetingContext?.Goal ?? ""; set => SetMeetingContext(c => c.Goal = LimitContext(value), nameof(MeetingGoal)); }
    public string MeetingAgenda { get => ProfileManager.Shared.ActiveProfile.MeetingContext?.Agenda ?? ""; set => SetMeetingContext(c => c.Agenda = LimitContext(value), nameof(MeetingAgenda)); }
    public string MeetingReference { get => ProfileManager.Shared.ActiveProfile.MeetingContext?.Reference ?? ""; set => SetMeetingContext(c => c.Reference = LimitContext(value), nameof(MeetingReference)); }
    public string MeetingBoundaries { get => ProfileManager.Shared.ActiveProfile.MeetingContext?.Boundaries ?? ""; set => SetMeetingContext(c => c.Boundaries = LimitContext(value), nameof(MeetingBoundaries)); }
    private static string LimitContext(string? value) => (value ?? "")[..Math.Min(400, (value ?? "").Length)];
    private void SetMeetingContext(Action<MeetingContextData> mutate, string property)
    {
        UpdateActiveProfile(p => { p.MeetingContext ??= new(); mutate(p.MeetingContext); });
        OnPropertyChanged(property);
    }
    private void NotifyMeetingContext()
    {
        foreach (var name in new[] { nameof(IsInterviewSetup), nameof(ShowMeetingContext), nameof(MeetingContextTitle), nameof(MeetingGoalPlaceholder), nameof(MeetingReferencePlaceholder), nameof(MeetingGoal), nameof(MeetingAgenda), nameof(MeetingReference), nameof(MeetingBoundaries) }) OnPropertyChanged(name);
    }

    public bool ShowResponseStyleOptions => MeetingTypeNormalizer.ToKey(MeetingType) != "clientcall";
    public bool ShowClientCallStyleNote => !ShowResponseStyleOptions;

    public void SetMeetingType(string? value)
    {
        if (string.IsNullOrEmpty(value) || value == ProfileManager.Shared.ActiveProfile.MeetingType) return;
        UpdateActiveProfile(p => p.MeetingType = value);
        OnPropertyChanged(nameof(MeetingType));
        NotifyMeetingContext();
        OnPropertyChanged(nameof(ShowResponseStyleOptions));
        OnPropertyChanged(nameof(ShowClientCallStyleNote));
        NotifyStylePreview();
    }

    // ── Output / Interview Language (macOS SupportedLanguage.all) ──
    public List<SupportedLanguageOption> OutputLanguageOptions { get; } = SupportedLanguageOption.All;

    public string InterviewLanguage
    {
        get => ProfileManager.Shared.ActiveProfile.InterviewLanguage;
        set { if (value is not null) { UpdateActiveProfile(p => p.InterviewLanguage = value); OnPropertyChanged(); OnPropertyChanged(nameof(AnswerLanguageSupportText)); } }
    }

    public void SetInterviewLanguage(string? code)
    {
        if (string.IsNullOrEmpty(code) || code == ProfileManager.Shared.ActiveProfile.InterviewLanguage) return;
        UpdateActiveProfile(p => p.InterviewLanguage = code);
        OnPropertyChanged(nameof(AnswerLanguageSupportText));
    }

    /// <summary>Two-way binding adapter mapping the language picker's selected option
    /// to the stored <see cref="InterviewLanguage"/> code.</summary>
    public SupportedLanguageOption? SelectedOutputLanguageOption
    {
        get => OutputLanguageOptions.FirstOrDefault(o =>
                   string.Equals(o.Code, InterviewLanguage, StringComparison.OrdinalIgnoreCase))
               ?? OutputLanguageOptions[0];
        set
        {
            if (value is not null)
            {
                InterviewLanguage = value.Code;
                OnPropertyChanged();
            }
        }
    }

    public bool UseBulletPoints
    {
        get => ProfileManager.Shared.ActiveProfile.UseBulletPoints;
        set { UpdateActiveProfile(p => p.UseBulletPoints = value); OnPropertyChanged(); NotifyStylePreview(); }
    }

    public string AnswerFormat
    {
        get => ProfileManager.Shared.ActiveProfile.AnswerFormat;
        set { if (value is null) return; UpdateActiveProfile(p => p.AnswerFormat = value); OnPropertyChanged(); OnPropertyChanged(nameof(UsesFullAnswer)); NotifyStylePreview(); }
    }
    public string AnswerDelivery
    {
        get => ProfileManager.Shared.ActiveProfile.AnswerDelivery;
        set { if (value is null) return; UpdateActiveProfile(p => p.AnswerDelivery = value); OnPropertyChanged(); NotifyStylePreview(); }
    }
    /// "Natural tone" is the existing Conversational delivery; off is Follow tone.
    public bool SpokenStyle
    {
        get => ProfileManager.Shared.ActiveProfile.AnswerDelivery == "Conversational";
        set { UpdateActiveProfile(p => p.AnswerDelivery = value ? "Conversational" : "Follow tone"); OnPropertyChanged(); OnPropertyChanged(nameof(AnswerDelivery)); NotifyStylePreview(); }
    }
    public string AnswerContextScope
    {
        get => ProfileManager.Shared.ActiveProfile.AnswerContextScope;
        set { if (value is null) return; UpdateActiveProfile(p => p.AnswerContextScope = value); OnPropertyChanged(); NotifyStylePreview(); }
    }
    public string AnswerMissingDetails
    {
        get => ProfileManager.Shared.ActiveProfile.AnswerMissingDetails;
        set { if (value is null) return; UpdateActiveProfile(p => p.AnswerMissingDetails = value); OnPropertyChanged(); NotifyStylePreview(); }
    }
    public bool UsesFullAnswer => AnswerFormat != "Talking points";
    public string[] AnswerFormatOptions => ["Full answer", "Key points"];
    public string SelectedAnswerFormat
    {
        get => AnswerFormat == "Talking points" ? "Key points" : "Full answer";
        set { if (value is null) return; AnswerFormat = value == "Key points" ? "Talking points" : "Full answer"; OnPropertyChanged(); }
    }
    public bool RememberConversation
    {
        get => AnswerContextScope == "Conversation";
        set { AnswerContextScope = value ? "Conversation" : "Current question"; OnPropertyChanged(); }
    }
    public string MissingDetailsHint => AnswerMissingDetails == "Ask me first"
        ? "Asks you for the missing details before drafting a personal answer."
        : "Leaves a short prompt where you can add your own details.";
    public string[] AnswerDeliveryOptions => ["Follow tone", "Conversational", "Polished"];
    public string[] AnswerContextScopeOptions => ["Conversation", "Current question"];
    public string[] AnswerMissingDetailsOptions => ["Leave fill-in prompts", "Ask me first"];
    public string SelectedMissingDetails
    {
        get => AnswerMissingDetails == "Ask me first" ? "Ask me first" : "Leave fill-in prompts";
        set { if (value is null) return; AnswerMissingDetails = value == "Ask me first" ? "Ask me first" : "Editable cues"; OnPropertyChanged(); }
    }

    // ── Style preview (macOS ResponseStylePreview) ───────────
    // A sample answer that follows Tone, Length and Bullet Points, so the choice
    // is something you can see rather than a label you have to guess.
    private uniffi.meeting_flow_core.AnswerPreferencePreview StylePreview =>
        uniffi.meeting_flow_core.MeetingFlowCoreMethods.AnswerPreferencePreview(ProfileManager.Shared.ActiveProfile.ToCoreProfile());
    public string StylePreviewQuestion => StylePreview.question;
    public string StylePreviewAnswer => StylePreview.answer;
    public string StylePreviewDetails => StylePreview.details;
    /// Word count and spoken length of the example (150 words a minute).
    public string StylePreviewMeta
    {
        get
        {
            var words = StylePreview.answer.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Count(w => w != "•");
            var seconds = Math.Max(1, (int)Math.Round(words / 150.0 * 60));
            return $"{words} words · about {seconds} sec to say · an example, not your details";
        }
    }

    public void NotifyStylePreview()
    {
        OnPropertyChanged(nameof(StylePreviewQuestion));
        OnPropertyChanged(nameof(StylePreviewAnswer));
        OnPropertyChanged(nameof(MissingDetailsHint));
        OnPropertyChanged(nameof(StylePreviewDetails));
        OnPropertyChanged(nameof(StylePreviewMeta));
    }

    public bool SimpleLanguage
    {
        get => ProfileManager.Shared.ActiveProfile.SimpleLanguage;
        set { UpdateActiveProfile(p => p.SimpleLanguage = value); OnPropertyChanged(); }
    }

    /// <summary>Whether a captured coding problem gets a solution at all. Off: the screen is only read.</summary>
    public bool CodingSupportEnabled
    {
        get => AppPreferences.Shared.CodingSupportEnabled;
        set { AppPreferences.Shared.CodingSupportEnabled = value; OnPropertyChanged(); }
    }

    private const string MatchTheScreen = "Match the screen";
    public IReadOnlyList<string> CodingLanguageOptions { get; } = [MatchTheScreen, .. ScreenCaptureViewModel.LanguageChoices];

    /// <summary>Default language for solutions. Written straight to the preference: changing it here must not re-solve a reading.</summary>
    public string CodingLanguageChoice
    {
        get => AppPreferences.Shared.CodingLanguage == "auto" ? MatchTheScreen : AppPreferences.Shared.CodingLanguage;
        set
        {
            if (string.IsNullOrEmpty(value)) return;
            AppPreferences.Shared.CodingLanguage = value == MatchTheScreen ? "auto" : value;
            OnPropertyChanged();
        }
    }

    /// <summary>Whether a solved coding problem's Python or JavaScript is run on its examples. Shared with the capture panel's toggle.</summary>
    public bool RunsCodeExamples
    {
        get => AppPreferences.Shared.VerifySolutionsByRunning;
        set { AppPreferences.Shared.VerifySolutionsByRunning = value; OnPropertyChanged(); }
    }

    // ── SelectionChanged-driven setters (no self-notify → no binding re-entrancy) ──
    public void SetSelectedModel(string? value)
    {
        if (string.IsNullOrEmpty(value)) return;
        var clamped = Sub.EffectiveModel(value);
        if (clamped == AppPreferences.Shared.SelectedModel) return;
        AppPreferences.Shared.SelectedModel = clamped;
        OnPropertyChanged(nameof(SelectedModel));
        NotifyModelInfoChanged();
    }

    public void SetSelectedSTTEngineByIndex(int index)
    {
        var available = AvailableSTTEngineOptions;
        if (index < 0 || index >= available.Count) return;
        var value = available[index];
        if (value == AppPreferences.Shared.TranscriptionEngine) return;
        AppPreferences.Shared.TranscriptionEngine = value;
        EventBus.Shared.PublishTranscriptionConfigurationChanged();
        OnPropertyChanged(nameof(MeetingAudioLanguageSupportText));
        OnPropertyChanged(nameof(ShowWhisperModelSelector));
        OnPropertyChanged(nameof(SelectedSTTEngineDescription));
        OnPropertyChanged(nameof(SelectedSTTEngineAccuracy));
        OnPropertyChanged(nameof(SelectedSTTEngineLatency));
        OnPropertyChanged(nameof(SelectedSTTCostSummary));
        OnPropertyChanged(nameof(CloudQualityCreditsEstimate));
        OnPropertyChanged(nameof(SelectedSTTAudioLocation));
    }

    public void SetSelectedWhisperModel(string? value)
    {
        if (string.IsNullOrEmpty(value) || value == AppPreferences.Shared.SelectedWhisperModel) return;
        AppPreferences.Shared.SelectedWhisperModel = value;
        RetryOfflineModel();
    }

    public void SetMeetingAudioLanguage(string? value)
    {
        if (string.IsNullOrEmpty(value) || value == AppPreferences.Shared.MeetingAudioLanguage) return;
        AppPreferences.Shared.MeetingAudioLanguage = value;
        OnPropertyChanged(nameof(MeetingAudioLanguageSupportText));
    }

    public void SetTheme(string? value)
    {
        if (string.IsNullOrEmpty(value) || value == AppPreferences.Shared.Theme) return;
        AppPreferences.Shared.Theme = value;
        ThemeManager.SetTheme(value);
    }

    // ── STT Engine ────────────────────────────────────────────
    public List<string> TranscriptionRoutingModeValues { get; } =
        ["smart_saver", "cloud_quality", "local_privacy"];

    public List<string> TranscriptionRoutingModeOptions { get; } =
        ["Smart Saver", "Cloud Quality", "Local Privacy"];

    public int SelectedTranscriptionRoutingIndex
    {
        get
        {
            var index = TranscriptionRoutingModeValues.FindIndex(value =>
                string.Equals(value, AppPreferences.Shared.TranscriptionRoutingMode, StringComparison.OrdinalIgnoreCase));
            return index >= 0 ? index : 0;
        }
        set
        {
            if (value < 0 || value >= TranscriptionRoutingModeValues.Count) return;
            SetTranscriptionRoutingMode(TranscriptionRoutingModeValues[value]);
        }
    }

    public string TranscriptionRoutingModeDescription => AppPreferences.Shared.TranscriptionRoutingMode switch
    {
        "cloud_quality" => "Both sides use the cloud engine you choose below, for the best accuracy. Uses the most credits.",
        "local_privacy" => "Both sides are transcribed on this PC and transcription uses no credits. AI answers still use the cloud.",
        _ => "Your voice is transcribed on this PC; the other side uses live cloud captions."
    };

    /// <summary>"Your voice · Microphone (Realtek Audio)": the input Windows will use.</summary>
    public string MicrophoneDeviceLine
    {
        get
        {
            string? name = MicrophoneRouting.EffectiveInputName();
            return name ?? "Your voice";
        }
    }

    public bool IsSmartSaverRouting => AppPreferences.Shared.TranscriptionRoutingMode == "smart_saver";
    public bool ShowSTTEnginePicker => !IsSmartSaverRouting;

    private List<string> AvailableSTTEngineOptions => IsSmartSaverRouting
        ? ["whisper"]
        : AppPreferences.Shared.TranscriptionRoutingMode == "local_privacy"
            ? ["whisper"]
            : ["soniox", "assemblyai", "assemblyai_english", "nova_3", "deepgram_flux"];

    public List<string> AvailableSTTEngineDisplayOptions => IsSmartSaverRouting
        ? ["Local Whisper"]
        : AppPreferences.Shared.TranscriptionRoutingMode == "local_privacy"
            ? ["Local Whisper"]
            : ["Soniox", "AssemblyAI Pro", "AssemblyAI English", "Deepgram Nova-3", "Deepgram Flux"];

    public void SetTranscriptionRoutingMode(string? value)
    {
        if (string.IsNullOrWhiteSpace(value) ||
            !TranscriptionRoutingModeValues.Contains(value, StringComparer.OrdinalIgnoreCase)) return;

        AppPreferences.Shared.TranscriptionRoutingMode = value;
        if (value == "smart_saver")
            AppPreferences.Shared.TranscriptionEngine = "whisper";
        else if (value == "cloud_quality" &&
                 AppPreferences.Shared.TranscriptionEngine is not ("nova_3" or "deepgram_flux" or "soniox" or "assemblyai" or "assemblyai_english"))
            AppPreferences.Shared.TranscriptionEngine = "soniox";
        else if (value == "local_privacy")
            AppPreferences.Shared.TranscriptionEngine = "whisper";

        NotifyTranscriptionRoutingChanged();
        EventBus.Shared.PublishTranscriptionConfigurationChanged();
    }

    private void NotifyTranscriptionRoutingChanged()
    {
        OnPropertyChanged(nameof(MeetingAudioLanguageSupportText));
        OnPropertyChanged(nameof(SelectedTranscriptionRoutingIndex));
        OnPropertyChanged(nameof(TranscriptionRoutingModeDescription));
        OnPropertyChanged(nameof(IsSmartSaverRouting));
        OnPropertyChanged(nameof(ShowSTTEnginePicker));
        OnPropertyChanged(nameof(AvailableSTTEngineDisplayOptions));
        OnPropertyChanged(nameof(SelectedSTTEngine));
        OnPropertyChanged(nameof(SelectedSTTEngineIndex));
        OnPropertyChanged(nameof(ShowWhisperModelSelector));
        OnPropertyChanged(nameof(SelectedSTTEngineDescription));
        OnPropertyChanged(nameof(SelectedSTTEngineAccuracy));
        OnPropertyChanged(nameof(SelectedSTTEngineLatency));
        OnPropertyChanged(nameof(SelectedSTTCostSummary));
        OnPropertyChanged(nameof(CloudQualityCreditsEstimate));
        OnPropertyChanged(nameof(SelectedSTTAudioLocation));
    }

    public List<string> STTEngineOptions { get; } =
    [
        "whisper", "nova_3", "deepgram_flux", "soniox", "assemblyai", "assemblyai_english"
    ];

    public List<string> STTEngineDisplayOptions { get; } =
    [
        "Local Whisper", "Deepgram Nova-3", "Deepgram Flux", "Soniox", "AssemblyAI Pro", "AssemblyAI English"
    ];

    /// <summary>
    /// Index into <see cref="STTEngineDisplayOptions"/> bound by the engine picker.
    /// Maps display label ⇄ canonical engine raw value stored in preferences, so the
    /// ComboBox actually persists the selection (previously it had no binding).
    /// </summary>
    public int SelectedSTTEngineIndex
    {
        get
        {
            int index = AvailableSTTEngineOptions.FindIndex(value =>
                string.Equals(value, SelectedSTTEngine, StringComparison.OrdinalIgnoreCase));
            return index >= 0 ? index : 0;
        }
        set
        {
            if (value >= 0 && value < AvailableSTTEngineOptions.Count)
                SelectedSTTEngine = AvailableSTTEngineOptions[value];
        }
    }

    public string SelectedSTTEngine
    {
        get => AppPreferences.Shared.TranscriptionEngine;
        set
        {
            if (value is null) return;
            AppPreferences.Shared.TranscriptionEngine = value;
        EventBus.Shared.PublishTranscriptionConfigurationChanged();
            OnPropertyChanged();
            OnPropertyChanged(nameof(SelectedSTTEngineIndex));
            OnPropertyChanged(nameof(ShowWhisperModelSelector));
            OnPropertyChanged(nameof(SelectedSTTEngineDescription));
            OnPropertyChanged(nameof(SelectedSTTEngineAccuracy));
            OnPropertyChanged(nameof(SelectedSTTEngineLatency));
        OnPropertyChanged(nameof(SelectedSTTCostSummary));
        OnPropertyChanged(nameof(CloudQualityCreditsEstimate));
        OnPropertyChanged(nameof(SelectedSTTAudioLocation));
        }
    }

    public string SelectedSTTEngineDescription => SttEngineCatalog.Description(SelectedSTTEngine);

    public bool ShowWhisperModelSelector => string.Equals(SelectedSTTEngine, "whisper", StringComparison.OrdinalIgnoreCase);

    public string SelectedSTTEngineAccuracy => SttEngineCatalog.Accuracy(SelectedSTTEngine);

    /// <summary>"≈4.8 credits/min · Lowest cloud cost": price per meeting minute
    /// (both sides stream in Cloud Quality), then what the engine is for
    /// (macOS <c>engineSummary</c>).</summary>
    public string SelectedSTTCostSummary => SttEngineCatalog.CostSummary(SelectedSTTEngine, WhisperService.GetCurrentLanguageCode());

    /// <summary>Cloud Quality's price per meeting minute on the card.</summary>
    public string CloudQualityCreditsEstimate => SttEngineCatalog.CloudQualityPerMeetingMinute(SelectedSTTEngine, WhisperService.GetCurrentLanguageCode());

    /// <summary>Smart Saver streams only the other side; your microphone stays on this PC for free.</summary>
    public string SmartSaverCreditsEstimate => SttEngineCatalog.SmartSaverPerMeetingMinute();
    public string SelectedSTTAudioLocation => SttEngineCatalog.AudioLocation(SelectedSTTEngine);
    public string SelectedSTTEngineLatency => SttEngineCatalog.Latency(SelectedSTTEngine);

    public List<string> WhisperModelOptions { get; } =
    [
        "tiny.en", "base.en", "base", "small", "distil-large-v3", "distil-small.en"
    ];

    public string SelectedWhisperModel
    {
        get => AppPreferences.Shared.SelectedWhisperModel;
        set
        {
            AppPreferences.Shared.SelectedWhisperModel = value;
            OnPropertyChanged();
        }
    }

    public double WhisperDownloadProgress
    {
        get => _whisperDownloadProgress;
        private set => SetField(ref _whisperDownloadProgress, value);
    }

    public bool IsDownloadingWhisper
    {
        get => _isDownloadingWhisper;
        private set => SetField(ref _isDownloadingWhisper, value);
    }

    /// <summary>
    /// Shared on-device Whisper download/load state. Bound directly by the Settings
    /// download card (PropertyChanged is raised on the UI thread). macOS WhisperState parity.
    /// </summary>
    public WhisperState Whisper => WhisperState.Shared;
    /// <summary>Retry setup / Download again, shared with the live overlay (macOS ModelRecoveryNotice).</summary>
    public OfflineModelRecovery OfflineModel => OfflineModelRecovery.Shared;
    public ICommand RetrySavingHistoryCommand { get; }
    private string _storageMessage = SessionStore.Shared.HasFailedSaves ? "Some history could not be saved. Retry before signing out or closing the app." : string.Empty;
    public string StorageMessage { get => _storageMessage; private set => SetField(ref _storageMessage, value); }
    private void HandleStorageWarning(WarningEvent warning)
    {
        if (warning.Source == "Storage") StorageMessage = warning.Message + " Keep Meeting Flow open and retry before signing out.";
    }
    private void RetryOfflineModel() => _ = OfflineModelRecovery.Shared.RecoverAsync(repairDownload: false);
    private string _billingMessage = string.Empty;
    public string BillingMessage { get => _billingMessage; private set => SetField(ref _billingMessage, value); }
    private bool _canContactBillingSupport;
    public bool CanContactBillingSupport { get => _canContactBillingSupport; private set => SetField(ref _canContactBillingSupport, value); }

    private void SetBillingFailure(Exception error, string fallback)
    {
        CanContactBillingSupport = ErrorPresentation.ShouldContactBillingSupport(error);
        BillingMessage = ErrorPresentation.Message(error, fallback) + (CanContactBillingSupport
            ? " If it keeps failing, contact support so we can check the billing request."
            : string.Empty);
    }


    // ── Audio ─────────────────────────────────────────────────
    /// <summary>Settings › Audio: offer to start when a call begins (macOS autoDetectMeetings).</summary>
    public bool AutoDetectMeetings
    {
        get => AppPreferences.Shared.AutoDetectMeetings;
        set { if (AppPreferences.Shared.AutoDetectMeetings == value) return; AppPreferences.Shared.AutoDetectMeetings = value; OnPropertyChanged(); }
    }

    /// <summary>Settings › Audio: close the mic lane while muted in the call (macOS pauseMicWhenMuted).</summary>
    public bool PauseMicWhenMuted
    {
        get => AppPreferences.Shared.PauseMicWhenMuted;
        set { if (AppPreferences.Shared.PauseMicWhenMuted == value) return; AppPreferences.Shared.PauseMicWhenMuted = value; OnPropertyChanged(); }
    }

    /// <summary>Off shows only the speaker's transcript and keeps the mic out of STT.</summary>
    public bool TranscribeMicrophone
    {
        get => AppPreferences.Shared.TranscribeMicrophone;
        set
        {
            if (AppPreferences.Shared.TranscribeMicrophone == value) return;
            AppPreferences.Shared.TranscribeMicrophone = value;
            OnPropertyChanged();
            OnPropertyChanged(nameof(TranscribeMicrophoneDetail));
            EventBus.Shared.PublishTranscriptionConfigurationChanged();
        }
    }

    public string TranscribeMicrophoneDetail =>
        TranscribeMicrophone ? "Turn off to show only the other side."
        : "Only the other side is transcribed.";

    public bool TeleprompterMode
    {
        get => AppPreferences.Shared.TeleprompterMode;
        set { AppPreferences.Shared.TeleprompterMode = value; OnPropertyChanged(); }
    }

    public bool MetronomeEnabled
    {
        get => AppPreferences.Shared.MetronomeEnabled;
        set { AppPreferences.Shared.MetronomeEnabled = value; OnPropertyChanged(); }
    }

    public bool GlanceMode
    {
        get => AppPreferences.Shared.GlanceMode;
        set { AppPreferences.Shared.GlanceMode = value; OnPropertyChanged(); }
    }

    // ── When to Answer (macOS ReplyModeSettings) ─────────────
    private ReplyMode CurrentReplyMode => ReplyModePolicy.Parse(AppPreferences.Shared.ReplyMode);
    public bool ReplyIsQuestions { get => CurrentReplyMode == ReplyMode.Questions; set { if (value) SetReplyMode(ReplyMode.Questions); } }
    public bool ReplyIsEverything { get => CurrentReplyMode == ReplyMode.Everything; set { if (value) SetReplyMode(ReplyMode.Everything); } }
    public bool ReplyIsOnRequest { get => CurrentReplyMode == ReplyMode.OnRequest; set { if (value) SetReplyMode(ReplyMode.OnRequest); } }

    private void SetReplyMode(ReplyMode mode)
    {
        if (CurrentReplyMode == mode) return;
        AppPreferences.Shared.ReplyMode = ReplyModePolicy.Key(mode);
        foreach (var name in new[] { nameof(ReplyIsQuestions), nameof(ReplyIsEverything), nameof(ReplyIsOnRequest),
                                     nameof(CanAnswerAfterPause), nameof(AnswerAfterPauseOpacity), nameof(AnswerAfterPauseDetail) })
            OnPropertyChanged(name);
    }

    public bool AnswerAfterPause
    {
        get => AppPreferences.Shared.AnswerAfterPause;
        set { AppPreferences.Shared.AnswerAfterPause = value; OnPropertyChanged(); }
    }

    public bool CanAnswerAfterPause => CurrentReplyMode == ReplyMode.Questions;
    public double AnswerAfterPauseOpacity => CanAnswerAfterPause ? 1 : 0.55;
    public string AnswerAfterPauseDetail => CanAnswerAfterPause
        ? "If something was skipped and they stay quiet, answer it anyway."
        : "Only for Questions only. The other modes already decide on their own.";
    public List<string> PauseOptions { get; } = ReplyModePolicy.PauseChoices.Select(seconds => $"After {(int)seconds} s").ToList();
    public int PauseIndex => Array.IndexOf(ReplyModePolicy.PauseChoices, ReplyModePolicy.ValidPauseSeconds(AppPreferences.Shared.AnswerPauseSeconds));
    public void SetPauseIndex(int index)
    {
        if (index >= 0 && index < ReplyModePolicy.PauseChoices.Length) AppPreferences.Shared.AnswerPauseSeconds = ReplyModePolicy.PauseChoices[index];
    }

    public bool HighlightKeyLines
    {
        get => AppPreferences.Shared.HighlightKeyLines;
        set { AppPreferences.Shared.HighlightKeyLines = value; OnPropertyChanged(); }
    }

    /// <summary>Use another microphone when the default is a Bluetooth headset.</summary>
    public bool AvoidBluetoothMicrophone
    {
        get => AppPreferences.Shared.AvoidBluetoothMicrophone;
        set
        {
            AppPreferences.Shared.AvoidBluetoothMicrophone = value;
            OnPropertyChanged();
            OnPropertyChanged(nameof(MicrophoneDeviceLine));
        }
    }

    public bool AnswerReadyChime
    {
        get => AppPreferences.Shared.AnswerReadyChime;
        set { AppPreferences.Shared.AnswerReadyChime = value; OnPropertyChanged(); }
    }

    public List<string> MeetingAudioLanguageOptions { get; } =
    [
        "Auto-detect",
        "English", "Spanish", "French", "German", "Japanese",
        "Chinese (Simplified)", "Hindi", "Portuguese", "Arabic", "Korean",
        "Italian", "Dutch", "Russian", "Turkish", "Polish",
        "Swedish", "Danish", "Norwegian", "Finnish", "Bengali"
    ];

    /// <summary>
    /// Whether the transcription model this meeting will really use handles the
    /// chosen language, so an unsupported pairing is visible before a meeting
    /// starts. Follows the routing mode and engine picked in Audio &amp; Models.
    /// </summary>
    public string MeetingAudioLanguageSupportText
    {
        get
        {
            var note = TranscriptionLanguageSupport.Describe(
                AppPreferences.Shared.TranscriptionRoutingMode,
                AppPreferences.Shared.TranscriptionEngine,
                AppPreferences.Shared.MeetingAudioLanguage);
            return (note.Supported ? "✓ " : "⚠ ") + note.Message;
        }
    }

    /// <summary>The current selection is always selectable so the picker never traps a value that was valid when chosen.</summary>
    public bool IsMeetingAudioLanguageSelectable(string? option) =>
        option is null
        || string.Equals(option, AppPreferences.Shared.MeetingAudioLanguage, StringComparison.OrdinalIgnoreCase)
        || TranscriptionLanguageSupport.IsSupported(
            AppPreferences.Shared.TranscriptionRoutingMode,
            AppPreferences.Shared.TranscriptionEngine,
            option);

    /// <summary>Drop-down text: unsupported languages say what to choose instead.</summary>
    public string MeetingAudioLanguageLabel(string? option) =>
        option is null
        || string.Equals(option, AppPreferences.Shared.MeetingAudioLanguage, StringComparison.OrdinalIgnoreCase)
            ? option ?? string.Empty
            : TranscriptionLanguageSupport.PickerLabel(
                option,
                AppPreferences.Shared.TranscriptionRoutingMode,
                AppPreferences.Shared.TranscriptionEngine);

    /// <summary>How the answer language is chosen.</summary>
    public string AnswerLanguageSupportText =>
        TranscriptionLanguageSupport.AnswerCaption(
            ProfileManager.Shared.ActiveProfile.InterviewLanguage,
            string.Equals(AppPreferences.Shared.MeetingAudioLanguage, "Auto-detect", StringComparison.OrdinalIgnoreCase));

    public string MeetingAudioLanguage
    {
        get => AppPreferences.Shared.MeetingAudioLanguage;
        set { if (value is not null) { AppPreferences.Shared.MeetingAudioLanguage = value; OnPropertyChanged(); } }
    }

    // ── Appearance ────────────────────────────────────────────
    public IReadOnlyList<OverlayShortcut> OverlayShortcutOptions => OverlayShortcut.Options;

    public List<string> ThemeOptions { get; } = ["System", "Light", "Dark"];

    public string Theme
    {
        get => AppPreferences.Shared.Theme;
        set
        {
            AppPreferences.Shared.Theme = value;
            OnPropertyChanged();
            ThemeManager.SetTheme(value);
        }
    }

    // Overlay size (Compact 600 / Standard 640 / Wide 760) and appearance (Dark / Match system). The overlay window
    // listens to AppPreferences and resizes / repaints at once.
    public List<string> OverlaySizeOptions { get; } = ["Compact", "Standard", "Wide"];

    public List<string> OverlayAppearanceOptions { get; } = ["Dark", "Match system"];

    /// <summary>The label of the size in force: the stored choice, or compact on a 100% display and standard elsewhere.</summary>
    public string OverlaySizeLabel(double rasterizationScale) =>
        OverlaySizeOptions[Math.Max(0, Array.IndexOf(
            new[] { OverlayLayoutPolicy.CompactPreset, OverlayLayoutPolicy.StandardPreset, OverlayLayoutPolicy.WidePreset },
            OverlayLayoutPolicy.ResolvePreset(AppPreferences.Shared.OverlaySizePreset, rasterizationScale)))];

    public void SetOverlaySize(string label)
    {
        var index = OverlaySizeOptions.IndexOf(label);
        if (index < 0) return;
        AppPreferences.Shared.OverlaySizePreset = new[] { OverlayLayoutPolicy.CompactPreset, OverlayLayoutPolicy.StandardPreset, OverlayLayoutPolicy.WidePreset }[index];
    }

    public string OverlayAppearanceLabel =>
        AppPreferences.Shared.OverlayAppearance == OverlayReadability.SystemAppearance ? OverlayAppearanceOptions[1] : OverlayAppearanceOptions[0];

    public void SetOverlayAppearance(string label) =>
        AppPreferences.Shared.OverlayAppearance = label == OverlayAppearanceOptions[1] ? OverlayReadability.SystemAppearance : OverlayReadability.DarkAppearance;

    public double OverlayOpacity
    {
        get => AppPreferences.Shared.OverlayOpacity;
        set
        {
            AppPreferences.Shared.OverlayOpacity = Math.Clamp(value, 0.2, 1.0);
            OnPropertyChanged();
            OnPropertyChanged(nameof(OverlayOpacityText));
        }
    }

    public string OverlayOpacityText => $"{OverlayOpacity:P0}";

    public double TranscriptFontSize
    {
        get => AppPreferences.Shared.TranscriptFontSize;
        set
        {
            AppPreferences.Shared.TranscriptFontSize = Math.Clamp(value, 10, 24);
            OnPropertyChanged();
            OnPropertyChanged(nameof(TranscriptFontSizeText));
        }
    }

    public string TranscriptFontSizeText => $"{TranscriptFontSize:F0} pt";

    public bool FocusMode
    {
        get => AppPreferences.Shared.FocusMode;
        set { AppPreferences.Shared.FocusMode = value; OnPropertyChanged(); }
    }

    // ── Privacy / Stealth ─────────────────────────────────────
    public bool StealthMode
    {
        get => AppPreferences.Shared.StealthMode;
        set
        {
            AppPreferences.Shared.StealthMode = value;
            OnPropertyChanged();
        }
    }

    public bool StealthOnMeetingStart
    {
        get => AppPreferences.Shared.StealthOnMeetingStart;
        set
        {
            AppPreferences.Shared.StealthOnMeetingStart = value;
            OnPropertyChanged();
        }
    }

    public bool ClickThrough
    {
        get => AppPreferences.Shared.ClickThrough;
        set
        {
            AppPreferences.Shared.ClickThrough = value;
            OnPropertyChanged();
        }
    }

    /// <summary>The "meeting starts in 5 min" reminder in the overlay (macOS <c>CalendarReminderCenter.isEnabled</c>).</summary>
    public bool CalendarRemindersEnabled
    {
        get => AppPreferences.Shared.CalendarRemindersEnabled;
        set
        {
            AppPreferences.Shared.CalendarRemindersEnabled = value;
            CalendarReminderCenter.Shared.Update();
            OnPropertyChanged();
        }
    }

    public bool EnableProcessDisguise
    {
        get => AppPreferences.Shared.EnableProcessDisguise;
        set { AppPreferences.Shared.EnableProcessDisguise = value; OnPropertyChanged(); }
    }

    // ── Mobile Sync / Companion (macOS MobileSyncView parity) ──
    public ICommand CopyConnectionLinkCommand { get; }
    public ICommand OpenCompanionBrowserCommand { get; }
    private bool _companionLinkCopied;
    private Microsoft.UI.Xaml.DispatcherTimer? _companionCopyTimer;
    public string CompanionCopyLabel => _companionLinkCopied ? "Copied!" : "Copy Link";

    public bool CompanionModeEnabled
    {
        get => AppPreferences.Shared.CompanionModeEnabled;
        set
        {
            if (AppPreferences.Shared.CompanionModeEnabled == value) return;
            AppPreferences.Shared.CompanionModeEnabled = value;
            if (value) LocalWebServer.Shared.Start();
            else LocalWebServer.Shared.Stop();
            OnPropertyChanged();
            RefreshCompanionState();
        }
    }

    public bool IsCompanionRunning => LocalWebServer.Shared.IsRunning;

    /// <summary>Show the QR/connection block only after the server is actually listening.</summary>
    public bool ShowCompanionDetails => CompanionModeEnabled && LocalWebServer.Shared.IsRunning;

    /// <summary>Show a spinner while the server is starting up.</summary>
    public bool ShowCompanionSpinner => CompanionModeEnabled && !LocalWebServer.Shared.IsRunning;

    public string CompanionUrlText => LocalWebServer.Shared.LocalUrl?.ToString() ?? string.Empty;

    public Microsoft.UI.Xaml.Media.Imaging.BitmapImage? CompanionQrImage { get; private set; }

    public int CompanionConnectedDevices => LocalWebServer.Shared.ConnectedDevices;

    public string CompanionDeviceStatusText => CompanionConnectedDevices == 0
        ? "No devices connected"
        : $"{CompanionConnectedDevices} connected";

    public bool HasCompanionDevices => CompanionConnectedDevices > 0;

    private void HandleCompanionServerChanged(object? sender, PropertyChangedEventArgs e)
        => RefreshCompanionState();

    private void RefreshCompanionState()
    {
        RebuildCompanionQr();
        OnPropertyChanged(nameof(IsCompanionRunning));
        OnPropertyChanged(nameof(ShowCompanionDetails));
        OnPropertyChanged(nameof(ShowCompanionSpinner));
        OnPropertyChanged(nameof(CompanionUrlText));
        OnPropertyChanged(nameof(CompanionConnectedDevices));
        OnPropertyChanged(nameof(CompanionDeviceStatusText));
        OnPropertyChanged(nameof(HasCompanionDevices));
    }

    private async void RebuildCompanionQr()
    {
        var url = LocalWebServer.Shared.LocalUrl?.ToString();
        if (string.IsNullOrEmpty(url))
        {
            CompanionQrImage = null;
            OnPropertyChanged(nameof(CompanionQrImage));
            return;
        }

        try
        {
            using var generator = new QRCoder.QRCodeGenerator();
            using var data = generator.CreateQrCode(url, QRCoder.QRCodeGenerator.ECCLevel.M);
            var pngQr = new QRCoder.PngByteQRCode(data);
            var pngBytes = pngQr.GetGraphic(10);

            var stream = new Windows.Storage.Streams.InMemoryRandomAccessStream();
            using (var writer = new Windows.Storage.Streams.DataWriter(stream))
            {
                writer.WriteBytes(pngBytes);
                await writer.StoreAsync();
                await writer.FlushAsync();
                writer.DetachStream();
            }
            stream.Seek(0);

            var image = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage();
            await image.SetSourceAsync(stream);
            if (url == LocalWebServer.Shared.LocalUrl?.ToString() && CompanionModeEnabled) CompanionQrImage = image;
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to build companion QR code", ex);
            CompanionQrImage = null;
        }
        OnPropertyChanged(nameof(CompanionQrImage));
    }

    // ── About & Support (macOS AboutSupportView) ─────────────────────────────
    private readonly Microsoft.UI.Dispatching.DispatcherQueue _uiQueue = Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread();
    private Microsoft.UI.Xaml.DispatcherTimer? _diagnosticsCopyTimer;
    private bool _diagnosticsCopied;

    public ICommand CheckForUpdatesCommand { get; }
    public ICommand EmailSupportCommand { get; }
    public ICommand OpenLinkCommand { get; }
    public ICommand CopyDiagnosticsCommand { get; }

    public string AppVersionLine => "Version " + AppSupport.CurrentVersion();
    public string EmailSupportDetail => $"Opens a message to {AppSupport.SupportEmail} with your version and system details filled in.";
    public string CopyDiagnosticsLabel => _diagnosticsCopied ? "Copied!" : "Copy";

    private static AutoUpdateService? Updater => App.Current?.Updates;

    // The text the About page shows. It trails UpdateStateKey on purpose: the window fades the
    // old text out first, then calls CommitUpdateText so the new text rises in (macOS: the
    // headline and detail swap through a short blur-fade; only a real state change replays it).
    private string _updateHeadline = "";
    private string _updateDetail = "";

    public string UpdateHeadline => _updateHeadline;
    public string UpdateDetail => _updateDetail;

    /// <summary>What the text slot is showing, without the ticking "last checked" time.</summary>
    public string UpdateStateKey
    {
        get
        {
            if (Updater is not { IsEnabled: true } updates) return "disabled";
            if (updates.HasPendingUpdate) return "ready-" + updates.PendingVersion;
            if (updates.IsChecking) return "checking";
            return updates.Status.StartsWith("Update failed", StringComparison.Ordinal) ? "failed" : "idle";
        }
    }

    public bool IsUpdateChecking => Updater is { IsChecking: true };
    public bool IsUpdateReady => Updater is { IsEnabled: true, HasPendingUpdate: true };
    public bool IsUpdateNotReady => !IsUpdateReady;
    public string UpdateReadyVersionLine =>
        Updater?.PendingVersion is { Length: > 0 } version ? $"Version {version}" : "Restart to finish updating";

    private string ComputeUpdateHeadline()
    {
        if (Updater is not { IsEnabled: true } updates) return "Updates install automatically";
        if (updates.HasPendingUpdate)
            return updates.PendingVersion is { Length: > 0 } version ? $"Version {version} is ready" : "An update is ready";
        if (updates.IsChecking) return "Checking for updates…";
        return updates.Status.StartsWith("Update failed", StringComparison.Ordinal) ? "Couldn’t check for updates" : "You’re up to date";
    }

    private string ComputeUpdateDetail()
    {
        if (Updater is not { IsEnabled: true } updates)
            return "This build doesn’t update itself. The installed app does.";
        if (updates.Status.StartsWith("Update failed", StringComparison.Ordinal))
            return "Check your connection. It tries again on its own.";
        if (updates.HasPendingUpdate)
            return App.Current?.IsSessionRunning == true
                ? "It installs when you quit after the meeting."
                : "Restart Meeting Flow to finish updating. Your settings and profiles are kept.";
        if (updates.IsChecking) return "Looking for a new version…";
        return updates.LastCheckedAt is { } at
            ? $"Last checked {at.LocalDateTime:t}."
            : "Not checked yet this session.";
    }

    private string _shownUpdateKey = "";

    /// <summary>Called by the window after the old text has faded out.</summary>
    public void CommitUpdateText()
    {
        _updateHeadline = ComputeUpdateHeadline();
        _updateDetail = ComputeUpdateDetail();
        OnPropertyChanged(nameof(UpdateHeadline));
        OnPropertyChanged(nameof(UpdateDetail));
    }

    public string UpdateButtonLabel => IsUpdateChecking ? "Checking…" : "Check for Updates";
    public bool CanCheckForUpdates => Updater is { IsEnabled: true, IsChecking: false };

    private void HandleUpdateStatusChanged()
    {
        void Raise()
        {
            OnPropertyChanged(nameof(UpdateButtonLabel));
            OnPropertyChanged(nameof(CanCheckForUpdates));
            OnPropertyChanged(nameof(IsUpdateChecking));
            OnPropertyChanged(nameof(IsUpdateReady));
            OnPropertyChanged(nameof(IsUpdateNotReady));
            OnPropertyChanged(nameof(UpdateReadyVersionLine));

            var key = UpdateStateKey;
            if (key == _shownUpdateKey) { CommitUpdateText(); return; }
            _shownUpdateKey = key;
            // The window swaps the text (fade out, CommitUpdateText, rise in). Without a window
            // listening, commit here so the text can never go stale.
            if (UpdateTextSwapRequested is { } swap) swap();
            else CommitUpdateText();
            OnPropertyChanged(nameof(UpdateStateKey));
        }

        if (!_uiQueue.HasThreadAccess) _uiQueue.TryEnqueue(Raise);
        else Raise();
    }

    /// <summary>Raised on a real state change so the window can animate the text swap.</summary>
    public event Action? UpdateTextSwapRequested;

    private async void CheckForUpdatesOrRestart()
    {
        if (Updater is not { } updates) return;
        if (updates.HasPendingUpdate)
        {
            App.Current?.RestartToApplyUpdate();
            HandleUpdateStatusChanged();
            return;
        }

        await updates.CheckAsync();
    }

    private string DiagnosticsText() => AppSupport.Diagnostics(
        AppSupport.CurrentVersion(),
        AppSupport.OsDescription(),
        AppSupport.Architecture(),
        AppPreferences.Shared.TranscriptionRoutingMode,
        AppPreferences.Shared.TranscriptionEngine,
        Updater?.IsEnabled == true);

    private void CopyDiagnostics()
    {
        try
        {
            var package = new Windows.ApplicationModel.DataTransfer.DataPackage();
            package.SetText(DiagnosticsText());
            Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(package);
            _diagnosticsCopied = true; OnPropertyChanged(nameof(CopyDiagnosticsLabel));
            _diagnosticsCopyTimer?.Stop();
            _diagnosticsCopyTimer = new Microsoft.UI.Xaml.DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
            _diagnosticsCopyTimer.Tick += (_, _) => { _diagnosticsCopyTimer.Stop(); _diagnosticsCopied = false; OnPropertyChanged(nameof(CopyDiagnosticsLabel)); };
            _diagnosticsCopyTimer.Start();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to copy diagnostics", ex);
        }
    }

    private static void OpenExternal(Uri uri)
    {
        try { _ = Windows.System.Launcher.LaunchUriAsync(uri); }
        catch (Exception ex) { AppLogger.Core.Error($"Failed to open {uri.Scheme} link", ex); }
    }

    private void CopyConnectionLink()
    {
        var url = LocalWebServer.Shared.LocalUrl?.ToString();
        if (string.IsNullOrEmpty(url)) return;
        try
        {
            var package = new Windows.ApplicationModel.DataTransfer.DataPackage();
            package.SetText(url);
            Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(package);
            _companionLinkCopied = true; OnPropertyChanged(nameof(CompanionCopyLabel));
            _companionCopyTimer?.Stop();
            _companionCopyTimer = new Microsoft.UI.Xaml.DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
            _companionCopyTimer.Tick += (_, _) => { _companionCopyTimer.Stop(); _companionLinkCopied = false; OnPropertyChanged(nameof(CompanionCopyLabel)); };
            _companionCopyTimer.Start();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to copy companion link", ex);
        }
    }

    // ── Auth / Account ────────────────────────────────────────
    public bool IsAuthenticated => SupabaseService.Shared.IsAuthenticated;
    public string CurrentUserEmail => SupabaseService.Shared.CurrentUser?.Email ?? "—";
    public string CurrentUserName => SupabaseService.Shared.CurrentUser?.FullName ?? "—";

    /// <summary>The part of the address before "@": it reads in full in the 244 px sidebar.</summary>
    public string AccountDisplayName
    {
        get
        {
            var email = SupabaseService.Shared.CurrentUser?.Email ?? string.Empty;
            var at = email.IndexOf('@');
            return at > 0 ? email[..at] : (email.Length > 0 ? email : "Signed in");
        }
    }

    public string AccountInitial => AccountDisplayName.Length > 0 ? AccountDisplayName[..1].ToUpperInvariant() : "•";

    /// <summary>"Premium · ~19 h left": time, not credits (macOS parity).</summary>
    public string AccountPlanLine
    {
        get
        {
            var plan = Sub.CurrentPlan?.Name ?? "Free";
            if (Sub.CreditLimit < 0) return $"{plan} · Unlimited";
            var remaining = Math.Max(0, Sub.CreditLimit - Sub.CreditsUsed - Sub.PendingLocalCredits) + Sub.PackCreditsAvailable;
            return remaining <= 0
                ? $"{plan} · No time left"
                : $"{plan} · {MeetingTimeText.Describe(remaining).Replace("about ", "~")} left";
        }
    }

    public string AccountStatusText => IsAuthenticated
        ? $"Signed in as {CurrentUserEmail}"
        : "Not signed in — sign in to use AI and cloud features";

    // ── Subscription / Promo ──────────────────────────────────
    public string PromoCode
    {
        get => _promoCode;
        set { if (SetField(ref _promoCode, value)) OnPropertyChanged(nameof(CanApplyPromo)); }
    }

    public string PromoMessage
    {
        get => _promoMessage;
        private set => SetField(ref _promoMessage, value);
    }

    public bool PromoIsSuccess
    {
        get => _promoIsSuccess;
        private set => SetField(ref _promoIsSuccess, value);
    }

    public bool IsApplyingPromo
    {
        get => _isApplyingPromo;
        private set { if (SetField(ref _isApplyingPromo, value)) OnPropertyChanged(nameof(CanApplyPromo)); }
    }
    public bool CanApplyPromo => IsAuthenticated && !IsApplyingPromo && !string.IsNullOrWhiteSpace(PromoCode);

    public bool CanParseProfile => !IsParsingProfile && !string.IsNullOrWhiteSpace(ResumeText);

    public bool IsParsingProfile
    {
        get => _isParsingProfile;
        private set { if (SetField(ref _isParsingProfile, value)) OnPropertyChanged(nameof(CanParseProfile)); }
    }

    public string ProfileParseStatus
    {
        get => _profileParseStatus;
        private set => SetField(ref _profileParseStatus, value);
    }

    // ── Subscription Display (live, from SubscriptionService) ──
    private SubscriptionService Sub => SubscriptionService.Shared;

    /// <summary>
    /// Plan comparison cards rendered in the Subscription tab. Populated from the live
    /// Supabase plan list (SubscriptionService.AllPlans) — identical source to macOS
    /// SubscriptionView.planComparisonSection. Falls back to the canonical default plans
    /// when the network list has not loaded yet, so the cards are never empty or wrong.
    /// </summary>
    public ObservableCollection<PlanCardModel> PlanCards { get; } = [];

    public bool IsAnnualBilling
    {
        get => _isAnnualBilling;
        set
        {
            if (!SetField(ref _isAnnualBilling, value)) return;
            var updated = PlanCardModel.Build(Sub, value);
            if (PlanCards.Count == updated.Count && PlanCards.Select(c => c.Id).SequenceEqual(updated.Select(c => c.Id)))
                for (int i = 0; i < updated.Count; i++) PlanCards[i].UpdateBilling(updated[i]);
            else RebuildPlanCards();
            OnPropertyChanged(nameof(IsMonthlyBilling));
        }
    }

    public bool IsMonthlyBilling
    {
        get => !IsAnnualBilling;
        set
        {
            if (value) IsAnnualBilling = false;
        }
    }

    public string SubscriptionPageSubtitle => IsAuthenticated
        ? "Choose the right amount of room for your next meeting."
        : "Simple plans for clearer, more confident meetings.";

    public string CurrentPlanPriceText
    {
        get
        {
            if (Sub.IsFreePlan) return "Free Tier";
            var plan = Sub.CurrentPlan;
            return plan is null ? "Plan access" : $"{Sub.FormatPrice(plan.PriceUsdCents, plan.PriceBdtCents)} /mo";
        }
    }

    private Windows.UI.Color CurrentPlanAccent => Sub.PlanId switch
    {
        "starter" => Windows.UI.Color.FromArgb(255, 91, 155, 255),
        "pro" => Windows.UI.Color.FromArgb(255, 0xFF, 0x9D, 0x5C),
        "unlimited" => Windows.UI.Color.FromArgb(255, 0xF2, 0xBF, 0x40),
        _ => Windows.UI.Color.FromArgb(255, 0x9A, 0x9A, 0x9A),
    };

    private static Microsoft.UI.Xaml.Media.SolidColorBrush AccentBrush(Windows.UI.Color c, byte alpha = 255) =>
        new(Windows.UI.Color.FromArgb(alpha, c.R, c.G, c.B));

    public Microsoft.UI.Xaml.Media.SolidColorBrush CurrentPlanAccentBrush => AccentBrush(CurrentPlanAccent);
    public Microsoft.UI.Xaml.Media.SolidColorBrush CurrentPlanTileBrush => AccentBrush(CurrentPlanAccent, 38);
    public Microsoft.UI.Xaml.Media.SolidColorBrush CurrentPlanBadgeFill => AccentBrush(CurrentPlanAccent, 36);
    public Microsoft.UI.Xaml.Media.SolidColorBrush CurrentPlanBadgeStroke => AccentBrush(CurrentPlanAccent, 77);
    public Visibility CurrentPlanBadgeVisibility => Sub.PlanId is "starter" or "pro" or "unlimited" ? Visibility.Visible : Visibility.Collapsed;

    /// <summary>"$19.99" — the suffix is its own, smaller run, like the Mac's baseline-aligned "/mo".</summary>
    public string CurrentPlanPriceValueText
    {
        get
        {
            if (Sub.IsFreePlan) return "Free Tier";
            var plan = Sub.CurrentPlan;
            return plan is null ? "Plan access" : Sub.FormatPrice(plan.PriceUsdCents, plan.PriceBdtCents);
        }
    }
    public Visibility CurrentPlanPriceSuffixVisibility => !Sub.IsFreePlan && Sub.CurrentPlan is not null ? Visibility.Visible : Visibility.Collapsed;

    public string CurrentPlanStatusText => Sub.IsFreePlan
        ? "Upgrade for full access"
        : Sub.Subscription is null ? "Plan access" : "Active subscription";

    public string CancellationActionText => Sub.Subscription?.CancelAtPeriodEnd == true
        ? "Renew subscription" : "Cancel subscription";
    // Only a Stripe-billed subscription has a period end; a plan granted
    // directly has nothing to cancel or manage, so those actions would only fail.
    private bool HasBillingPeriod => !string.IsNullOrEmpty(Sub.Subscription?.CurrentPeriodEnd);
    public Visibility BillingPeriodVisibility => HasBillingPeriod ? Visibility.Visible : Visibility.Collapsed;
    public Visibility CancellationActionVisibility => !Sub.IsFreePlan && HasBillingPeriod &&
        (Sub.Subscription?.Status is "active" or "trialing" or "past_due")
        ? Visibility.Visible : Visibility.Collapsed;

    public string SubscriptionRenewalText
    {
        get
        {
            if (Sub.Subscription?.CurrentPeriodEnd is { } end && DateTimeOffset.TryParse(end, out var date))
            {
                return Sub.Subscription.CancelAtPeriodEnd == true
                    ? $"Ends {date.LocalDateTime:MMM d}"
                    : $"Renews {date.LocalDateTime:MMM d}";
            }
            return "Plan active";
        }
    }

    public string CreditAllowanceText => "Monthly credit allowance";
    // macOS heroStatusCard: one big number, the meeting time it buys, and the
    // allowance underneath. The fine print sits behind an info icon's tooltip.
    public Visibility SubscriptionSubtitleVisibility => IsAuthenticated ? Visibility.Collapsed : Visibility.Visible;
    public string HeroCreditsLeftValue => Sub.CreditLimit < 0 ? "Unlimited"
        : $"{Math.Max(0, Sub.CreditLimit - (int)Math.Round(Sub.CreditsUsed + Sub.PendingLocalCredits)) + (int)Sub.PackCreditsAvailable:N0}";
    public string HeroMeetingTimeText
    {
        get
        {
            if (Sub.CreditLimit < 0) return string.Empty;
            var remaining = Math.Max(0, Sub.CreditLimit - Sub.CreditsUsed - Sub.PendingLocalCredits) + Sub.PackCreditsAvailable;
            return remaining <= 0 ? "No meeting time left" : $"{MeetingTimeText.Describe(remaining).Replace("about ", "~")} of meetings";
        }
    }
    public string HeroUsedOfLimitText => Sub.CreditLimit > 0
        ? $"{(int)Math.Round(Sub.CreditsUsed + Sub.PendingLocalCredits):N0} of {Sub.CreditLimit:N0} used this month"
        : string.Empty;
    public Visibility HeroMeterVisibility => Sub.CreditLimit > 0 ? Visibility.Visible : Visibility.Collapsed;
    public string HeroFinePrintText => (HasPendingAIUsage ? "AI usage pending; your balance updates after processing. " : "")
        + "Charges sync from the server. Interrupted requests may use an estimate. Audio and AI actions use credits separately.";
    public string HeroBoostText => $"+{Sub.PackCreditsAvailable:N0} Boost";
    // "Billed yearly" sat beside Monthly too; the saving is the reason to look at Annual.
    public string AnnualSavingsText
    {
        get
        {
            var best = Sub.AllPlans.Where(p => p.PriceUsdCents > 0 && p.AnnualPriceUsdCents > 0)
                .Select(p => 1 - p.AnnualPriceUsdCents / (double)(p.PriceUsdCents * 12))
                .DefaultIfEmpty(0).Max();
            return best >= 0.01 ? $"Save {Math.Round(best * 100):0}%" : string.Empty;
        }
    }
    public Visibility AnnualSavingsVisibility => string.IsNullOrEmpty(AnnualSavingsText) ? Visibility.Collapsed : Visibility.Visible;
    public string RequestsThisPeriodText => $"{Sub.UsageSummary?.TotalRequests ?? 0} requests this period";
    public string CreditsLeftText => Sub.CreditLimit < 0 ? "Credits left: unlimited" :
        $"Credits left: {Math.Max(0, Sub.CreditLimit - (int)Math.Round(Sub.CreditsUsed + Sub.PendingLocalCredits)) + (int)Sub.PackCreditsAvailable:N0}";
    public bool HasPendingAIUsage => Sub.PendingAIRequests > 0;
    public string CreditUsageSummaryText
    {
        get
        {
            var used = (int)Math.Round(Sub.CreditsUsed + Sub.PendingLocalCredits);
            return Sub.CreditLimit < 0
                ? $"{used} used · unlimited left"
                : $"{used} used · {Math.Max(0, Sub.CreditLimit - used)} left";
        }
    }

    public string CreditUsagePercentBadgeText => Sub.CreditLimit > 0 ? $"{(int)Math.Round(Sub.UsagePercent * 100)}% used" : string.Empty;
    public string PackBoostText => $"{Sub.PackCreditsAvailable:0} pack credits";
    public bool ShowPackBoost => Sub.PackCreditsAvailable > 0;
    // macOS tierIconName / tierAccentColor / planBadge.
    public string CurrentPlanTierGlyph => Sub.PlanId switch
    {
        "starter" => "bolt-fill",
        "pro" => "star-fill",
        "unlimited" => "crown-fill",
        _ => "ph:user-fill"
    };

    public List<CreditPackRow> CreditPacks => Sub.CreditPacks;
    public string PackCreditsAvailableText =>
        $"{Sub.PackCreditsAvailable:0} active";

    public string CreditPackPriceText(CreditPackRow pack) =>
        $"{Sub.FormatPrice(pack.PriceUsdCents, pack.PriceBdtCents)} one time";

    public string CreditPackButtonText => "Buy credits";

    public bool CreditPackPurchaseAvailable => SupabaseService.Shared.IsAuthenticated && !Sub.IsFreePlan;
    /// <summary>Credit Boost packs are sold to paid plans only.</summary>
    public bool ShowCreditBoosts => IsAuthenticated && !Sub.IsFreePlan;

    private void RebuildPlanCards()
    {
        var updated = PlanCardModel.Build(Sub, IsAnnualBilling);
        if (PlanCards.Count == updated.Count && PlanCards.Zip(updated).All(pair => pair.First.HasSamePlanDetails(pair.Second)))
        {
            for (int i = 0; i < updated.Count; i++) PlanCards[i].UpdateBilling(updated[i]);
            return;
        }
        PlanCards.Clear();
        foreach (var card in updated) PlanCards.Add(card);
    }

    public string PlanBadgeText => Sub.PlanId switch
    {
        "starter" => "STARTER",
        "pro" => "PRO",
        "unlimited" => "PREMIUM",
        _ => "FREE"
    };

    public string PlanNameText => Sub.CurrentPlan?.Name ?? "Free Plan";

    public string PlanDescriptionText
    {
        get
        {
            var limit = Sub.CreditLimit;
            if (limit < 0) return "Unlimited usage";
            return $"{limit} credits per month";
        }
    }

    public string QuestionsUsedText
    {
        get
        {
            var requests = Sub.UsageSummary?.TotalRequests ?? 0;
            return Sub.IsFreePlan ? $"{requests} / 25" : $"{requests}";
        }
    }

    public string CreditsUsedText
    {
        get
        {
            var used = (int)Math.Round(Sub.CreditsUsed + Sub.PendingLocalCredits);
            return $"{used} credits" + (Sub.PendingAIRequests > 0 ? " · AI usage pending" : "");
        }
    }

    public string ResetDateText
    {
        get
        {
            if (Sub.Subscription?.CurrentPeriodEnd is { } end && DateTimeOffset.TryParse(end, out var dt))
                return dt.LocalDateTime.ToString("MMM d");
            return "Auto-renews next month";
        }
    }

    public string UsagePercentText => $"{(int)Math.Round(Sub.UsagePercent * 100)}%";
    // macOS CreditRunway: colour follows the meeting time left, not "% used".
    public CreditRunwayLevel RunwayLevel => Sub.CreditLimit <= 0 ? CreditRunwayLevel.Normal
        : CreditRunway.Level(Math.Max(0, Sub.CreditLimit - Sub.CreditsUsed - Sub.PendingLocalCredits) + Sub.PackCreditsAvailable, Sub.CreditLimit);
    private static readonly Windows.UI.Color RunwayOrange = Windows.UI.Color.FromArgb(255, 0xFF, 0x55, 0x00);
    private static readonly Windows.UI.Color RunwayRed = Windows.UI.Color.FromArgb(255, 0xF8, 0x71, 0x71);
    /// <summary>Big number and meeting time: primary text normally, orange when low, red when almost out.</summary>
    public Microsoft.UI.Xaml.Media.Brush HeroRunwayBrush => RunwayLevel switch
    {
        CreditRunwayLevel.Critical => new Microsoft.UI.Xaml.Media.SolidColorBrush(RunwayRed),
        CreditRunwayLevel.Low => new Microsoft.UI.Xaml.Media.SolidColorBrush(RunwayOrange),
        // The settings window's own TextPrimary (#F5F5F7); the app-level key follows the
        // system theme and would turn dark on this always-dark page.
        _ => new Microsoft.UI.Xaml.Media.SolidColorBrush(Windows.UI.Color.FromArgb(255, 0xF5, 0xF5, 0xF7)),
    };
    public string HeroRunwayWarningText
    {
        get
        {
            if (RunwayLevel == CreditRunwayLevel.Normal) return string.Empty;
            var refill = Sub.CreditsResetAt is { } date ? $" Refills {date.ToLocalTime():MMM d}." : "";
            var way = Sub.IsFreePlan ? " Upgrade for more each month." : " A Boost below can cover the next meeting.";
            return (RunwayLevel == CreditRunwayLevel.Critical ? "Almost out." : "Running low.") + refill + way;
        }
    }
    public Visibility HeroRunwayWarningVisibility => RunwayLevel == CreditRunwayLevel.Normal ? Visibility.Collapsed : Visibility.Visible;
    public string HeroRunwayWarningGlyph => RunwayLevel == CreditRunwayLevel.Critical ? "warning" : "info";

    public Microsoft.UI.Xaml.Media.Brush UsageGradientBrush
    {
        get
        {
            var (a, b) = RunwayLevel switch
            {
                CreditRunwayLevel.Critical => (RunwayRed, RunwayOrange),
                CreditRunwayLevel.Low => (RunwayOrange, Windows.UI.Color.FromArgb(255, 0xFF, 0x9D, 0x5C)),
                _ => (Windows.UI.Color.FromArgb(255, 0x34, 0xD3, 0x99), Windows.UI.Color.FromArgb(255, 0x4D, 0xD9, 0x80)),
            };
            return new Microsoft.UI.Xaml.Media.LinearGradientBrush
            {
                StartPoint = new Windows.Foundation.Point(0, 0.5),
                EndPoint = new Windows.Foundation.Point(1, 0.5),
                GradientStops = { new() { Color = a, Offset = 0 }, new() { Color = b, Offset = 1 } },
            };
        }
    }

    public Microsoft.UI.Xaml.Media.SolidColorBrush UsageAccentBrush => new(
        Sub.UsagePercent > 0.9 ? Windows.UI.Color.FromArgb(255, 0xF8, 0x71, 0x71)
        : Sub.UsagePercent > 0.7 ? Windows.UI.Color.FromArgb(255, 0xFF, 0x55, 0x00)
        : Windows.UI.Color.FromArgb(255, 0x34, 0xD3, 0x99));
    public Microsoft.UI.Xaml.Media.SolidColorBrush UsageBadgeFill => new(
        Sub.UsagePercent > 0.9 ? Windows.UI.Color.FromArgb(46, 0xF8, 0x71, 0x71)
        : Sub.UsagePercent > 0.7 ? Windows.UI.Color.FromArgb(46, 0xFF, 0x55, 0x00)
        : Windows.UI.Color.FromArgb(46, 0x34, 0xD3, 0x99));
    public double UsageProgressBarValue => Math.Clamp(Sub.UsagePercent * 100, 0, 100);

    private void HandleSubscriptionChanged(object? sender, PropertyChangedEventArgs e)
    {
        ClampSelectedModelToPlan();
        OnPropertyChanged(nameof(PlanBadgeText));
        OnPropertyChanged(nameof(PlanNameText));
        OnPropertyChanged(nameof(AccountPlanLine));
        OnPropertyChanged(nameof(PlanDescriptionText));
        OnPropertyChanged(nameof(QuestionsUsedText));
        OnPropertyChanged(nameof(CreditsUsedText));
        OnPropertyChanged(nameof(HasPendingAIUsage));
        OnPropertyChanged(nameof(ResetDateText));
        OnPropertyChanged(nameof(UsagePercentText));
        OnPropertyChanged(nameof(UsageProgressBarValue));
        OnPropertyChanged(nameof(UsageGradientBrush));
        OnPropertyChanged(nameof(UsageAccentBrush));
        OnPropertyChanged(nameof(UsageBadgeFill));
        OnPropertyChanged(nameof(SubscriptionPageSubtitle));
        OnPropertyChanged(nameof(CurrentPlanPriceText));
        OnPropertyChanged(nameof(CurrentPlanStatusText));
        OnPropertyChanged(nameof(SubscriptionRenewalText));
        OnPropertyChanged(nameof(CancellationActionText));
        OnPropertyChanged(nameof(CancellationActionVisibility));
        OnPropertyChanged(nameof(BillingPeriodVisibility));
        OnPropertyChanged(nameof(CreditUsageSummaryText));
        OnPropertyChanged(nameof(CreditsLeftText));
        OnPropertyChanged(nameof(HeroCreditsLeftValue));
        OnPropertyChanged(nameof(HeroMeetingTimeText));
        OnPropertyChanged(nameof(HeroUsedOfLimitText));
        OnPropertyChanged(nameof(HeroMeterVisibility));
        OnPropertyChanged(nameof(HeroFinePrintText));
        OnPropertyChanged(nameof(HeroBoostText));
        OnPropertyChanged(nameof(RunwayLevel));
        OnPropertyChanged(nameof(HeroRunwayBrush));
        OnPropertyChanged(nameof(HeroRunwayWarningText));
        OnPropertyChanged(nameof(HeroRunwayWarningVisibility));
        OnPropertyChanged(nameof(HeroRunwayWarningGlyph));
        OnPropertyChanged(nameof(AnnualSavingsText));
        OnPropertyChanged(nameof(AnnualSavingsVisibility));
        OnPropertyChanged(nameof(RequestsThisPeriodText));
        OnPropertyChanged(nameof(CreditUsagePercentBadgeText));
        OnPropertyChanged(nameof(PackBoostText));
        OnPropertyChanged(nameof(ShowPackBoost));
        OnPropertyChanged(nameof(CurrentPlanTierGlyph));
        OnPropertyChanged(nameof(CurrentPlanAccentBrush));
        OnPropertyChanged(nameof(CurrentPlanTileBrush));
        OnPropertyChanged(nameof(CurrentPlanBadgeFill));
        OnPropertyChanged(nameof(CurrentPlanBadgeStroke));
        OnPropertyChanged(nameof(CurrentPlanBadgeVisibility));
        OnPropertyChanged(nameof(CurrentPlanPriceValueText));
        OnPropertyChanged(nameof(CurrentPlanPriceSuffixVisibility));
        OnPropertyChanged(nameof(CanCreateProfile));
        OnPropertyChanged(nameof(ProfileLimitDescription));
        OnPropertyChanged(nameof(CreditPackPurchaseAvailable));
        OnPropertyChanged(nameof(CreditPackButtonText));
        RebuildPlanCards();
        OnPropertyChanged(nameof(CreditPacks));
        OnPropertyChanged(nameof(PackCreditsAvailableText));
        OnPropertyChanged(nameof(CreditPackPurchaseAvailable));
        OnPropertyChanged(nameof(ShowCreditBoosts));
    }

    private void HandleProfileManagerChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(ProfileManager.ActiveProfile))
        {
            RefreshProfileFields();
            OnPropertyChanged(nameof(ActiveProfile));
            OnPropertyChanged(nameof(ActiveProfileName));
            OnPropertyChanged(nameof(ProfileName));
        }

        if (e.PropertyName == nameof(ProfileManager.Profiles))
        {
            OnPropertyChanged(nameof(Profiles));
            Profiles.CollectionChanged -= HandleProfilesChanged;
            Profiles.CollectionChanged += HandleProfilesChanged;
        }

        NotifyProfileStateChanged();
    }

    private void HandleProfilesChanged(object? sender, System.Collections.Specialized.NotifyCollectionChangedEventArgs e)
        => NotifyProfileStateChanged();

    private void NotifyProfileStateChanged()
    {
        OnPropertyChanged(nameof(Profiles));
        OnPropertyChanged(nameof(CanDeleteActiveProfile));
        OnPropertyChanged(nameof(CanCreateProfile));
        OnPropertyChanged(nameof(ProfileLimitDescription));
    }

    // ── Command Implementations ───────────────────────────────
    private static void OpenAuthWindow()
    {
        EventBus.Shared.PublishOpenAuthRequested();
    }

    private static async void SignOut()
    {
        try
        {
            await SupabaseService.Shared.SignOutAsync();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Sign out failed", ex);
        }
    }

    private static void ClearCache()
    {
        ResponseCache.Shared.Clear();
    }

    // Public so the View can gate these behind a confirmation dialog (irreversible actions).
    public void DeleteAllSessions()
    {
        SessionStore.Shared.DeleteAll();
        SessionHistory.Clear();
        Sessions.Clear();
        SelectedSession = null;
        NotifyHistoryChanged();
    }

    /// <summary>
    /// Full reset matching macOS HistoryDataView.wipeAllData(): clears the response cache,
    /// every saved session, all profiles, resets preferences, and signs the user out.
    /// </summary>
    public async Task WipeAllDataAsync()
    {
        ResponseCache.Shared.Clear();
        SessionStore.Shared.WipeAllData();
        ProfileManager.Shared.WipeAllData();
        AppPreferences.Shared.Reset();
        try { await SupabaseService.Shared.SignOutAsync(); } catch { /* best-effort */ }

        SessionHistory.Clear();
        Sessions.Clear();
        SelectedSession = null;
        NotifyHistoryChanged();
    }

    /// <summary>
    /// Deletes the account on the server, then wipes everything local exactly as
    /// <see cref="WipeAllDataAsync"/> does. Throws <see cref="AccountDeletionException"/>
    /// when the server refuses; an unknown response does not establish deletion outcome. macOS parity: HistoryDataView.deleteAccount().
    /// </summary>
    public async Task DeleteAccountAsync()
    {
        await SupabaseService.Shared.DeleteAccountAsync();
        await WipeAllDataAsync();
    }

    private async void ApplyPromoCode()
    {
        if (!CanApplyPromo) return;
        IsApplyingPromo = true;
        PromoMessage = string.Empty;
        try
        {
            var (isValid, discountPercent, errorMessage) =
                await SubscriptionService.Shared.ValidatePromoCodeAsync(PromoCode);

            if (isValid)
            {
                PromoMessage = discountPercent is > 0
                    ? $"Code checked — {discountPercent}% off the first payment of a new subscription."
                    : "Promo code is valid. Continue to checkout to use it.";
                PromoIsSuccess = true;
            }
            else
            {
                PromoMessage = errorMessage ?? "That code is unavailable for this purchase.";
                PromoIsSuccess = false;
            }
        }
        catch (Exception ex)
        {
            PromoMessage = ErrorPresentation.Message(ex, "Couldn’t check that promo code. Check your connection and try again.");
            PromoIsSuccess = false;
        }
        finally { IsApplyingPromo = false; }
    }

    private async void RefreshSubscription()
    {
        try
        {
            await SubscriptionService.Shared.RefreshAsync();
            CanContactBillingSupport = false;
            BillingMessage = string.Empty;
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Refresh subscription failed", ex);
            SetBillingFailure(ex, "Couldn’t refresh your subscription. Check your connection and try Refresh again.");
        }
        OnPropertyChanged(nameof(AccountStatusText));
        HandleSubscriptionChanged(this, new PropertyChangedEventArgs(null));
    }

    private async Task OpenUpgradeUrlAsync(string planId)
    {
        BillingMessage = string.Empty;
        try
        {
            var url = await SubscriptionService.Shared.CreateCheckoutUrlAsync(
                planId,
                promoCode: string.IsNullOrWhiteSpace(PromoCode) ? null : PromoCode,
                billingInterval: IsAnnualBilling ? "annual" : "monthly");
            Process.Start(new ProcessStartInfo { FileName = url, UseShellExecute = true });
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to open checkout", ex);
            SetBillingFailure(ex, "Couldn’t open checkout. Check your connection and try again. Check your subscription before retrying if you already completed payment.");
        }
    }

    private async Task OpenCreditPackCheckoutAsync(string packId)
    {
        BillingMessage = string.Empty;
        try
        {
            var url = await SubscriptionService.Shared.CreateCreditPackCheckoutUrlAsync(packId);
            Process.Start(new ProcessStartInfo { FileName = url, UseShellExecute = true });
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to open credit-pack checkout", ex);
            SetBillingFailure(ex, "Couldn’t open credit checkout. Check your connection and try again. Check your credit balance before retrying if you already completed payment.");
        }
    }

    private async Task OpenBillingPortalAsync()
    {
        BillingMessage = string.Empty;
        try
        {
            var url = await SubscriptionService.Shared.CreatePortalUrlAsync();
            Process.Start(new ProcessStartInfo { FileName = url, UseShellExecute = true });
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to open billing portal", ex);
            SetBillingFailure(ex, "Couldn’t open billing management. Check your connection and try again.");
        }
    }

    private void HandleSupabaseStateChanged(object? sender, System.ComponentModel.PropertyChangedEventArgs e)
    {
        OnPropertyChanged(nameof(IsAuthenticated));
        OnPropertyChanged(nameof(ShowCreditBoosts));
        OnPropertyChanged(nameof(SubscriptionSubtitleVisibility));
        OnPropertyChanged(nameof(CanApplyPromo));
        OnPropertyChanged(nameof(CurrentUserEmail));
        OnPropertyChanged(nameof(CurrentUserName));
        OnPropertyChanged(nameof(AccountStatusText));
        OnPropertyChanged(nameof(AccountDisplayName));
        OnPropertyChanged(nameof(AccountInitial));
        OnPropertyChanged(nameof(AccountPlanLine));
        OnPropertyChanged(nameof(CreditPackPurchaseAvailable));
    }

    public void Dispose()
    {
        if (App.Current?.Updates is { } updates) updates.StatusChanged -= HandleUpdateStatusChanged;
        _diagnosticsCopyTimer?.Stop();
        EventBus.Shared.OnWarning -= HandleStorageWarning;
        SupabaseService.Shared.PropertyChanged -= HandleSupabaseStateChanged;
        SubscriptionService.Shared.PropertyChanged -= HandleSubscriptionChanged;
        ProfileManager.Shared.PropertyChanged -= HandleProfileManagerChanged;
        ProfileManager.Shared.Profiles.CollectionChanged -= HandleProfilesChanged;
        LocalWebServer.Shared.PropertyChanged -= HandleCompanionServerChanged;
        EventBus.Shared.OnResponseComplete -= HandleSessionStatsEvent;
        EventBus.Shared.OnSessionEvent -= HandleSessionStatsEvent;
        EventBus.Shared.OnSystemAudioStateChanged -= HandleSystemAudioStateChanged;
        _companionCopyTimer?.Stop();
    }

    private void OnPropertyChanged([CallerMemberName] string? name = null)
        => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));

    private bool SetField<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return false;
        field = value;
        OnPropertyChanged(name);
        return true;
    }
}
