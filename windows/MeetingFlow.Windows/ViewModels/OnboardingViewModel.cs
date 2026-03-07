using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Windows.Input;
using MeetingFlow.Windows.Services;

namespace MeetingFlow.Windows.ViewModels;

/// <summary>
/// Windows onboarding aligned to the macOS flow:
/// permissions, tailoring, role/details, hotkeys, done.
/// </summary>
public sealed class OnboardingViewModel : INotifyPropertyChanged
{
    public const int PermissionsTabIndex = 0;
    public const int AiTabIndex = 1;

    private readonly MeetingSessionService _session;
    private int _currentStep;
    private string _outputLanguage = "English";
    private string _meetingAudioLanguage = "English (recommended)";
    private string _targetRole = string.Empty;
    private string _customRole = string.Empty;
    private string _yearsOfExperience = string.Empty;

    public OnboardingViewModel(MeetingSessionService session)
    {
        _session = session;

        NextCommand = new RelayCommand(_ => GoNext(), _ => CanGoNext);
        BackCommand = new RelayCommand(_ => GoBack(), _ => CanGoBack);
    }

    public event Action? OnComplete;
    public event PropertyChangedEventHandler? PropertyChanged;

    public ICommand NextCommand { get; }
    public ICommand BackCommand { get; }

    public List<string> OutputLanguageOptions { get; } =
    [
        "English",
        "Spanish",
        "German",
        "French",
        "Hindi",
        "Bengali",
        "Japanese"
    ];

    public List<string> MeetingAudioLanguageOptions { get; } =
    [
        "English (recommended)",
        "Spanish",
        "German",
        "French",
        "Hindi",
        "Bengali",
        "Japanese"
    ];

    public List<string> RoleOptions { get; } =
    [
        "Software Engineer",
        "Product Manager",
        "Data Analyst",
        "Designer",
        "Marketing",
        "Sales",
        "Other"
    ];

    public List<string> ExperienceOptions { get; } =
    [
        "0-1 years",
        "2-4 years",
        "5-8 years",
        "9+ years"
    ];

    public int CurrentStep
    {
        get => _currentStep;
        set
        {
            if (!SetField(ref _currentStep, value))
            {
                return;
            }

            OnPropertyChanged(nameof(IsStep1));
            OnPropertyChanged(nameof(IsStep2));
            OnPropertyChanged(nameof(IsStep3));
            OnPropertyChanged(nameof(IsStep4));
            OnPropertyChanged(nameof(IsStep5));
            OnPropertyChanged(nameof(CanGoBack));
            OnPropertyChanged(nameof(CanGoNext));
            OnPropertyChanged(nameof(NextButtonText));
        }
    }

    public bool IsStep1 => CurrentStep == 0;
    public bool IsStep2 => CurrentStep == 1;
    public bool IsStep3 => CurrentStep == 2;
    public bool IsStep4 => CurrentStep == 3;
    public bool IsStep5 => CurrentStep == 4;

    public bool CanGoBack => CurrentStep > 0;

    public bool CanGoNext => CurrentStep switch
    {
        0 => true,
        1 => !string.IsNullOrWhiteSpace(OutputLanguage) && !string.IsNullOrWhiteSpace(MeetingAudioLanguage),
        2 => !string.IsNullOrWhiteSpace(ResolvedRole) && !string.IsNullOrWhiteSpace(YearsOfExperience),
        3 => true,
        4 => true,
        _ => false
    };

    public string NextButtonText => CurrentStep switch
    {
        3 => "Finish Setup",
        4 => "Start Using",
        _ => "Continue"
    };

    public string OutputLanguage
    {
        get => _outputLanguage;
        set
        {
            if (!SetField(ref _outputLanguage, value))
            {
                return;
            }

            OnPropertyChanged(nameof(CanGoNext));
        }
    }

    public string MeetingAudioLanguage
    {
        get => _meetingAudioLanguage;
        set
        {
            if (!SetField(ref _meetingAudioLanguage, value))
            {
                return;
            }

            OnPropertyChanged(nameof(CanGoNext));
        }
    }

    public string TargetRole
    {
        get => _targetRole;
        set
        {
            if (!SetField(ref _targetRole, value))
            {
                return;
            }

            OnPropertyChanged(nameof(IsCustomRoleVisible));
            OnPropertyChanged(nameof(CanGoNext));
        }
    }

    public bool IsCustomRoleVisible => TargetRole == "Other";

    public string CustomRole
    {
        get => _customRole;
        set
        {
            if (!SetField(ref _customRole, value))
            {
                return;
            }

            OnPropertyChanged(nameof(CanGoNext));
        }
    }

    public string YearsOfExperience
    {
        get => _yearsOfExperience;
        set
        {
            if (!SetField(ref _yearsOfExperience, value))
            {
                return;
            }

            OnPropertyChanged(nameof(CanGoNext));
        }
    }

    public bool HasGeminiKey => _session.HasApiKey();

    private string ResolvedRole => TargetRole == "Other" ? CustomRole.Trim() : TargetRole.Trim();

    private void GoNext()
    {
        if (CurrentStep >= 4)
        {
            Complete();
            return;
        }

        CurrentStep += 1;
    }

    private void GoBack()
    {
        if (CurrentStep == 0)
        {
            return;
        }

        CurrentStep -= 1;
    }

    private void Complete()
    {
        var profile = ProfileManager.Shared.ActiveProfile;
        profile.MeetingType = "Interview";
        profile.Role = ResolvedRole;
        profile.ExperienceLevel = YearsOfExperience;
        profile.InterviewLanguage = MapLanguageCode(OutputLanguage);
        profile.ProfileName = string.IsNullOrWhiteSpace(profile.ProfileName) ? "Default Profile" : profile.ProfileName;
        ProfileManager.Shared.SaveProfile(profile);

        AppPreferences.Shared.SelectedWhisperModel = ResolveWhisperModel(MeetingAudioLanguage);
        AppPreferences.Shared.TranscriptionEngine = "whisper";
        AppPreferences.Shared.OnboardingComplete = true;

        OnComplete?.Invoke();
    }

    private static string ResolveWhisperModel(string meetingAudioLanguage)
    {
        return meetingAudioLanguage.StartsWith("English", StringComparison.OrdinalIgnoreCase)
            ? "base.en"
            : "base";
    }

    private static string MapLanguageCode(string language) => language switch
    {
        "Spanish" => "es",
        "German" => "de",
        "French" => "fr",
        "Hindi" => "hi",
        "Bengali" => "bn",
        "Japanese" => "ja",
        _ => "en"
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
