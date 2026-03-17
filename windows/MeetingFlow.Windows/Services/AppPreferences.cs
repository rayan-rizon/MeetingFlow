using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.CompilerServices;
using System.Text.Json;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Lightweight JSON-backed preferences store for the Windows app.
/// Mirrors the AppStorage / UserDefaults usage on macOS.
/// Implements INotifyPropertyChanged so consumers (e.g. App.xaml.cs)
/// can react to preference changes like stealth mode toggling.
/// </summary>
public sealed class AppPreferences : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;
    public static readonly AppPreferences Shared = new();

    private readonly object _lock = new();
    private readonly string _settingsPath;
    private AppPreferencesData _data;

    private AppPreferences()
    {
        _settingsPath = Path.Combine(AppConfig.AppDataDirectory, "preferences.json");
        _data = Load();
    }

    public bool OnboardingComplete
    {
        get => _data.OnboardingComplete;
        set => Update(d => d.OnboardingComplete = value);
    }

    public double OverlayWidth
    {
        get => _data.OverlayWidth;
        set => Update(d => d.OverlayWidth = value);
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

    public bool OverlayExpanded
    {
        get => _data.OverlayExpanded;
        set => Update(d => d.OverlayExpanded = value);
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

    public bool AutoSuggest
    {
        get => _data.AutoSuggest;
        set => Update(d => d.AutoSuggest = value);
    }

    public bool EnableSystemAudio
    {
        get => _data.EnableSystemAudio;
        set => Update(d => d.EnableSystemAudio = value);
    }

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

    /// <summary>User's theme preference: "system" (follow Windows), "light", or "dark".</summary>
    public string Theme
    {
        get => _data.Theme;
        set => Update(d => d.Theme = value);
    }

    public void ResetAll()
    {
        lock (_lock)
        {
            _data = new AppPreferencesData();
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
            {
                return new AppPreferencesData();
            }

            var json = File.ReadAllText(_settingsPath);
            return JsonSerializer.Deserialize<AppPreferencesData>(json) ?? new AppPreferencesData();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to load app preferences", ex);
            return new AppPreferencesData();
        }
    }

    private void Persist()
    {
        try
        {
            Directory.CreateDirectory(AppConfig.AppDataDirectory);
            var json = JsonSerializer.Serialize(_data, new JsonSerializerOptions { WriteIndented = true });
            File.WriteAllText(_settingsPath, json);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to persist app preferences", ex);
        }
    }

    private sealed class AppPreferencesData
    {
        public bool OnboardingComplete { get; set; }
        public double OverlayWidth { get; set; } = 720;
        public double OverlayHeight { get; set; } = 360;
        public double CodePanelHeight { get; set; } = 350;
        public bool OverlayExpanded { get; set; }
        public double OverlayOpacity { get; set; } = 0.95;
        public double TranscriptFontSize { get; set; } = 13.0;
        public bool StealthMode { get; set; } = true;
        public bool AutoSuggest { get; set; } = true;
        public bool EnableSystemAudio { get; set; }
        public bool TeleprompterMode { get; set; }
        public bool MetronomeEnabled { get; set; } = true;
        public bool FocusMode { get; set; }
        public bool AdaptiveModelSelection { get; set; }
        public bool CompanionModeEnabled { get; set; }
        public bool EnableProcessDisguise { get; set; }
        public string SelectedModel { get; set; } = "gemini-2.5-flash";
        public string SelectedWhisperModel { get; set; } = "base.en";
        public double GenerationTemperature { get; set; } = AppConfig.GenerationTemperature;
        public int MaxOutputTokens { get; set; } = AppConfig.MaxOutputTokens;
        public string TranscriptionEngine { get; set; } = "whisper";
        public bool MobileSyncEnabled { get; set; }
        public string MeetingAudioLanguage { get; set; } = "English (recommended)";
        public string Theme { get; set; } = "system"; // "system", "light", or "dark"
    }
}

