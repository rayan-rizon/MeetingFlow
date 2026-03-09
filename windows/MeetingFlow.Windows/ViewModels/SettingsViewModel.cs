using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Threading.Tasks;
using System.Windows;
using System.IO;
using System.Windows.Input;
using System.Windows.Media.Imaging;
using MeetingFlow.Windows.Services;
using QRCoder;

namespace MeetingFlow.Windows.ViewModels;

/// <summary>
/// Settings surface for the Windows shell, aligned to the macOS information architecture.
/// </summary>
public sealed class SettingsViewModel : INotifyPropertyChanged
{
    public const int ProfileTabIndex = 0;
    public const int SubscriptionTabIndex = 1;
    public const int AiTabIndex = 2;

    private readonly CredentialService _credentials;
    private readonly MeetingSessionService _session;
    private readonly AppPreferences _preferences = AppPreferences.Shared;
    private readonly SubscriptionService _subscription = SubscriptionService.Shared;
    private UserProfileModel _profile;
    private string _promoCode = string.Empty;
    private string _promoMessage = string.Empty;
    private bool _promoIsSuccess;
    private bool _isApplyingPromo;
    private bool _isParsingProfile;
    private string _profileParseStatus = string.Empty;

    public SettingsViewModel(CredentialService credentials, MeetingSessionService session)
    {
        _credentials = credentials;
        _session = session;
        _profile = ProfileManager.Shared.ActiveProfile;

        SignInCommand = new RelayCommand(OpenAuthWindow);
        SignOutCommand = new RelayCommand(SignOut, () => IsAuthenticated);
        RefreshSubscriptionCommand = new RelayCommand(RefreshSubscription);
        UpgradePlanCommand = new RelayCommand(UpgradePlan);
        OpenBillingPortalCommand = new RelayCommand(OpenBillingPortal, () => IsAuthenticated && !_subscription.IsFreePlan);
        ApplyPromoCodeCommand = new RelayCommand(ApplyPromoCode, () => IsAuthenticated && !string.IsNullOrWhiteSpace(PromoCode));
        ParseResumeCommand = new RelayCommand(ParseResume, () => IsAuthenticated && !IsParsingProfile && !string.IsNullOrWhiteSpace(ResumeText));
        ClearCacheCommand = new RelayCommand(ClearCache);
        DeleteSessionCommand = new RelayCommand(DeleteSession);
        DeleteAllSessionsCommand = new RelayCommand(DeleteAllSessions);
        WipeAllDataCommand = new RelayCommand(WipeAllData);
        CopyCompanionLinkCommand = new RelayCommand(CopyCompanionLink, () => LocalWebServer.Shared.LocalUrl is not null);
        OpenCompanionLinkCommand = new RelayCommand(OpenCompanionLink, () => LocalWebServer.Shared.LocalUrl is not null);
        AddProfileCommand = new RelayCommand(AddProfile);

        EventBus.Shared.OnResponseComplete += _ => OnPropertyChanged(nameof(SessionStatsText));
        EventBus.Shared.OnSessionEvent += _ => OnPropertyChanged(nameof(SessionStatsText));
        SupabaseService.Shared.PropertyChanged += HandleSupabaseStateChanged;
        _subscription.PropertyChanged += HandleSubscriptionStateChanged;
        LocalWebServer.Shared.PropertyChanged += HandleCompanionStateChanged;

        _ = LoadInitialDataAsync();
        if (SupabaseService.Shared.IsAuthenticated)
        {
            _ = _subscription.RefreshAsync();
        }
    }

    public event PropertyChangedEventHandler? PropertyChanged;

    public ObservableCollection<MeetingSession> SessionHistory { get; } = [];
    public ObservableCollection<SubscriptionPlanCard> SubscriptionPlans { get; } = [];

    public ICommand SignInCommand { get; }
    public ICommand SignOutCommand { get; }
    public ICommand RefreshSubscriptionCommand { get; }
    public ICommand UpgradePlanCommand { get; }
    public ICommand OpenBillingPortalCommand { get; }
    public ICommand ApplyPromoCodeCommand { get; }
    public ICommand ParseResumeCommand { get; }
    public ICommand ClearCacheCommand { get; }
    public ICommand DeleteSessionCommand { get; }
    public ICommand DeleteAllSessionsCommand { get; }
    public ICommand WipeAllDataCommand { get; }
    public ICommand CopyCompanionLinkCommand { get; }
    public ICommand OpenCompanionLinkCommand { get; }
    public ICommand AddProfileCommand { get; }

    public List<string> ProfileNames =>
        ProfileManager.Shared.Profiles.Select(p => p.ProfileName).ToList();

    public string ActiveProfileName
    {
        get => ProfileManager.Shared.ActiveProfile.ProfileName;
        set
        {
            var profile = ProfileManager.Shared.Profiles.FirstOrDefault(p => p.ProfileName == value);
            if (profile is not null)
            {
                ProfileManager.Shared.SetActiveProfile(profile.Id);
                _profile = profile;
                NotifyProfileChanged();
                OnPropertyChanged(nameof(ActiveProfileName));
            }
        }
    }

    public string ProfileName
    {
        get => _profile.ProfileName;
        set => UpdateProfile(() => _profile.ProfileName, v => _profile.ProfileName = v, value, nameof(ProfileName));
    }

    public string Industry
    {
        get => _profile.Industry;
        set => UpdateProfile(() => _profile.Industry, v => _profile.Industry = v, value, nameof(Industry));
    }

    public string Role
    {
        get => _profile.Role;
        set => UpdateProfile(() => _profile.Role, v => _profile.Role = v, value, nameof(Role));
    }

    public string ExperienceLevel
    {
        get => _profile.ExperienceLevel;
        set => UpdateProfile(() => _profile.ExperienceLevel, v => _profile.ExperienceLevel = v, value, nameof(ExperienceLevel));
    }

    public string CompanyName
    {
        get => _profile.CompanyName;
        set => UpdateProfile(() => _profile.CompanyName, v => _profile.CompanyName = v, value, nameof(CompanyName));
    }

    public string JobDescription
    {
        get => _profile.JobDescription;
        set => UpdateProfile(() => _profile.JobDescription, v => _profile.JobDescription = v, value, nameof(JobDescription));
    }

    public string JobPostURL
    {
        get => _profile.JobPostURL;
        set => UpdateProfile(() => _profile.JobPostURL, v => _profile.JobPostURL = v, value, nameof(JobPostURL));
    }

    public string ResumeText
    {
        get => _profile.ResumeText;
        set => UpdateProfile(() => _profile.ResumeText, v => _profile.ResumeText = v, value, nameof(ResumeText));
    }

    public string Tone
    {
        get => NormalizeTone(_profile.Tone);
        set => UpdateProfile(() => _profile.Tone, v => _profile.Tone = v, NormalizeTone(value), nameof(Tone));
    }

    public string ResponseLength
    {
        get => NormalizeLength(_profile.ResponseLength);
        set => UpdateProfile(() => _profile.ResponseLength, v => _profile.ResponseLength = v, NormalizeLength(value), nameof(ResponseLength));
    }

    public string MeetingType
    {
        get => _profile.MeetingType;
        set => UpdateProfile(() => _profile.MeetingType, v => _profile.MeetingType = v, value, nameof(MeetingType));
    }

    public bool UseBulletPoints
    {
        get => _profile.UseBulletPoints;
        set => UpdateProfile(() => _profile.UseBulletPoints, v => _profile.UseBulletPoints = v, value, nameof(UseBulletPoints));
    }

    public bool SimpleLanguage
    {
        get => _profile.SimpleLanguage;
        set => UpdateProfile(() => _profile.SimpleLanguage, v => _profile.SimpleLanguage = v, value, nameof(SimpleLanguage));
    }

    public string ExtraContext
    {
        get => _profile.ExtraContext;
        set => UpdateProfile(() => _profile.ExtraContext, v => _profile.ExtraContext = v, value, nameof(ExtraContext));
    }

    public List<string> ToneOptions { get; } =
    [
        "Balanced",
        "Formal & Professional",
        "Friendly & Casual",
        "Highly Technical",
        "Executive/Strategic"
    ];

    public List<string> ResponseLengthOptions { get; } =
    [
        "Concise & Direct",
        "Detailed & Thorough",
        "Comprehensive"
    ];

    public List<string> MeetingTypeOptions { get; } =
    [
        "Interview",
        "Business Meeting",
        "Casual Conversation",
        "Presentation/Speech",
        "Networking Event",
        "Sales / Client Meeting",
        "Team Sync / Standup",
        "1:1 Meeting",
        "Brainstorming / Ideation",
        "Project Planning",
        "Training / Workshop",
        "Customer Support / Success",
        "General"
    ];

    public List<DisplayOption> ModelOptions { get; } =
    [
        new("gemini-2.5-flash", "Gemini 2.5 Flash"),
        new("gemini-2.5-pro", "Gemini 2.5 Pro"),
        new("gemini-2.0-flash", "Gemini 2.0 Flash"),
        new("gemini-2.5-flash-lite", "Gemini 2.5 Flash Lite"),
        new("gemini-3.0-flash", "Gemini 3.0 Flash"),
        new("gemini-3.0-pro", "Gemini 3.0 Pro")
    ];

    public List<DisplayOption> STTEngineOptions { get; } =
    [
        new("whisper", "Local Whisper Model"),
        new("gpt4o_mini_transcribe", "GPT-4o-mini Transcribe (Cloud)")
    ];

    public List<string> WhisperModelOptions { get; } =
    [
        "tiny.en",
        "base.en",
        "base",
        "small",
        "distil-large-v3",
        "distil-small.en"
    ];

    public List<DisplayOption> OutputLanguageOptions { get; } =
    [
        new("en", "English"),
        new("es", "Spanish"),
        new("fr", "French"),
        new("de", "German"),
        new("ja", "Japanese"),
        new("zh", "Chinese (Simplified)"),
        new("hi", "Hindi"),
        new("pt", "Portuguese"),
        new("ar", "Arabic"),
        new("ko", "Korean"),
        new("it", "Italian"),
        new("nl", "Dutch"),
        new("ru", "Russian"),
        new("tr", "Turkish"),
        new("pl", "Polish"),
        new("sv", "Swedish"),
        new("da", "Danish"),
        new("no", "Norwegian"),
        new("fi", "Finnish"),
        new("bn", "Bengali")
    ];

    public List<string> MeetingAudioLanguageOptions { get; } =
    [
        "English",
        "Spanish",
        "French",
        "German",
        "Japanese",
        "Chinese (Simplified)",
        "Hindi",
        "Portuguese",
        "Arabic",
        "Korean",
        "Italian",
        "Dutch",
        "Russian",
        "Turkish",
        "Polish",
        "Swedish",
        "Danish",
        "Norwegian",
        "Finnish",
        "Bengali"
    ];

    public string SelectedModel
    {
        get => _preferences.SelectedModel;
        set
        {
            _preferences.SelectedModel = value;
            OnPropertyChanged();
            RefreshSubscriptionPlanCards();
        }
    }

    public string InterviewLanguage
    {
        get => _profile.InterviewLanguage ?? "en";
        set
        {
            if (_profile.InterviewLanguage != value)
            {
                _profile.InterviewLanguage = value;
                OnPropertyChanged();
                ProfileManager.Shared.DebouncedSaveProfile(_profile);
            }
        }
    }

    public string MeetingAudioLanguage
    {
        get => _preferences.MeetingAudioLanguage;
        set
        {
            if (_preferences.MeetingAudioLanguage != value)
            {
                _preferences.MeetingAudioLanguage = value;
                OnPropertyChanged();
                AppLogger.Core.Info($"Meeting Audio Language changed to: {value}");
            }
        }
    }

    public bool AdaptiveModelSelection
    {
        get => _preferences.AdaptiveModelSelection;
        set
        {
            _preferences.AdaptiveModelSelection = value;
            OnPropertyChanged();
        }
    }

    public string SelectedSTTEngine
    {
        get => _preferences.TranscriptionEngine;
        set
        {
            _preferences.TranscriptionEngine = value;
            OnPropertyChanged();
            OnPropertyChanged(nameof(SelectedSTTEngineDescription));
            OnPropertyChanged(nameof(ShowWhisperModelSelector));

            if (string.Equals(value, "whisper", StringComparison.OrdinalIgnoreCase))
            {
                _ = _session.InitializeAsync();
            }
        }
    }

    public string SelectedSTTEngineDescription => SelectedSTTEngine switch
    {
        "gpt4o_mini_transcribe" => "Cloud-based transcription via OpenAI proxy. High accuracy, requires internet and sign-in.",
        _ => "Local high-accuracy AI transcription. Runs entirely on your device.",
    };

    public bool ShowWhisperModelSelector => string.Equals(SelectedSTTEngine, "whisper", StringComparison.OrdinalIgnoreCase);

    public string SelectedWhisperModel
    {
        get => _preferences.SelectedWhisperModel;
        set
        {
            _preferences.SelectedWhisperModel = value;
            OnPropertyChanged();

            if (ShowWhisperModelSelector)
            {
                _ = _session.InitializeAsync();
            }
        }
    }

    public double OverlayOpacity
    {
        get => _preferences.OverlayOpacity;
        set
        {
            _preferences.OverlayOpacity = Math.Clamp(value, 0.5, 1.0);
            OnPropertyChanged();
            OnPropertyChanged(nameof(OverlayOpacityText));
        }
    }

    public string OverlayOpacityText => $"{OverlayOpacity:P0}";

    public double TranscriptFontSize
    {
        get => _preferences.TranscriptFontSize;
        set
        {
            _preferences.TranscriptFontSize = Math.Clamp(value, 10, 24);
            OnPropertyChanged();
            OnPropertyChanged(nameof(TranscriptFontSizeText));
        }
    }

    public string TranscriptFontSizeText => $"{TranscriptFontSize:F0} pt";

    public bool StealthMode
    {
        get => _preferences.StealthMode;
        set
        {
            _preferences.StealthMode = value;
            OnPropertyChanged();
            WindowStealthManager.ApplyToAll();
        }
    }

    public bool AutoSuggest
    {
        get => _preferences.AutoSuggest;
        set
        {
            _preferences.AutoSuggest = value;
            OnPropertyChanged();
        }
    }

    public bool EnableSystemAudio
    {
        get => _preferences.EnableSystemAudio;
        set
        {
            _preferences.EnableSystemAudio = value;
            OnPropertyChanged();
        }
    }

    public bool TeleprompterMode
    {
        get => _preferences.TeleprompterMode;
        set
        {
            _preferences.TeleprompterMode = value;
            OnPropertyChanged();
        }
    }

    public bool MetronomeEnabled
    {
        get => _preferences.MetronomeEnabled;
        set
        {
            _preferences.MetronomeEnabled = value;
            OnPropertyChanged();
        }
    }

    public bool EnableProcessDisguise
    {
        get => _preferences.EnableProcessDisguise;
        set
        {
            _preferences.EnableProcessDisguise = value;
            OnPropertyChanged();
        }
    }

    public bool MobileSyncEnabled
    {
        get => _preferences.MobileSyncEnabled;
        set
        {
            _preferences.MobileSyncEnabled = value;
            _preferences.CompanionModeEnabled = value;
            if (value)
            {
                LocalWebServer.Shared.Start();
            }
            else
            {
                LocalWebServer.Shared.Stop();
            }
            OnPropertyChanged();
            NotifyCompanionStateChanged();
        }
    }

    public bool IsAuthenticated => SupabaseService.Shared.IsAuthenticated;
    public string CurrentUserEmail => SupabaseService.Shared.CurrentUser?.Email ?? "-";
    public string AccountStatusText => IsAuthenticated
        ? "Connected | API keys are managed securely on the server"
        : "Not signed in | sign in to use AI, billing, and cloud features";
    public string CurrentPlanName => _subscription.CurrentPlan?.Name ?? "Free";
    public string CurrentPlanPrice => _subscription.IsFreePlan
        ? "Free"
        : _subscription.FormatPrice(_subscription.CurrentPlan?.PriceUsdCents ?? 0, _subscription.CurrentPlan?.PriceBdtCents ?? 0) + "/month";
    public string CurrentPlanRenewalText => _subscription.Subscription?.CurrentPeriodEnd is { Length: > 0 } periodEnd
        ? $"Renews: {periodEnd}"
        : "No billing period active";
    public string UsageMinutesText => _subscription.MinutesLimit == -1
        ? $"{_subscription.MinutesUsed:F1} / infinity min"
        : $"{_subscription.MinutesUsed:F1} / {_subscription.MinutesLimit} min";
    public string UsageRequestsText => $"{_subscription.UsageSummary?.TotalRequests ?? 0} requests this period";
    public double UsagePercent => _subscription.UsagePercent;

    public string MobileSyncStatusText
    {
        get
        {
            if (!MobileSyncEnabled) return "Mirroring is currently disabled";
            return LocalWebServer.Shared.IsRunning
                ? $"Mirroring active | {LocalWebServer.Shared.ConnectedDevices} connected"
                : "Failed to start mirroring server";
        }
    }
    public bool HasMobileSyncLink => MobileSyncEnabled && LocalWebServer.Shared.IsRunning && LocalWebServer.Shared.LocalUrl is not null;
    public string PromoCode
    {
        get => _promoCode;
        set
        {
            if (SetField(ref _promoCode, value))
            {
                CommandManager.InvalidateRequerySuggested();
            }
        }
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
        private set
        {
            if (SetField(ref _isApplyingPromo, value))
            {
                CommandManager.InvalidateRequerySuggested();
            }
        }
    }

    public bool IsParsingProfile
    {
        get => _isParsingProfile;
        private set
        {
            if (SetField(ref _isParsingProfile, value))
            {
                CommandManager.InvalidateRequerySuggested();
            }
        }
    }

    public string ProfileParseStatus
    {
        get => _profileParseStatus;
        private set => SetField(ref _profileParseStatus, value);
    }

    public string MobileSyncLinkText => LocalWebServer.Shared.LocalUrl?.AbsoluteUri ?? "Enable Mobile Sync to generate a companion link.";
    public string MobileSyncDeviceText => LocalWebServer.Shared.ConnectedDevices == 0
        ? "No devices connected"
        : $"{LocalWebServer.Shared.ConnectedDevices} device(s) connected";

    public BitmapImage? MobileSyncQrCodeImage
    {
        get
        {
            var url = LocalWebServer.Shared.LocalUrl?.AbsoluteUri;
            if (string.IsNullOrEmpty(url) || !MobileSyncEnabled)
            {
                return null;
            }

            try
            {
                using var qrGenerator = new QRCodeGenerator();
                using var qrCodeData = qrGenerator.CreateQrCode(url, QRCodeGenerator.ECCLevel.M);
                using var qrCode = new PngByteQRCode(qrCodeData);
                var qrCodeBytes = qrCode.GetGraphic(10);
                
                var image = new BitmapImage();
                using (var mem = new MemoryStream(qrCodeBytes))
                {
                    mem.Position = 0;
                    image.BeginInit();
                    image.CreateOptions = BitmapCreateOptions.PreservePixelFormat;
                    image.CacheOption = BitmapCacheOption.OnLoad;
                    image.UriSource = null;
                    image.StreamSource = mem;
                    image.EndInit();
                }
                image.Freeze();
                return image;
            }
            catch (Exception)
            {
                return null;
            }
        }
    }

    public bool HasNoSessions => SessionHistory.Count == 0;
    public string CacheStatusText => $"{ResponseCache.Shared.Count} entries | {ResponseCache.Shared.EstimatedSizeBytes / 1024.0:F0} KB";
    public string SessionCountText => $"{SessionHistory.Count} sessions";
    public string SessionStatsText => $"{_session.QuestionsAnswered} answered | ${_session.SessionCost:F3} this session";

    private void OpenAuthWindow()
    {
        if (Application.Current is App app)
        {
            app.ShowAuthWindow();
        }
    }

    private async void SignOut()
    {
        await SupabaseService.Shared.SignOutAsync();
        _session.StopSession();
    }

    private async void RefreshSubscription()
    {
        if (!IsAuthenticated)
        {
            return;
        }

        await _subscription.RefreshAsync();
        RefreshSubscriptionPlanCards();
        NotifySubscriptionStateChanged();
    }

    private async void UpgradePlan(object? parameter)
    {
        if (parameter is not string planId || string.IsNullOrWhiteSpace(planId) || !IsAuthenticated)
        {
            return;
        }

        try
        {
            var url = await _subscription.CreateCheckoutUrlAsync(planId, string.IsNullOrWhiteSpace(PromoCode) ? null : PromoCode.Trim());
            Process.Start(new ProcessStartInfo { FileName = url, UseShellExecute = true });
        }
        catch (Exception ex)
        {
            PromoMessage = ex.Message;
            PromoIsSuccess = false;
        }
    }

    private async void OpenBillingPortal()
    {
        try
        {
            var url = await _subscription.CreatePortalUrlAsync();
            Process.Start(new ProcessStartInfo { FileName = url, UseShellExecute = true });
        }
        catch (Exception ex)
        {
            PromoMessage = ex.Message;
            PromoIsSuccess = false;
        }
    }

    private async void ApplyPromoCode()
    {
        if (!IsAuthenticated || string.IsNullOrWhiteSpace(PromoCode))
        {
            return;
        }

        IsApplyingPromo = true;
        PromoMessage = string.Empty;

        try
        {
            var result = await _subscription.ValidatePromoCodeAsync(PromoCode);
            PromoIsSuccess = result.IsValid;
            PromoMessage = result.IsValid
                ? $"Promo applied | {result.DiscountPercent ?? 0}% off"
                : result.ErrorMessage ?? "Invalid promo code";
        }
        catch (Exception ex)
        {
            PromoIsSuccess = false;
            PromoMessage = ex.Message;
        }
        finally
        {
            IsApplyingPromo = false;
        }
    }

    private async void ParseResume()
    {
        if (string.IsNullOrWhiteSpace(ResumeText))
        {
            return;
        }

        IsParsingProfile = true;
        ProfileParseStatus = string.Empty;

        try
        {
            var parsed = await ResumeParsingService.Shared.ParseTextAsync(ResumeText);
            var updatedProfile = _profile;
            if (!string.IsNullOrWhiteSpace(parsed.Industry))
            {
                updatedProfile.Industry = parsed.Industry.Trim();
            }
            if (!string.IsNullOrWhiteSpace(parsed.Role))
            {
                updatedProfile.Role = parsed.Role.Trim();
            }
            if (!string.IsNullOrWhiteSpace(parsed.ExperienceLevel))
            {
                updatedProfile.ExperienceLevel = parsed.ExperienceLevel.Trim();
            }
            if (!string.IsNullOrWhiteSpace(parsed.ExtraContext))
            {
                updatedProfile.ExtraContext = parsed.ExtraContext.Trim();
            }

            _profile = updatedProfile;
            ProfileManager.Shared.SaveProfile(_profile);
            NotifyProfileChanged();
            ProfileParseStatus = "Profile updated from your resume text.";
        }
        catch (Exception ex)
        {
            ProfileParseStatus = ex.Message;
        }
        finally
        {
            IsParsingProfile = false;
        }
    }

    private void ClearCache()
    {
        ResponseCache.Shared.Clear();
        OnPropertyChanged(nameof(CacheStatusText));
    }

    private void DeleteSession(object? parameter)
    {
        if (parameter is Guid id)
        {
            SessionStore.Shared.Delete(id);
            RefreshSessionHistory();
        }
    }

    private void DeleteAllSessions()
    {
        SessionStore.Shared.DeleteAll();
        RefreshSessionHistory();
    }

    private async void WipeAllData()
    {
        ResponseCache.Shared.Clear();
        SessionStore.Shared.DeleteAll();
        _credentials.DeleteOpenAiApiKey();
        _preferences.ResetAll();
        LocalWebServer.Shared.Stop();
        await SupabaseService.Shared.SignOutAsync();

        var replacement = UserProfileModel.CreateDefault();
        replacement.Id = _profile.Id;
        _profile = replacement;
        ProfileManager.Shared.SaveProfile(_profile);

        PromoCode = string.Empty;
        PromoMessage = string.Empty;
        ProfileParseStatus = string.Empty;
        RefreshSessionHistory();
        NotifyProfileChanged();
        NotifyPreferenceChanged();
        NotifySubscriptionStateChanged();
        NotifyCompanionStateChanged();
        OnPropertyChanged(nameof(CacheStatusText));
        OnPropertyChanged(nameof(SessionStatsText));
    }

    private void CopyCompanionLink()
    {
        if (LocalWebServer.Shared.LocalUrl is { } url)
        {
            Clipboard.SetText(url.AbsoluteUri);
        }
    }

    private void OpenCompanionLink()
    {
        if (LocalWebServer.Shared.LocalUrl is { } url)
        {
            Process.Start(new ProcessStartInfo { FileName = url.AbsoluteUri, UseShellExecute = true });
        }
    }

    private void AddProfile()
    {
        var profile = ProfileManager.Shared.CreateNewProfile($"Profile {ProfileManager.Shared.Profiles.Count + 1}");
        ActiveProfileName = profile.ProfileName;
        OnPropertyChanged(nameof(ProfileNames));
    }

    private async Task LoadInitialDataAsync()
    {
        await RefreshSessionHistoryAsync();
        RefreshSubscriptionPlanCards();
    }

    private void RefreshSessionHistory()
    {
        SessionHistory.Clear();
        foreach (var session in SessionStore.Shared.LoadAll())
        {
            SessionHistory.Add(session);
        }

        OnPropertyChanged(nameof(HasNoSessions));
        OnPropertyChanged(nameof(SessionCountText));
        OnPropertyChanged(nameof(SessionStatsText));
    }

    private async Task RefreshSessionHistoryAsync()
    {
        var sessions = await Task.Run(() => SessionStore.Shared.LoadAll().ToList());
        await Application.Current.Dispatcher.InvokeAsync(() =>
        {
            SessionHistory.Clear();
            foreach (var session in sessions)
            {
                SessionHistory.Add(session);
            }

            OnPropertyChanged(nameof(HasNoSessions));
            OnPropertyChanged(nameof(SessionCountText));
            OnPropertyChanged(nameof(SessionStatsText));
        });
    }

    private void RefreshSubscriptionPlanCards()
    {
        SubscriptionPlans.Clear();
        foreach (var plan in _subscription.AllPlans.OrderBy(plan => plan.SortOrder))
        {
            SubscriptionPlans.Add(new SubscriptionPlanCard(
                plan.Id,
                plan.Name,
                _subscription.FormatPrice(plan.PriceUsdCents, plan.PriceBdtCents),
                plan.UsageLimitMinutes == -1 ? "Unlimited minutes" : $"{plan.UsageLimitMinutes} min / month",
                plan.Id == _subscription.PlanId,
                plan.Id != _subscription.PlanId));
        }

        OnPropertyChanged(nameof(SubscriptionPlans));
    }

    private void UpdateProfile<T>(Func<T> getter, Action<T> setter, T value, string propertyName)
    {
        if (EqualityComparer<T>.Default.Equals(getter(), value))
        {
            return;
        }

        setter(value);
        ProfileManager.Shared.DebouncedSaveProfile(_profile);
        OnPropertyChanged(propertyName);
    }

    private void NotifyProfileChanged()
    {
        OnPropertyChanged(nameof(ProfileName));
        OnPropertyChanged(nameof(Industry));
        OnPropertyChanged(nameof(Role));
        OnPropertyChanged(nameof(ExperienceLevel));
        OnPropertyChanged(nameof(CompanyName));
        OnPropertyChanged(nameof(JobDescription));
        OnPropertyChanged(nameof(JobPostURL));
        OnPropertyChanged(nameof(ResumeText));
        OnPropertyChanged(nameof(Tone));
        OnPropertyChanged(nameof(ResponseLength));
        OnPropertyChanged(nameof(MeetingType));
        OnPropertyChanged(nameof(UseBulletPoints));
        OnPropertyChanged(nameof(SimpleLanguage));
        OnPropertyChanged(nameof(ExtraContext));
    }

    private void NotifyPreferenceChanged()
    {
        OnPropertyChanged(nameof(SelectedModel));
        OnPropertyChanged(nameof(AdaptiveModelSelection));
        OnPropertyChanged(nameof(SelectedSTTEngine));
        OnPropertyChanged(nameof(SelectedSTTEngineDescription));
        OnPropertyChanged(nameof(SelectedWhisperModel));
        OnPropertyChanged(nameof(OverlayOpacity));
        OnPropertyChanged(nameof(OverlayOpacityText));
        OnPropertyChanged(nameof(TranscriptFontSize));
        OnPropertyChanged(nameof(TranscriptFontSizeText));
        OnPropertyChanged(nameof(StealthMode));
        OnPropertyChanged(nameof(AutoSuggest));
        OnPropertyChanged(nameof(EnableSystemAudio));
        OnPropertyChanged(nameof(TeleprompterMode));
        OnPropertyChanged(nameof(MetronomeEnabled));
        OnPropertyChanged(nameof(EnableProcessDisguise));
        OnPropertyChanged(nameof(MobileSyncEnabled));
    }

    private void NotifySubscriptionStateChanged()
    {
        RefreshSubscriptionPlanCards();
        OnPropertyChanged(nameof(IsAuthenticated));
        OnPropertyChanged(nameof(CurrentUserEmail));
        OnPropertyChanged(nameof(AccountStatusText));
        OnPropertyChanged(nameof(CurrentPlanName));
        OnPropertyChanged(nameof(CurrentPlanPrice));
        OnPropertyChanged(nameof(CurrentPlanRenewalText));
        OnPropertyChanged(nameof(UsageMinutesText));
        OnPropertyChanged(nameof(UsageRequestsText));
        OnPropertyChanged(nameof(UsagePercent));
        CommandManager.InvalidateRequerySuggested();
    }

    private void NotifyCompanionStateChanged()
    {
        OnPropertyChanged(nameof(MobileSyncStatusText));
        OnPropertyChanged(nameof(MobileSyncLinkText));
        OnPropertyChanged(nameof(MobileSyncDeviceText));
        OnPropertyChanged(nameof(HasMobileSyncLink));
        OnPropertyChanged(nameof(MobileSyncQrCodeImage));
        CommandManager.InvalidateRequerySuggested();
    }

    private void HandleSupabaseStateChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (!string.IsNullOrEmpty(e.PropertyName) && e.PropertyName != nameof(SupabaseService.IsAuthenticated) && e.PropertyName != nameof(SupabaseService.CurrentUser))
        {
            return;
        }

        NotifySubscriptionStateChanged();
        if (SupabaseService.Shared.IsAuthenticated)
        {
            _ = _subscription.RefreshAsync();
        }
    }

    private void HandleSubscriptionStateChanged(object? sender, PropertyChangedEventArgs e)
    {
        _ = sender;
        _ = e;
        NotifySubscriptionStateChanged();
    }

    private void HandleCompanionStateChanged(object? sender, PropertyChangedEventArgs e)
    {
        _ = sender;
        _ = e;
        NotifyCompanionStateChanged();
    }

    private static string NormalizeTone(string value) => value switch
    {
        "Formal" => "Formal & Professional",
        "Casual" => "Friendly & Casual",
        "Technical" => "Highly Technical",
        "Executive" => "Executive/Strategic",
        _ => value
    };

    private static string NormalizeLength(string value) => value switch
    {
        "Concise" => "Concise & Direct",
        "Detailed" => "Detailed & Thorough",
        _ => value
    };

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

    private void OnPropertyChanged([CallerMemberName] string? name = null)
        => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}

public sealed class DisplayOption(string value, string displayName)
{
    public string Value { get; } = value;
    public string DisplayName { get; } = displayName;
    public override string ToString() => DisplayName;
}

public sealed record SubscriptionPlanCard(
    string Id,
    string Name,
    string PriceText,
    string UsageText,
    bool IsCurrent,
    bool CanUpgrade);



