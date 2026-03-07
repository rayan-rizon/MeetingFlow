using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Windows.Input;
using MeetingFlow.Windows.Services;

namespace MeetingFlow.Windows.ViewModels;

/// <summary>
/// Settings surface for the Windows shell. Mirrors the macOS information architecture:
/// Profile, AI &amp; Response, General, Audio, History, Mobile Sync, and Privacy.
/// </summary>
public sealed class SettingsViewModel : INotifyPropertyChanged
{
    private readonly CredentialService _credentials;
    private readonly MeetingSessionService _session;
    private readonly AppPreferences _preferences = AppPreferences.Shared;
    private UserProfileModel _profile;

    public SettingsViewModel(CredentialService credentials, MeetingSessionService session)
    {
        _credentials = credentials;
        _session = session;
        _profile = ProfileManager.Shared.ActiveProfile;

        SaveApiKeyCommand = new RelayCommand(SaveApiKey);
        DeleteApiKeyCommand = new RelayCommand(DeleteApiKey);
        SaveOpenAiApiKeyCommand = new RelayCommand(SaveOpenAiApiKey);
        DeleteOpenAiApiKeyCommand = new RelayCommand(DeleteOpenAiApiKey);
        ClearCacheCommand = new RelayCommand(ClearCache);
        DeleteSessionCommand = new RelayCommand(DeleteSession);
        DeleteAllSessionsCommand = new RelayCommand(DeleteAllSessions);
        WipeAllDataCommand = new RelayCommand(WipeAllData);

        EventBus.Shared.OnResponseComplete += _ => OnPropertyChanged(nameof(SessionStatsText));
        EventBus.Shared.OnSessionEvent += _ => OnPropertyChanged(nameof(SessionStatsText));

        RefreshSecretStatus();
        RefreshSessionHistory();
    }

    public event PropertyChangedEventHandler? PropertyChanged;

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

    public string InterviewLanguage
    {
        get => _profile.InterviewLanguage;
        set => UpdateProfile(() => _profile.InterviewLanguage, v => _profile.InterviewLanguage = v, value, nameof(InterviewLanguage));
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

    public List<string> InterviewLanguageOptions { get; } =
    [
        "en",
        "es",
        "de",
        "fr",
        "hi",
        "bn",
        "ja"
    ];

    public List<string> ModelOptions { get; } =
    [
        "gemini-2.5-flash",
        "gemini-2.5-pro",
        "gemini-2.0-flash",
        "gemini-2.5-flash-lite",
        "gemini-3.0-flash",
        "gemini-3.0-pro"
    ];

    public List<string> STTEngineOptions { get; } =
    [
        "whisper",
        "gpt4o_mini_transcribe"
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

    public string SelectedModel
    {
        get => _preferences.SelectedModel;
        set
        {
            _preferences.SelectedModel = value;
            OnPropertyChanged();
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

    public double Temperature
    {
        get => _preferences.GenerationTemperature;
        set
        {
            _preferences.GenerationTemperature = Math.Clamp(value, 0.0, 1.0);
            OnPropertyChanged();
            OnPropertyChanged(nameof(TemperatureText));
        }
    }

    public string TemperatureText => $"{Temperature:F1}";

    public int MaxOutputTokens
    {
        get => _preferences.MaxOutputTokens;
        set
        {
            _preferences.MaxOutputTokens = Math.Max(128, value);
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
        }
    }

    public string SelectedSTTEngineDescription => SelectedSTTEngine switch
    {
        "gpt4o_mini_transcribe" => "Cloud transcription via OpenAI. Requires internet and an OpenAI API key.",
        _ => "Local Whisper transcription. Runs on-device and mirrors the macOS baseline.",
    };

    public string SelectedWhisperModel
    {
        get => _preferences.SelectedWhisperModel;
        set
        {
            _preferences.SelectedWhisperModel = value;
            OnPropertyChanged();
        }
    }

    public double OverlayOpacity
    {
        get => _preferences.OverlayOpacity;
        set
        {
            _preferences.OverlayOpacity = Math.Clamp(value, 0.4, 1.0);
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
            OnPropertyChanged();
            OnPropertyChanged(nameof(MobileSyncStatusText));
            OnPropertyChanged(nameof(MobileSyncLinkText));
            OnPropertyChanged(nameof(MobileSyncDeviceText));
        }
    }

    public string MobileSyncStatusText => MobileSyncEnabled
        ? "Companion mode is enabled. The Windows LAN mirror shell is staged for parity wiring."
        : "Companion mode is disabled.";

    public string MobileSyncLinkText => MobileSyncEnabled
        ? "Local companion URL will appear here once the Windows server is attached."
        : "Enable Mobile Sync to prepare a companion session.";

    public string MobileSyncDeviceText => MobileSyncEnabled
        ? "0 devices connected"
        : "No companion devices";

    public string ApiKeyStatus { get; private set; } = string.Empty;
    public string OpenAiApiKeyStatus { get; private set; } = string.Empty;
    public string NewApiKey { get; set; } = string.Empty;
    public string NewOpenAiApiKey { get; set; } = string.Empty;

    public ObservableCollection<MeetingSession> SessionHistory { get; } = new();
    public bool HasNoSessions => SessionHistory.Count == 0;
    public string CacheStatusText => $"{ResponseCache.Shared.Count} entries ({ResponseCache.Shared.EstimatedSizeBytes / 1024.0:F0} KB)";
    public string SessionCountText => $"{SessionHistory.Count} sessions";
    public string SessionStatsText => $"{_session.QuestionsAnswered} answered • ${_session.SessionCost:F3} this session";

    public ICommand SaveApiKeyCommand { get; }
    public ICommand DeleteApiKeyCommand { get; }
    public ICommand SaveOpenAiApiKeyCommand { get; }
    public ICommand DeleteOpenAiApiKeyCommand { get; }
    public ICommand ClearCacheCommand { get; }
    public ICommand DeleteSessionCommand { get; }
    public ICommand DeleteAllSessionsCommand { get; }
    public ICommand WipeAllDataCommand { get; }

    private void SaveApiKey()
    {
        if (string.IsNullOrWhiteSpace(NewApiKey))
        {
            ApiKeyStatus = "Enter a Gemini API key";
            OnPropertyChanged(nameof(ApiKeyStatus));
            return;
        }

        _credentials.SaveApiKey(NewApiKey.Trim());
        _session.SetApiKey(NewApiKey.Trim());
        NewApiKey = string.Empty;
        RefreshSecretStatus();
    }

    private void DeleteApiKey()
    {
        _credentials.DeleteApiKey();
        RefreshSecretStatus();
    }

    private void SaveOpenAiApiKey()
    {
        if (string.IsNullOrWhiteSpace(NewOpenAiApiKey))
        {
            OpenAiApiKeyStatus = "Enter an OpenAI API key";
            OnPropertyChanged(nameof(OpenAiApiKeyStatus));
            return;
        }

        _credentials.SaveOpenAiKey(NewOpenAiApiKey.Trim());
        NewOpenAiApiKey = string.Empty;
        RefreshSecretStatus();
    }

    private void DeleteOpenAiApiKey()
    {
        _credentials.DeleteOpenAiApiKey();
        RefreshSecretStatus();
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

    private void WipeAllData()
    {
        ResponseCache.Shared.Clear();
        SessionStore.Shared.DeleteAll();
        _credentials.DeleteApiKey();
        _credentials.DeleteOpenAiApiKey();
        _preferences.ResetAll();

        var replacement = UserProfileModel.CreateDefault();
        replacement.Id = _profile.Id;
        _profile = replacement;
        ProfileManager.Shared.SaveProfile(_profile);

        RefreshSecretStatus();
        RefreshSessionHistory();
        NotifyProfileReset();
        OnPropertyChanged(nameof(CacheStatusText));
        OnPropertyChanged(nameof(SessionStatsText));
        OnPropertyChanged(nameof(MobileSyncEnabled));
        OnPropertyChanged(nameof(MobileSyncStatusText));
        OnPropertyChanged(nameof(MobileSyncLinkText));
        OnPropertyChanged(nameof(MobileSyncDeviceText));
    }

    private void RefreshSecretStatus()
    {
        var geminiKey = _credentials.GetApiKey();
        ApiKeyStatus = string.IsNullOrWhiteSpace(geminiKey)
            ? "No Gemini API key configured"
            : $"Gemini key configured ({geminiKey[..Math.Min(8, geminiKey.Length)]}...)";

        var openAiKey = _credentials.GetOpenAiApiKey();
        OpenAiApiKeyStatus = string.IsNullOrWhiteSpace(openAiKey)
            ? "No OpenAI API key configured"
            : $"OpenAI key configured ({openAiKey[..Math.Min(8, openAiKey.Length)]}...)";

        OnPropertyChanged(nameof(ApiKeyStatus));
        OnPropertyChanged(nameof(OpenAiApiKeyStatus));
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

    private void PersistProfile()
    {
        ProfileManager.Shared.DebouncedSaveProfile(_profile);
    }

    private void UpdateProfile<T>(Func<T> getter, Action<T> setter, T value, string propertyName)
    {
        if (EqualityComparer<T>.Default.Equals(getter(), value))
        {
            return;
        }

        setter(value);
        PersistProfile();
        OnPropertyChanged(propertyName);
    }

    private void NotifyProfileReset()
    {
        OnPropertyChanged(nameof(ProfileName));
        OnPropertyChanged(nameof(Industry));
        OnPropertyChanged(nameof(Role));
        OnPropertyChanged(nameof(ExperienceLevel));
        OnPropertyChanged(nameof(CompanyName));
        OnPropertyChanged(nameof(JobDescription));
        OnPropertyChanged(nameof(JobPostURL));
        OnPropertyChanged(nameof(Tone));
        OnPropertyChanged(nameof(ResponseLength));
        OnPropertyChanged(nameof(MeetingType));
        OnPropertyChanged(nameof(UseBulletPoints));
        OnPropertyChanged(nameof(SimpleLanguage));
        OnPropertyChanged(nameof(ExtraContext));
        OnPropertyChanged(nameof(InterviewLanguage));
        OnPropertyChanged(nameof(SelectedModel));
        OnPropertyChanged(nameof(AdaptiveModelSelection));
        OnPropertyChanged(nameof(Temperature));
        OnPropertyChanged(nameof(TemperatureText));
        OnPropertyChanged(nameof(MaxOutputTokens));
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

    private void OnPropertyChanged([CallerMemberName] string? name = null)
        => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}
