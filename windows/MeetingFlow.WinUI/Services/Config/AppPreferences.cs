using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.CompilerServices;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Lightweight JSON-backed preferences store.
/// Mirrors @AppStorage / UserDefaults usage on macOS.
/// </summary>
public sealed class AppPreferences : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;
    public static readonly AppPreferences Shared = new();

    private readonly object _lock = new();
    private readonly string _settingsPath;
    private bool _persistenceUnavailable;
    private AppPreferencesData _data;

    private AppPreferences()
    {
        _settingsPath = Path.Combine(AppConfig.AppDataDirectory, "preferences.json");
        _data = Load();
        if (_data.MeetingAudioLanguage is "Auto" or "Auto (Detect)")
        {
            _data.MeetingAudioLanguage = "Auto-detect";
            Persist();
        }
        // GPT-6 Luna replaced DeepSeek as the default and every Gemini model was
        // removed (2026-09-24). Move whatever was stored to Luna exactly once;
        // a later explicit DeepSeek choice then sticks (macOS parity).
        if (!_data.AnswerModelMigratedToGpt6Luna)
        {
            _data.SelectedModel = AppConfig.PrimaryGeminiModel;
            _data.AnswerModelMigratedToGpt6Luna = true;
            Persist();
        }
        else if (Array.IndexOf(AppConfig.PremiumPlanAnswerModels, _data.SelectedModel) < 0)
        {
            _data.SelectedModel = AppConfig.PrimaryGeminiModel;
            Persist();
        }
        // Overlay text used to default below the standard size; raise a stored
        // smaller size once, then the user's later choice sticks (macOS parity).
        if (!_data.OverlayTextRaisedToStandard)
        {
            var standard = new AppPreferencesData().TranscriptFontSize;
            if (_data.TranscriptFontSize < standard) _data.TranscriptFontSize = standard;
            _data.OverlayTextRaisedToStandard = true;
            Persist();
        }
        // One standard overlay width now (macOS overlayWidthResetToStandard): start from it once.
        if (!_data.OverlayWidthResetToStandard)
        {
            _data.OverlayWidth = OverlayLayoutPolicy.DefaultWidth;
            _data.OverlayWidthResetToStandard = true;
            Persist();
        }
        if (_data.TranscriptionEngine == "gpt4o_mini_transcribe")
        {
            _data.TranscriptionEngine = "soniox";
            Persist();
        }
    }

    internal string? SyncSettingsAccount
    {
        get => _data.SyncSettingsAccount;
        set => Update(d => d.SyncSettingsAccount = value);
    }

    public bool OnboardingComplete
    {
        get => _data.OnboardingComplete;
        set => Update(d => d.OnboardingComplete = value);
    }

    /// <summary>The setup screen the wizard last reached, so a relaunch resumes there.</summary>
    public int OnboardingStep
    {
        get => _data.OnboardingStep;
        set => Update(d => d.OnboardingStep = value);
    }

    /// <summary>The app version that last opened, so "What's New" shows once per update. Null on a fresh install.</summary>
    public string? LastSeenAppVersion
    {
        get => _data.LastSeenAppVersion;
        set => Update(d => d.LastSeenAppVersion = value);
    }

    /// <summary>Ids of limited-time offers the user dismissed, bounded to 50 entries (macOS PromoDismissals).</summary>
    public IReadOnlyList<string> DismissedPromoOffers
    {
        get => _data.DismissedPromoOffers;
        set => Update(d => d.DismissedPromoOffers = value?.Where(id => !string.IsNullOrEmpty(id)).Distinct(StringComparer.Ordinal).TakeLast(50).ToList() ?? new List<string>());
    }

    /// <summary>The use case chosen during setup. Empty until the person picks one.</summary>
    public string OnboardingUseCase
    {
        get => _data.OnboardingUseCase;
        set => Update(d => d.OnboardingUseCase = value ?? "");
    }

    /// <summary>The Refined single-column width the person dragged the window to (0 until they do): the Classic width stays
    /// fixed. See <see cref="OverlayLayoutPolicy.RefinedSingleWidth"/>.</summary>
    public double OverlaySingleWidth
    {
        get => _data.OverlaySingleWidth;
        set => Update(d => d.OverlaySingleWidth = value);
    }

    public double OverlayWidth
    {
        get => _data.OverlayWidth;
        set => Update(d => d.OverlayWidth = value);
    }

    public string OverlayShortcutId
    {
        get => OverlayShortcut.Resolve(_data.OverlayShortcutId).Id;
        set => Update(d => d.OverlayShortcutId = OverlayShortcut.Resolve(value).Id);
    }

    /// <summary>
    /// The user's key choices and their own shortcuts, as <see cref="ShortcutBindingStore"/> writes them. Kept as
    /// text so the rules in that store stay testable without this class.
    /// </summary>
    public string? ShortcutBindingsJson
    {
        get => _data.ShortcutBindingsJson;
        set => Update(d => d.ShortcutBindingsJson = value);
    }

    public double OverlayHeight
    {
        get => _data.OverlayHeight;
        set => Update(d => d.OverlayHeight = value);
    }

    public double CodePanelHeight
    {
        get => _data.CodePanelHeight;
        set => Update(d => d.CodePanelHeight = value);
    }

    /// <summary>
    /// Language capture solutions are written in; "auto" follows the screen
    /// (macOS CodingLanguagePreference). Interpreted only by the shared core.
    /// </summary>
    public string CodingLanguage
    {
        get => string.IsNullOrWhiteSpace(_data.CodingLanguage) ? "auto" : _data.CodingLanguage;
        set => Update(d => d.CodingLanguage = value);
    }

    /// <summary>
    /// Master switch for solving (macOS CodingSupport.isEnabled). Off: a capture is still read and
    /// explained, but no solution is written, so no second request is made. On by default.
    /// </summary>
    public bool CodingSupportEnabled
    {
        get => _data.CodingSupportEnabled;
        set => Update(d => d.CodingSupportEnabled = value);
    }

    /// <summary>
    /// Run Python and JavaScript solutions against the on-screen examples (macOS
    /// CodeVerifier.isEnabled). On by default.
    /// </summary>
    public bool VerifySolutionsByRunning
    {
        get => _data.VerifySolutionsByRunning;
        set => Update(d => d.VerifySolutionsByRunning = value);
    }

    /// <summary>Whether AI answers appear inline in saved meeting transcripts (macOS showAIAnswers).</summary>
    public bool ShowAiAnswersInHistory
    {
        get => _data.ShowAiAnswersInHistory;
        set => Update(d => d.ShowAiAnswersInHistory = value);
    }

    public bool OverlayExpanded
    {
        get => _data.OverlayExpanded;
        set => Update(d => d.OverlayExpanded = value);
    }

    public bool ControlBarMinimized
    {
        get => _data.ControlBarMinimized;
        set => Update(d => d.ControlBarMinimized = value);
    }

    public double OverlayOpacity
    {
        get => _data.OverlayOpacity;
        set => Update(d => d.OverlayOpacity = value);
    }

    public double TranscriptFontSize
    {
        get => _data.TranscriptFontSize;
        set => Update(d => d.TranscriptFontSize = value);
    }

    public bool StealthMode
    {
        get => _data.StealthMode;
        set => Update(d => d.StealthMode = value);
    }

    /// <summary>Switch Stealth Mode back on at every meeting start (macOS <c>stealthOnMeetingStart</c>). On by default.</summary>
    public bool StealthOnMeetingStart
    {
        get => _data.StealthOnMeetingStart;
        set => Update(d => d.StealthOnMeetingStart = value);
    }

    public bool ClickThrough
    {
        get => _data.ClickThrough;
        set => Update(d => d.ClickThrough = value);
    }

    /// <summary>Opt-in: ask the AI what kind of meeting an unclear event is (macOS <c>calendarAIMeetingType</c>). Off by default.</summary>
    public bool CalendarAIMeetingType
    {
        get => _data.CalendarAIMeetingType;
        set => Update(d => d.CalendarAIMeetingType = value);
    }

    /// <summary>Show today's meetings in the Meetings sidebar (macOS <c>CalendarService.isEnabled</c>). "Stop showing" turns it off.</summary>
    public bool CalendarTodayEnabled
    {
        get => _data.CalendarTodayEnabled;
        set => Update(d => d.CalendarTodayEnabled = value);
    }

    /// <summary>The "meeting starts in 5 min" banner in the overlay (macOS <c>calendarRemindersEnabled</c>).</summary>
    public bool CalendarRemindersEnabled
    {
        get => _data.CalendarRemindersEnabled;
        set => Update(d => d.CalendarRemindersEnabled = value);
    }

    public bool AutoSuggest
    {
        get => _data.AutoSuggest;
        set => Update(d => d.AutoSuggest = value);
    }

    /// <summary>
    /// Neural echo cancellation override: null is automatic (on for cloud mic lanes
    /// that hear playback), true / false force it on / off. Replaces the preview's
    /// AcousticEchoCancellationEnabled / NeuralEchoPreviewEnabled, which every
    /// install stored as false; those keys are no longer read.
    /// </summary>
    public bool? AcousticEchoCancellationOverride
    {
        get => _data.AcousticEchoCancellationOverride;
        set => Update(d => d.AcousticEchoCancellationOverride = value);
    }

    /// <summary>
    /// Speaker capture is part of every meeting; the switch was removed (macOS
    /// parity). Any stored value is ignored. Kept as a property so the speaker
    /// lane code reads one place.
    /// </summary>
    public bool EnableSystemAudio => true;

    public bool TeleprompterMode
    {
        get => _data.TeleprompterMode;
        set => Update(d => d.TeleprompterMode = value);
    }

    public bool MetronomeEnabled
    {
        get => _data.MetronomeEnabled;
        set => Update(d => d.MetronomeEnabled = value);
    }

    public bool GlanceMode
    {
        get => _data.GlanceMode;
        set => Update(d => d.GlanceMode = value);
    }

    /// <summary>"ticker": the transcript folded to one line above a full-width answer;
    /// "column": the transcript beside the answer (macOS overlayTranscriptMode).</summary>
    /// <summary>
    /// "compact", "standard" or "wide" (600, 640, 760 DIPs); null until the person chooses.
    /// <see cref="OverlayLayoutPolicy.ResolvePreset"/> turns the unset state into compact on a 100% display, standard elsewhere.
    /// </summary>
    public string? OverlaySizePreset
    {
        get => OverlayLayoutPolicy.Normalize(_data.OverlaySizePreset);
        set => Update(d => d.OverlaySizePreset = OverlayLayoutPolicy.Normalize(value));
    }

    /// <summary>"classic" (default) or "refined": the overlay layout style (macOS overlayLayoutStyle).
    /// Anything else reads as classic.</summary>
    public string OverlayLayoutStyle
    {
        get => OverlayLayoutStyles.Normalize(_data.OverlayLayoutStyle);
        set => Update(d => d.OverlayLayoutStyle = OverlayLayoutStyles.Normalize(value));
    }

    /// <summary>"dark" (default): the whole overlay is dark whatever Windows is set to. "system": it follows the theme.</summary>
    public string OverlayAppearance
    {
        // Always the system theme: the Dark option is retired (macOS parity).
        get => OverlayReadability.SystemAppearance;
        set => Update(d => d.OverlayAppearance = OverlayReadability.NormalizeAppearance(value));
    }

    public string OverlayTranscriptMode
    {
        get => _data.OverlayTranscriptMode;
        set => Update(d => d.OverlayTranscriptMode = value);
    }

    /// <summary>When the assistant answers on its own: "questions", "everything" or "onRequest" (macOS replyMode).</summary>
    public string ReplyMode
    {
        get => _data.ReplyMode;
        set => Update(d => d.ReplyMode = value);
    }

    /// <summary>Answer a skipped turn once the other person stays quiet (macOS answerAfterPause).</summary>
    public bool AnswerAfterPause
    {
        get => _data.AnswerAfterPause;
        set => Update(d => d.AnswerAfterPause = value);
    }

    public double AnswerPauseSeconds
    {
        get => _data.AnswerPauseSeconds;
        set => Update(d => d.AnswerPauseSeconds = value);
    }

    /// <summary>Tint the line to say first and the example in each finished answer (macOS highlightKeyLines).</summary>
    public bool HighlightKeyLines
    {
        get => _data.HighlightKeyLines;
        set => Update(d => d.HighlightKeyLines = value);
    }

    /// <summary>Record from another microphone when the default is a Bluetooth headset (macOS avoidBluetoothMicrophone).</summary>
    public bool AvoidBluetoothMicrophone
    {
        get => _data.AvoidBluetoothMicrophone;
        set => Update(d => d.AvoidBluetoothMicrophone = value);
    }

    /// <summary>Endpoint id of the microphone picked in Settings; null = system default (macOS pickedMicrophoneUID).</summary>
    public string? PickedMicrophoneId
    {
        get => _data.PickedMicrophoneId;
        set => Update(d => d.PickedMicrophoneId = string.IsNullOrEmpty(value) ? null : value);
    }

    /// <summary>Off shows only the speaker's transcript (macOS transcribeMicrophone).</summary>
    public bool TranscribeMicrophone
    {
        get => _data.TranscribeMicrophone;
        set => Update(d => d.TranscribeMicrophone = value);
    }

    /// <summary>Settings › Audio: "Ask to start when a call begins" (macOS autoDetectMeetings).</summary>
    public bool AutoDetectMeetings
    {
        get => _data.AutoDetectMeetings;
        set => Update(d => d.AutoDetectMeetings = value);
    }

    /// <summary>Settings › Audio: "Pause my mic while I'm muted" (macOS pauseMicWhenMuted).</summary>
    public bool PauseMicWhenMuted
    {
        get => _data.PauseMicWhenMuted;
        set => Update(d => d.PauseMicWhenMuted = value);
    }

    public bool AnswerReadyChime
    {
        get => _data.AnswerReadyChime;
        set => Update(d => d.AnswerReadyChime = value);
    }

    public bool FocusMode
    {
        get => _data.FocusMode;
        set => Update(d => d.FocusMode = value);
    }

    public bool AdaptiveModelSelection
    {
        get => _data.AdaptiveModelSelection;
        set => Update(d => d.AdaptiveModelSelection = value);
    }

    public bool CompanionModeEnabled
    {
        get => _data.CompanionModeEnabled;
        set => Update(d => d.CompanionModeEnabled = value);
    }

    public bool EnableProcessDisguise
    {
        get => _data.EnableProcessDisguise;
        set => Update(d => d.EnableProcessDisguise = value);
    }

    public string SelectedModel
    {
        get => _data.SelectedModel;
        set => Update(d => d.SelectedModel = value);
    }

    public string SelectedWhisperModel
    {
        get => _data.SelectedWhisperModel;
        set => Update(d => d.SelectedWhisperModel = value);
    }

    public double GenerationTemperature
    {
        get => _data.GenerationTemperature;
        set => Update(d => d.GenerationTemperature = value);
    }

    public int MaxOutputTokens
    {
        get => _data.MaxOutputTokens;
        set => Update(d => d.MaxOutputTokens = value);
    }

    public string TranscriptionEngine
    {
        get => _data.TranscriptionEngine;
        set => Update(d => d.TranscriptionEngine = value);
    }

    /// <summary>
    /// Controls how the microphone and system-audio lanes are routed. This is the
    /// Windows counterpart of macOS TranscriptionRoutingMode and deliberately uses
    /// the same persisted raw values so the two shells share one preference contract.
    /// </summary>
    public string TranscriptionRoutingMode
    {
        get => _data.TranscriptionRoutingMode;
        set => Update(d => d.TranscriptionRoutingMode = value);
    }

    public bool MobileSyncEnabled
    {
        get => _data.MobileSyncEnabled;
        set => Update(d => d.MobileSyncEnabled = value);
    }

    public string MeetingAudioLanguage
    {
        get => _data.MeetingAudioLanguage;
        set => Update(d => d.MeetingAudioLanguage = value);
    }

    public string Theme
    {
        get => _data.Theme;
        set => Update(d => d.Theme = value);
    }

    // ── Profile fields ────────────────────────────────────────
    public string UserName
    {
        get => _data.UserName;
        set => Update(d => d.UserName = value);
    }

    public string JobRole
    {
        get => _data.JobRole;
        set => Update(d => d.JobRole = value);
    }

    public string CompanyName
    {
        get => _data.CompanyName;
        set => Update(d => d.CompanyName = value);
    }

    public string JobDescription
    {
        get => _data.JobDescription;
        set => Update(d => d.JobDescription = value);
    }

    public string ResumeText
    {
        get => _data.ResumeText;
        set => Update(d => d.ResumeText = value);
    }

    public string ResponseTone
    {
        get => _data.ResponseTone;
        set => Update(d => d.ResponseTone = value);
    }

    public string ResponseLength
    {
        get => _data.ResponseLength;
        set => Update(d => d.ResponseLength = value);
    }

    public string MeetingType
    {
        get => _data.MeetingType;
        set => Update(d => d.MeetingType = value);
    }

    public bool UseBulletPoints
    {
        get => _data.UseBulletPoints;
        set => Update(d => d.UseBulletPoints = value);
    }

    public bool SimpleLanguage
    {
        get => _data.SimpleLanguage;
        set => Update(d => d.SimpleLanguage = value);
    }

    public string Industry
    {
        get => _data.Industry;
        set => Update(d => d.Industry = value);
    }

    public string ExperienceLevel
    {
        get => _data.ExperienceLevel;
        set => Update(d => d.ExperienceLevel = value);
    }

    /// <summary>
    /// Whether an authentication change is a real sign-out. The state starts false while a
    /// stored session is restored, so a restore must not erase preferences. macOS parity:
    /// <c>AppDelegate.shouldResetSettings</c>.
    /// </summary>
    public static bool ShouldResetOnSignOut(bool? previousAuthenticated, bool currentAuthenticated) =>
        previousAuthenticated == true && !currentAuthenticated;

    /// <summary>
    /// Puts the same preferences back to their defaults that macOS resets on sign-out
    /// (<c>SettingsResetUtility.resetAllSettings</c>): overlay and transcript appearance,
    /// transcription engine, answer model, onboarding flag, audio language, mobile sync.
    /// Routing mode, theme, shortcut and response style are left alone, as on macOS.
    /// </summary>
    public void ResetForSignOut()
    {
        lock (_lock)
        {
            var defaults = new AppPreferencesData();
            _data.OverlayOpacity = defaults.OverlayOpacity;
            _data.TranscriptFontSize = defaults.TranscriptFontSize;
            _data.StealthMode = defaults.StealthMode;
            _data.StealthOnMeetingStart = defaults.StealthOnMeetingStart;
            _data.ClickThrough = defaults.ClickThrough;
            _data.TeleprompterMode = defaults.TeleprompterMode;
            _data.MetronomeEnabled = defaults.MetronomeEnabled;
            _data.OverlayWidth = defaults.OverlayWidth;
            _data.OverlaySingleWidth = defaults.OverlaySingleWidth;
            _data.OverlayHeight = defaults.OverlayHeight;
            _data.OverlaySizePreset = defaults.OverlaySizePreset;
            _data.OverlayLayoutStyle = defaults.OverlayLayoutStyle;
            _data.OverlayAppearance = defaults.OverlayAppearance;
            _data.FocusMode = defaults.FocusMode;
            _data.CodePanelHeight = defaults.CodePanelHeight;
            _data.TranscriptionEngine = defaults.TranscriptionEngine;
            _data.SelectedWhisperModel = defaults.SelectedWhisperModel;
            _data.EnableSystemAudio = defaults.EnableSystemAudio;
            _data.TranscribeMicrophone = defaults.TranscribeMicrophone;
            _data.SelectedModel = defaults.SelectedModel;
            _data.AdaptiveModelSelection = defaults.AdaptiveModelSelection;
            _data.OnboardingComplete = false;
            _data.OnboardingStep = 0;
            _data.OnboardingUseCase = "";
            _data.MeetingAudioLanguage = defaults.MeetingAudioLanguage;
            _data.CompanionModeEnabled = defaults.CompanionModeEnabled;
            Persist();
        }
        ClearProfileMirrors();
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(string.Empty));
    }

    /// <summary>Alias for ResetAll — used by SettingsViewModel.</summary>
    public void Reset() => ResetAll();

    public void ResetAll()
    {
        lock (_lock)
        {
            try
            {
                if (File.Exists(_settingsPath)) File.Delete(_settingsPath);
                _persistenceUnavailable = false;
            }
            catch (Exception ex)
            {
                AppLogger.Core.Error("Failed to remove app preferences during reset", ex);
                return;
            }
            _data = new AppPreferencesData();
            Persist();
        }
    }

    /// <summary>
    /// Profile details belong to the account-scoped encrypted ProfileManager.
    /// Keep these fields only as an in-memory onboarding bridge and erase the
    /// process-global mirror whenever it has been consumed or scope changes.
    /// </summary>
    public void ClearProfileMirrors()
    {
        lock (_lock)
        {
            _data.UserName = string.Empty;
            _data.JobRole = string.Empty;
            _data.CompanyName = string.Empty;
            _data.JobDescription = string.Empty;
            _data.ResumeText = string.Empty;
            _data.Industry = string.Empty;
            _data.ExperienceLevel = string.Empty;
            Persist();
        }
    }

    private void Update(Action<AppPreferencesData> mutator, [CallerMemberName] string? propertyName = null)
    {
        lock (_lock)
        {
            mutator(_data);
            Persist();
        }

        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName));
    }

    private AppPreferencesData Load()
    {
        try
        {
            Directory.CreateDirectory(AppConfig.AppDataDirectory);
            if (!File.Exists(_settingsPath))
                return new AppPreferencesData();

            var opened = LocalDataProtection.ReadFile(_settingsPath, "preferences:global");
            var loaded = JsonSerializer.Deserialize<AppPreferencesData>(opened.Data)
                ?? throw new JsonException("Preferences payload was empty.");
            if (opened.WasPlaintext)
            {
                LocalDataProtection.WriteFile(_settingsPath, opened.Data, "preferences:global");
            }
            return loaded;
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to load app preferences", ex);
            // Keep the unreadable file for inspection, then start clean. Refusing to write at
            // all meant every setting changed in this session was silently dropped.
            try
            {
                File.Move(_settingsPath, _settingsPath + ".unreadable", overwrite: true);
            }
            catch (Exception moveEx)
            {
                AppLogger.Core.Error("Could not set aside unreadable app preferences", moveEx);
                _persistenceUnavailable = true;
            }
            return new AppPreferencesData();
        }
    }

    private void Persist()
    {
        try
        {
            if (_persistenceUnavailable)
            {
                AppLogger.Core.Error("Preferences persistence is unavailable; refusing to overwrite unreadable protected data");
                return;
            }
            Directory.CreateDirectory(AppConfig.AppDataDirectory);
            var json = JsonSerializer.Serialize(_data, new JsonSerializerOptions { WriteIndented = true });
            LocalDataProtection.WriteFile(
                _settingsPath,
                System.Text.Encoding.UTF8.GetBytes(json),
                "preferences:global");
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to persist app preferences", ex);
        }
    }

    private sealed class AppPreferencesData
    {
        public bool OnboardingComplete { get; set; }
        public int OnboardingStep { get; set; }
        public string OnboardingUseCase { get; set; } = "";
        public string? LastSeenAppVersion { get; set; }
        public List<string> DismissedPromoOffers { get; set; } = new();
        public string? SyncSettingsAccount { get; set; }
        public double OverlayWidth { get; set; } = OverlayLayoutPolicy.DefaultWidth;
        public double OverlaySingleWidth { get; set; }
        public double OverlayHeight { get; set; }
        public string OverlayShortcutId { get; set; } = OverlayShortcut.DefaultId;
        public string? ShortcutBindingsJson { get; set; }
        public double CodePanelHeight { get; set; } = 340;
        public string CodingLanguage { get; set; } = "auto";
        public bool VerifySolutionsByRunning { get; set; } = true;
        public bool ShowAiAnswersInHistory { get; set; } = true;
        public bool CodingSupportEnabled { get; set; } = true;
        public bool OverlayExpanded { get; set; }
        public bool ControlBarMinimized { get; set; }
        // See-through by default and the standard 14 pt reading size (macOS OverlaySurface).
        public double OverlayOpacity { get; set; } = 0.35;
        public double TranscriptFontSize { get; set; } = 14.0;
        public bool StealthMode { get; set; } = true;
        public bool StealthOnMeetingStart { get; set; } = true;
        public bool ClickThrough { get; set; }
        public bool CalendarTodayEnabled { get; set; } = true;
        public bool CalendarRemindersEnabled { get; set; } = true;
        public bool CalendarAIMeetingType { get; set; }
        public bool AutoSuggest { get; set; } = true;
        public bool? AcousticEchoCancellationOverride { get; set; }
        public bool EnableSystemAudio { get; set; }
        public bool TeleprompterMode { get; set; }
        public bool MetronomeEnabled { get; set; } = true;
        public bool GlanceMode { get; set; }
        public bool AnswerReadyChime { get; set; }
        public bool HighlightKeyLines { get; set; } = true;
        public bool AvoidBluetoothMicrophone { get; set; } = true;
        public string? PickedMicrophoneId { get; set; }
        public bool TranscribeMicrophone { get; set; } = true;
        public bool AutoDetectMeetings { get; set; } = true;
        public bool PauseMicWhenMuted { get; set; } = true;
        public string ReplyMode { get; set; } = "questions";
        public string OverlayTranscriptMode { get; set; } = "ticker";
        public string? OverlaySizePreset { get; set; }
        public string? OverlayLayoutStyle { get; set; }
        public string OverlayAppearance { get; set; } = OverlayReadability.DarkAppearance;
        public bool AnswerAfterPause { get; set; }
        public double AnswerPauseSeconds { get; set; } = 3;
        public bool FocusMode { get; set; }
        public bool AdaptiveModelSelection { get; set; }
        public bool CompanionModeEnabled { get; set; }
        public bool EnableProcessDisguise { get; set; }
        public string SelectedModel { get; set; } = AppConfig.PrimaryGeminiModel;
        public bool AnswerModelMigratedToGpt6Luna { get; set; }
        public bool OverlayTextRaisedToStandard { get; set; }
        public bool OverlayWidthResetToStandard { get; set; }
        public string SelectedWhisperModel { get; set; } = "base.en";
        public double GenerationTemperature { get; set; } = AppConfig.GenerationTemperature;
        public int MaxOutputTokens { get; set; } = AppConfig.MaxOutputTokens;
        public string TranscriptionEngine { get; set; } = "whisper";
        public string TranscriptionRoutingMode { get; set; } = "smart_saver";
        public bool MobileSyncEnabled { get; set; }
        public string MeetingAudioLanguage { get; set; } = "English";
        public string Theme { get; set; } = "system";
        // Onboarding bridge only. Account profile data is persisted exclusively
        // by the account-scoped encrypted ProfileManager.
        [JsonIgnore] public string UserName { get; set; } = string.Empty;
        [JsonIgnore] public string JobRole { get; set; } = string.Empty;
        [JsonIgnore] public string CompanyName { get; set; } = string.Empty;
        [JsonIgnore] public string JobDescription { get; set; } = string.Empty;
        [JsonIgnore] public string ResumeText { get; set; } = string.Empty;
        public string ResponseTone { get; set; } = "Balanced";
        public string ResponseLength { get; set; } = "Concise & Direct";
        public string MeetingType { get; set; } = "Interview";
        public bool UseBulletPoints { get; set; } = true;
        public bool SimpleLanguage { get; set; }
        [JsonIgnore] public string Industry { get; set; } = string.Empty;
        [JsonIgnore] public string ExperienceLevel { get; set; } = string.Empty;
    }
}
