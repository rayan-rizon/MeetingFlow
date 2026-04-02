using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Threading.Tasks;
using System.Windows.Input;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.ViewModels;

/// <summary>
/// Settings surface for the WinUI 3 shell.
/// Mirrors macOS SettingsView (8 tabs) and WPF SettingsViewModel.
/// </summary>
public sealed class SettingsViewModel : INotifyPropertyChanged, IDisposable
{
    // ── Tab indices (9-tab WinUI layout: Subscription added at 6) ──
    public const int ProfileTabIndex = 0;
    public const int AiTabIndex = 1;
    public const int AudioTabIndex = 2;
    public const int AppearanceTabIndex = 3;
    public const int PrivacyTabIndex = 4;
    public const int HistoryTabIndex = 5;
    public const int SubscriptionTabIndex = 6;
    public const int MobileSyncTabIndex = 7;
    public const int AboutTabIndex = 8;

    private int _selectedTabIndex;
    private string _promoCode = string.Empty;
    private string _promoMessage = string.Empty;
    private bool _promoIsSuccess;
    private bool _isApplyingPromo;
    private bool _isParsingProfile;
    private string _profileParseStatus = string.Empty;
    private double _whisperDownloadProgress;
    private bool _isDownloadingWhisper;

    public SettingsViewModel()
    {
        SignInCommand = new WinUIRelayCommand(OpenAuthWindow);
        SignOutCommand = new WinUIRelayCommand(SignOut);
        ClearCacheCommand = new WinUIRelayCommand(ClearCache);
        DeleteAllSessionsCommand = new WinUIRelayCommand(DeleteAllSessions);
        WipeAllDataCommand = new WinUIRelayCommand(WipeAllData);
        ApplyPromoCodeCommand = new WinUIRelayCommand(ApplyPromoCode);
        RefreshSubscriptionCommand = new WinUIRelayCommand(RefreshSubscription);
        UpgradePlanCommand = new WinUIRelayCommand<string>(planId =>
        {
            if (!string.IsNullOrWhiteSpace(planId))
                _ = OpenUpgradeUrlAsync(planId);
        });
        OpenBillingPortalCommand = new WinUIRelayCommand(() =>
            Process.Start(new ProcessStartInfo { FileName = "https://billing.stripe.com/p/login/test", UseShellExecute = true }));

        DeleteSessionCommand = new WinUIRelayCommand<SessionHistoryItem>(item =>
        {
            if (item is null) return;
            SessionStore.Shared.Delete(item.Session.Id);
            Sessions.Remove(item);
            if (SelectedSession?.Session.Id == item.Session.Id)
                SelectedSession = null;
            OnPropertyChanged(nameof(SessionCountText));
        });

        SelectSessionCommand = new WinUIRelayCommand<SessionHistoryItem>(item =>
        {
            SelectedSession = item;
        });

        SupabaseService.Shared.PropertyChanged += HandleSupabaseStateChanged;
        EventBus.Shared.OnResponseComplete += _ => OnPropertyChanged(nameof(SessionStatsText));
        EventBus.Shared.OnSessionEvent += _ => OnPropertyChanged(nameof(SessionStatsText));
    }

    /// <summary>Load sessions from disk — call when the History tab becomes visible.</summary>
    public void LoadSessions()
    {
        Sessions.Clear();
        var all = SessionStore.Shared.LoadAll();
        foreach (var s in all)
        {
            var report = s.Report is not null ? MeetingReportModel.Build(s) : null;
            Sessions.Add(new SessionHistoryItem(s, report));
        }
        OnPropertyChanged(nameof(SessionCountText));
        OnPropertyChanged(nameof(HasAnySessions));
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
    public ICommand DeleteAllSessionsCommand { get; }
    public ICommand WipeAllDataCommand { get; }
    public ICommand ApplyPromoCodeCommand { get; }
    public ICommand RefreshSubscriptionCommand { get; }
    public ICommand UpgradePlanCommand { get; }
    public ICommand OpenBillingPortalCommand { get; }

    // ── Session History ───────────────────────────────────────
    public ObservableCollection<string> SessionHistory { get; } = [];
    public ObservableCollection<SessionHistoryItem> Sessions { get; } = [];
    public string SessionCountText => $"{Sessions.Count} sessions";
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
    public string SelectedSessionProfile => _selectedSession?.ProfileName ?? string.Empty;
    public string SelectedSessionDateLine => _selectedSession is { } s
        ? $"{s.DateText} · {s.QuestionCountText}" : string.Empty;
    public IReadOnlyList<ConversationTurn> SelectedTranscriptTurns => _selectedSession?.Session.Turns ?? [];
    public MeetingReportModel? SelectedReport => _selectedSession?.Report;
    public bool SelectedReportAvailable => _selectedSession?.Report is not null;

    public ICommand DeleteSessionCommand { get; }
    public ICommand SelectSessionCommand { get; }

    // ── Profile ───────────────────────────────────────────────
    public string ProfileName
    {
        get => AppPreferences.Shared.UserName;
        set { AppPreferences.Shared.UserName = value; OnPropertyChanged(); }
    }

    public string Role
    {
        get => AppPreferences.Shared.JobRole;
        set { AppPreferences.Shared.JobRole = value; OnPropertyChanged(); }
    }

    public string CompanyName
    {
        get => AppPreferences.Shared.CompanyName;
        set { AppPreferences.Shared.CompanyName = value; OnPropertyChanged(); }
    }

    public string JobDescription
    {
        get => AppPreferences.Shared.JobDescription;
        set { AppPreferences.Shared.JobDescription = value; OnPropertyChanged(); }
    }

    public string ResumeText
    {
        get => AppPreferences.Shared.ResumeText;
        set { AppPreferences.Shared.ResumeText = value; OnPropertyChanged(); }
    }

    // ── AI Model Options ──────────────────────────────────────
    public List<string> ModelOptions { get; } =
    [
        "gemini-2.5-flash",
        "gemini-2.5-pro",
        "gemini-2.0-flash",
        "gemini-2.5-flash-lite",
    ];

    public string SelectedModel
    {
        get => AppPreferences.Shared.SelectedModel;
        set { AppPreferences.Shared.SelectedModel = value; OnPropertyChanged(); }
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

    // ── Response Style ────────────────────────────────────────
    public List<string> ToneOptions { get; } =
    [
        "Balanced", "Formal & Professional", "Friendly & Casual",
        "Highly Technical", "Executive/Strategic"
    ];

    public List<string> ResponseLengthOptions { get; } =
    [
        "Concise & Direct", "Detailed & Thorough", "Comprehensive"
    ];

    public List<string> MeetingTypeOptions { get; } =
    [
        "Interview", "Business Meeting", "Casual Conversation",
        "Presentation/Speech", "Networking Event", "Sales / Client Meeting",
        "Team Sync / Standup", "1:1 Meeting", "Brainstorming / Ideation",
        "Project Planning", "Training / Workshop", "Customer Support / Success", "General"
    ];

    public string Tone
    {
        get => AppPreferences.Shared.ResponseTone;
        set { AppPreferences.Shared.ResponseTone = value; OnPropertyChanged(); }
    }

    public string ResponseLength
    {
        get => AppPreferences.Shared.ResponseLength;
        set { AppPreferences.Shared.ResponseLength = value; OnPropertyChanged(); }
    }

    public string MeetingType
    {
        get => AppPreferences.Shared.MeetingType;
        set { AppPreferences.Shared.MeetingType = value; OnPropertyChanged(); }
    }

    public bool UseBulletPoints
    {
        get => AppPreferences.Shared.UseBulletPoints;
        set { AppPreferences.Shared.UseBulletPoints = value; OnPropertyChanged(); }
    }

    public bool SimpleLanguage
    {
        get => AppPreferences.Shared.SimpleLanguage;
        set { AppPreferences.Shared.SimpleLanguage = value; OnPropertyChanged(); }
    }

    // ── STT Engine ────────────────────────────────────────────
    public List<string> STTEngineOptions { get; } =
    [
        "whisper", "gpt4o_mini_transcribe"
    ];

    public List<string> STTEngineDisplayOptions { get; } =
    [
        "Local Whisper Model", "GPT-4o-mini (Cloud)"
    ];

    public string SelectedSTTEngine
    {
        get => AppPreferences.Shared.TranscriptionEngine;
        set
        {
            AppPreferences.Shared.TranscriptionEngine = value;
            OnPropertyChanged();
            OnPropertyChanged(nameof(ShowWhisperModelSelector));
            OnPropertyChanged(nameof(SelectedSTTEngineDescription));
            OnPropertyChanged(nameof(SelectedSTTEngineAccuracy));
            OnPropertyChanged(nameof(SelectedSTTEngineLatency));
        }
    }

    public string SelectedSTTEngineDescription => SelectedSTTEngine switch
    {
        "gpt4o_mini_transcribe" => "Cloud-based transcription via OpenAI. High accuracy, requires internet.",
        _ => "Local high-accuracy AI transcription. Runs entirely on your device."
    };

    public bool ShowWhisperModelSelector => string.Equals(SelectedSTTEngine, "whisper", StringComparison.OrdinalIgnoreCase);

    public string SelectedSTTEngineAccuracy => SelectedSTTEngine switch
    {
        "gpt4o_mini_transcribe" => "98%",
        _ => "94%"
    };

    public string SelectedSTTEngineLatency => SelectedSTTEngine switch
    {
        "gpt4o_mini_transcribe" => "800 ms",
        _ => "120 ms (local)"
    };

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

    // ── Audio ─────────────────────────────────────────────────
    public bool EnableSystemAudio
    {
        get => AppPreferences.Shared.EnableSystemAudio;
        set { AppPreferences.Shared.EnableSystemAudio = value; OnPropertyChanged(); }
    }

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

    public List<string> MeetingAudioLanguageOptions { get; } =
    [
        "English", "Spanish", "French", "German", "Japanese",
        "Chinese (Simplified)", "Hindi", "Portuguese", "Arabic", "Korean",
        "Italian", "Dutch", "Russian", "Turkish", "Polish",
        "Swedish", "Danish", "Norwegian", "Finnish", "Bengali"
    ];

    public string MeetingAudioLanguage
    {
        get => AppPreferences.Shared.MeetingAudioLanguage;
        set { AppPreferences.Shared.MeetingAudioLanguage = value; OnPropertyChanged(); }
    }

    // ── Appearance ────────────────────────────────────────────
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

    public double OverlayOpacity
    {
        get => AppPreferences.Shared.OverlayOpacity;
        set
        {
            AppPreferences.Shared.OverlayOpacity = Math.Clamp(value, 0.5, 1.0);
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

    public bool EnableProcessDisguise
    {
        get => AppPreferences.Shared.EnableProcessDisguise;
        set { AppPreferences.Shared.EnableProcessDisguise = value; OnPropertyChanged(); }
    }

    // ── Auth / Account ────────────────────────────────────────
    public bool IsAuthenticated => SupabaseService.Shared.IsAuthenticated;
    public string CurrentUserEmail => SupabaseService.Shared.CurrentUser?.Email ?? "—";
    public string CurrentUserName => SupabaseService.Shared.CurrentUser?.FullName ?? "—";

    public string AccountStatusText => IsAuthenticated
        ? $"Signed in as {CurrentUserEmail}"
        : "Not signed in — sign in to use AI and cloud features";

    // ── Subscription / Promo ──────────────────────────────────
    public string PromoCode
    {
        get => _promoCode;
        set => SetField(ref _promoCode, value);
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
        private set => SetField(ref _isApplyingPromo, value);
    }

    public bool IsParsingProfile
    {
        get => _isParsingProfile;
        private set => SetField(ref _isParsingProfile, value);
    }

    public string ProfileParseStatus
    {
        get => _profileParseStatus;
        private set => SetField(ref _profileParseStatus, value);
    }

    public string PlanBadgeText => "FREE";
    public string PlanNameText => "Free Plan";
    public string PlanDescriptionText => "25 questions per month";
    public string QuestionsUsedText => "0 / 25";
    public string CreditsUsedText => "0 min";
    public string ResetDateText => "Auto-renews next month";
    public string UsagePercentText => "0%";
    public double UsageProgressBarValue => 0.0;

    // ── Command Implementations ───────────────────────────────
    private static void OpenAuthWindow()
    {
        EventBus.Shared.PublishOpenAuthRequested();
    }

    private static async void SignOut()
    {
        await SupabaseService.Shared.SignOutAsync();
    }

    private static void ClearCache()
    {
        ResponseCache.Shared.Clear();
    }

    private void DeleteAllSessions()
    {
        SessionStore.Shared.DeleteAll();
        SessionHistory.Clear();
        Sessions.Clear();
        SelectedSession = null;
        OnPropertyChanged(nameof(SessionCountText));
    }

    private static void WipeAllData()
    {
        ResponseCache.Shared.Clear();
        AppPreferences.Shared.Reset();
    }

    private async void ApplyPromoCode()
    {
        if (!IsAuthenticated || string.IsNullOrWhiteSpace(PromoCode)) return;
        IsApplyingPromo = true;
        PromoMessage = string.Empty;
        try
        {
            await Task.Delay(500); // Placeholder — call SubscriptionService
            PromoMessage = "Promo code applied.";
            PromoIsSuccess = true;
        }
        catch (Exception ex)
        {
            PromoMessage = ex.Message;
            PromoIsSuccess = false;
        }
        finally { IsApplyingPromo = false; }
    }

    private async void RefreshSubscription()
    {
        if (!IsAuthenticated) return;
        await Task.Delay(200); // Placeholder — call SubscriptionService
        OnPropertyChanged(nameof(AccountStatusText));
    }

    private async Task OpenUpgradeUrlAsync(string planId)
    {
        _ = planId;
        await Task.CompletedTask;
        Process.Start(new ProcessStartInfo
        {
            FileName = "https://meetingflow.app/upgrade",
            UseShellExecute = true
        });
    }

    private void HandleSupabaseStateChanged(object? sender, System.ComponentModel.PropertyChangedEventArgs e)
    {
        OnPropertyChanged(nameof(IsAuthenticated));
        OnPropertyChanged(nameof(CurrentUserEmail));
        OnPropertyChanged(nameof(CurrentUserName));
        OnPropertyChanged(nameof(AccountStatusText));
    }

    public void Dispose()
    {
        SupabaseService.Shared.PropertyChanged -= HandleSupabaseStateChanged;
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
