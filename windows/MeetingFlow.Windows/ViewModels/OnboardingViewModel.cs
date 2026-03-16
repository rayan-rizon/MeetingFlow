using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Windows.Input;
using MeetingFlow.Windows.Services;

namespace MeetingFlow.Windows.ViewModels;

/// <summary>
/// Windows onboarding aligned to the macOS flow:
/// permissions, tailoring, role details, hotkeys, done.
/// </summary>
public sealed class OnboardingViewModel : INotifyPropertyChanged
{
    public const int PermissionsTabIndex = 0;
    public const int AiTabIndex = SettingsViewModel.AiTabIndex;

    private readonly MeetingSessionService _session;
    private int _currentStep;
    private string _outputLanguage = "English";
    private string _meetingAudioLanguage = "English (recommended)";
    private string _targetRole = "Software Engineer";
    private string _customRole = string.Empty;
    private string _yearsOfExperience = "0-1 years";

    public OnboardingViewModel(MeetingSessionService session)
    {
        _session = session;

        AuthVM.CloseRequested += () =>
        {
            if (CurrentStep == 1)
            {
                GoNext();
            }
        };

        var profile = ProfileManager.Shared.ActiveProfile;
        if (!string.IsNullOrWhiteSpace(profile.Role))
        {
            if (RoleOptions.Contains(profile.Role))
            {
                _targetRole = profile.Role;
            }
            else
            {
                _targetRole = "Other";
                _customRole = profile.Role;
            }
        }

        if (!string.IsNullOrWhiteSpace(profile.ExperienceLevel) && ExperienceOptions.Contains(profile.ExperienceLevel))
        {
            _yearsOfExperience = profile.ExperienceLevel;
        }

        NextCommand = new RelayCommand(_ => GoNext(), _ => CanGoNext);
        BackCommand = new RelayCommand(_ => GoBack(), _ => CanGoBack);

        SupabaseService.Shared.PropertyChanged += (s, e) =>
        {
            if (e.PropertyName == nameof(SupabaseService.Shared.IsAuthenticated))
            {
                OnPropertyChanged(nameof(CanGoNext));
                if (CurrentStep == 1 && SupabaseService.Shared.IsAuthenticated)
                {
                    GoNext();
                }
            }
        };
    }

    public event Action? OnComplete;
    public event PropertyChangedEventHandler? PropertyChanged;

    public ICommand NextCommand { get; }
    public ICommand BackCommand { get; }

    public List<string> OutputLanguageOptions { get; } =
    [
        "English",
        "Spanish",
        "French",
        "German",
        "Hindi",
        "Bengali",
        "Japanese"
    ];

    public List<string> MeetingAudioLanguageOptions { get; } =
    [
        "English (recommended)",
        "Spanish",
        "French",
        "German",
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

    public AuthViewModel AuthVM { get; } = new AuthViewModel();

    // Steps: 0=Permissions, 1=Auth, 2=Personalize (language+role), 3=Hotkey, 4=Preview, 5=Done
    public bool IsStep1 => CurrentStep == 0;
    public bool IsStep2 => CurrentStep == 1;
    public bool IsStep3 => CurrentStep == 2; // Personalize (merged language + role)
    public bool IsStep4 => CurrentStep == 3; // Hotkey
    public bool IsStep5 => CurrentStep == 4; // Preview (how it works)
    public bool IsStep6 => CurrentStep == 5; // Done
    public bool CanGoBack => CurrentStep > 0;

    public bool CanGoNext => CurrentStep switch
    {
        0 => true,
        1 => true, // Allow skipping auth — enforce at first "Start Meeting" click
        2 => !string.IsNullOrWhiteSpace(OutputLanguage) && !string.IsNullOrWhiteSpace(MeetingAudioLanguage)
             && !string.IsNullOrWhiteSpace(ResolvedRole) && !string.IsNullOrWhiteSpace(YearsOfExperience),
        _ => true
    };

    /// <summary>True when auth step is active but user isn't signed in (shows "Skip for now" hint).</summary>
    public bool ShowAuthSkipHint => CurrentStep == 1 && !SupabaseService.Shared.IsAuthenticated;

    public string NextButtonText => CurrentStep switch
    {
        4 => "Finish Setup",
        5 => "Start Using",
        _ => "Continue"
    };

    public string OutputLanguage
    {
        get => _outputLanguage;
        set
        {
            if (SetField(ref _outputLanguage, value))
            {
                OnPropertyChanged(nameof(CanGoNext));
            }
        }
    }

    public string MeetingAudioLanguage
    {
        get => _meetingAudioLanguage;
        set
        {
            if (SetField(ref _meetingAudioLanguage, value))
            {
                OnPropertyChanged(nameof(CanGoNext));
            }
        }
    }

    public string TargetRole
    {
        get => _targetRole;
        set
        {
            if (SetField(ref _targetRole, value))
            {
                OnPropertyChanged(nameof(IsCustomRoleVisible));
                OnPropertyChanged(nameof(CanGoNext));
            }
        }
    }

    public bool IsCustomRoleVisible => TargetRole == "Other";

    public string CustomRole
    {
        get => _customRole;
        set
        {
            if (SetField(ref _customRole, value))
            {
                OnPropertyChanged(nameof(CanGoNext));
            }
        }
    }

    public string YearsOfExperience
    {
        get => _yearsOfExperience;
        set
        {
            if (SetField(ref _yearsOfExperience, value))
            {
                OnPropertyChanged(nameof(CanGoNext));
            }
        }
    }

    private string ResolvedRole => TargetRole == "Other" ? CustomRole.Trim() : TargetRole.Trim();

    private void GoNext()
    {
        if (CurrentStep >= 5)
        {
            Complete();
            return;
        }

        CurrentStep += 1;
    }

    private void GoBack()
    {
        if (CurrentStep > 0)
        {
            CurrentStep -= 1;
        }
    }

    private async void Complete()
    {
        _ = _session;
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

        if (SupabaseService.Shared.IsAuthenticated)
        {
            var metadata = new
            {
                targetRole = ResolvedRole,
                experience = YearsOfExperience,
                outputLang = OutputLanguage,
                meetingLang = MeetingAudioLanguage
            };
            try 
            {
                await SupabaseService.Shared.UpdateUserMetadataAsync(metadata);
            } 
            catch { /* Best effort */ }
        }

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
        _ => "en",
    };

    private bool SetField<T>(ref T field, T value, [CallerMemberName] string? propertyName = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value))
        {
            return false;
        }

        field = value;
        OnPropertyChanged(propertyName);
        return true;
    }

    private void OnPropertyChanged([CallerMemberName] string? propertyName = null)
        => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName));
}
