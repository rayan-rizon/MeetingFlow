using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Text.Json;
using System.Threading;
using System.Windows;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Manages user profiles with persistence.
/// Port of ProfileManager.swift (macOS).
///
/// Features:
/// - Multi-profile CRUD
/// - Active profile selection
/// - JSON file persistence
/// - Debounced save (400ms) for text field editing
/// - Thread-safe Dispatcher invocation
/// </summary>
public sealed class ProfileManager : INotifyPropertyChanged
{
    // ── Singleton ─────────────────────────────────────────────
    public static readonly ProfileManager Shared = new();

    // ── State ─────────────────────────────────────────────────
    private ObservableCollection<UserProfileModel> _profiles = new();
    private UserProfileModel _activeProfile;
    private Timer? _debounceTimer;
    private UserProfileModel? _pendingProfile;
    private readonly object _debounceLock = new();
    private string _currentScopeId = LocalDataScope.SignedOutScope;

    public ObservableCollection<UserProfileModel> Profiles
    {
        get => _profiles;
        private set => SetField(ref _profiles, value);
    }

    public UserProfileModel ActiveProfile
    {
        get => _activeProfile;
        private set => SetField(ref _activeProfile, value);
    }

    // ── Constructor ───────────────────────────────────────────

    private ProfileManager()
    {
        var loaded = LoadProfilesForScope(_currentScopeId);
        if (loaded.Count == 0)
        {
            loaded.Add(UserProfileModel.CreateDefault());
        }

        _profiles = new ObservableCollection<UserProfileModel>(loaded);
        _activeProfile = loaded.First();

        // Try to restore active profile from settings
        var activeId = LoadActiveProfileIdForScope(_currentScopeId);
        if (activeId.HasValue)
        {
            var found = loaded.FirstOrDefault(p => p.Id == activeId.Value);
            if (found != null)
                _activeProfile = found;
        }

        AppLogger.Core.Info($"ProfileManager initialized with {_profiles.Count} profiles");
    }

    // ── CRUD ──────────────────────────────────────────────────

    public void SetActiveProfile(Guid id)
    {
        var profile = _profiles.FirstOrDefault(p => p.Id == id);
        if (profile == null) return;

        ActiveProfile = profile;
        SaveActiveProfileId(id);
        AppLogger.Core.Info($"Active profile: {profile.ProfileName}");
    }

    public void SaveProfile(UserProfileModel profile)
    {
        var existing = _profiles.FirstOrDefault(p => p.Id == profile.Id);
        if (existing != null)
        {
            var index = _profiles.IndexOf(existing);
            _profiles[index] = profile;
        }
        else
        {
            _profiles.Add(profile);
        }

        if (ActiveProfile.Id == profile.Id)
            ActiveProfile = profile;

        PersistProfiles();
    }

    public void DeleteProfile(Guid id)
    {
        if (_profiles.Count <= 1) return; // Keep at least one

        var profile = _profiles.FirstOrDefault(p => p.Id == id);
        if (profile == null) return;

        _profiles.Remove(profile);

        if (ActiveProfile.Id == id)
            SetActiveProfile(_profiles.First().Id);

        PersistProfiles();
    }

    public UserProfileModel CreateNewProfile(string name = "New Profile")
    {
        var profile = UserProfileModel.CreateDefault();
        profile.ProfileName = name;
        _profiles.Add(profile);
        PersistProfiles();
        return profile;
    }

    // ── Debounced Save ────────────────────────────────────────

    /// <summary>
    /// Save after 400ms of inactivity — prevents excessive saves during typing.
    /// </summary>
    public void DebouncedSaveProfile(UserProfileModel profile)
    {
        lock (_debounceLock)
        {
            _pendingProfile = profile;
            _debounceTimer?.Dispose();
            _debounceTimer = new Timer(_ =>
            {
                UserProfileModel? p;
                lock (_debounceLock) { p = _pendingProfile; _pendingProfile = null; }
                if (p != null)
                {
                    Application.Current?.Dispatcher?.BeginInvoke(() => SaveProfile(p));
                }
            }, null, 400, Timeout.Infinite);
        }
    }

    /// <summary>Flush any pending debounced save immediately.</summary>
    public void FlushPendingSave()
    {
        lock (_debounceLock)
        {
            _debounceTimer?.Dispose();
            _debounceTimer = null;
            if (_pendingProfile != null)
            {
                var p = _pendingProfile;
                _pendingProfile = null;
                SaveProfile(p);
            }
        }
    }

    public void ReloadForUser(string? userId)
    {
        FlushPendingSave();

        var nextScopeId = LocalDataScope.ScopeIdFor(userId);
        if (!string.Equals(nextScopeId, LocalDataScope.SignedOutScope, StringComparison.Ordinal))
        {
            MigrateLegacyProfilesIfNeeded(nextScopeId);
        }

        _currentScopeId = nextScopeId;
        LoadIntoMemory(nextScopeId);
        AppLogger.Core.Info($"Profile manager scope switched to {_currentScopeId}");
    }

    public void WipeAllData()
    {
        FlushPendingSave();

        try
        {
            if (Directory.Exists(LocalDataScope.AccountsDirectory))
            {
                foreach (var scopeDirectory in Directory.GetDirectories(LocalDataScope.AccountsDirectory))
                {
                    var profilesDirectory = Path.Combine(scopeDirectory, "profiles");
                    if (Directory.Exists(profilesDirectory))
                    {
                        Directory.Delete(profilesDirectory, true);
                    }
                }
            }

            if (File.Exists(LocalDataScope.LegacyProfilesFilePath))
            {
                File.Delete(LocalDataScope.LegacyProfilesFilePath);
            }

            if (File.Exists(LocalDataScope.LegacyActiveProfilePath))
            {
                File.Delete(LocalDataScope.LegacyActiveProfilePath);
            }
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to wipe profiles", ex);
        }
        finally
        {
            _currentScopeId = LocalDataScope.SignedOutScope;
            LoadIntoMemory(_currentScopeId);
        }
    }

    // ── Persistence ───────────────────────────────────────────

    private void PersistProfiles()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(CurrentProfilesFilePath)!);
            var json = JsonSerializer.Serialize(_profiles.ToList(), new JsonSerializerOptions
            {
                WriteIndented = true
            });
            File.WriteAllText(CurrentProfilesFilePath, json);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to save profiles", ex);
        }
    }

    private static List<UserProfileModel> LoadProfilesForScope(string scopeId)
    {
        try
        {
            var path = LocalDataScope.ScopedProfilesFilePathForScopeId(scopeId);
            if (File.Exists(path))
            {
                var json = File.ReadAllText(path);
                return JsonSerializer.Deserialize<List<UserProfileModel>>(json) ?? new();
            }
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to load profiles", ex);
        }
        return new();
    }

    private string CurrentProfilesFilePath =>
        LocalDataScope.ScopedProfilesFilePathForScopeId(_currentScopeId);

    private string CurrentActiveProfilePath =>
        LocalDataScope.ScopedActiveProfilePathForScopeId(_currentScopeId);

    private void SaveActiveProfileId(Guid id)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(CurrentActiveProfilePath)!);
            File.WriteAllText(CurrentActiveProfilePath, id.ToString());
        }
        catch { }
    }

    private static Guid? LoadActiveProfileIdForScope(string scopeId)
    {
        try
        {
            var path = LocalDataScope.ScopedActiveProfilePathForScopeId(scopeId);
            if (File.Exists(path) && Guid.TryParse(File.ReadAllText(path).Trim(), out var id))
                return id;
        }
        catch { }
        return null;
    }

    private void LoadIntoMemory(string scopeId)
    {
        var loaded = LoadProfilesForScope(scopeId);
        if (loaded.Count == 0)
        {
            loaded.Add(UserProfileModel.CreateDefault());
        }

        Profiles = new ObservableCollection<UserProfileModel>(loaded);

        var activeProfile = loaded.First();
        var activeId = LoadActiveProfileIdForScope(scopeId);
        if (activeId.HasValue)
        {
            var found = loaded.FirstOrDefault(p => p.Id == activeId.Value);
            if (found != null)
            {
                activeProfile = found;
            }
        }

        ActiveProfile = activeProfile;
    }

    private static void MigrateLegacyProfilesIfNeeded(string scopeId)
    {
        try
        {
            var destinationProfilesPath = LocalDataScope.ScopedProfilesFilePathForScopeId(scopeId);
            if (File.Exists(destinationProfilesPath))
            {
                return;
            }

            if (File.Exists(LocalDataScope.LegacyProfilesFilePath))
            {
                Directory.CreateDirectory(Path.GetDirectoryName(destinationProfilesPath)!);
                File.Copy(LocalDataScope.LegacyProfilesFilePath, destinationProfilesPath, overwrite: false);
            }

            var destinationActiveProfilePath = LocalDataScope.ScopedActiveProfilePathForScopeId(scopeId);
            if (File.Exists(LocalDataScope.LegacyActiveProfilePath) && !File.Exists(destinationActiveProfilePath))
            {
                Directory.CreateDirectory(Path.GetDirectoryName(destinationActiveProfilePath)!);
                File.Copy(LocalDataScope.LegacyActiveProfilePath, destinationActiveProfilePath, overwrite: false);
            }
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to migrate legacy profiles", ex);
        }
    }

    // ── INotifyPropertyChanged ────────────────────────────────

    public event PropertyChangedEventHandler? PropertyChanged;
    private void SetField<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return;
        field = value;
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
    }
}

/// <summary>
/// User profile model matching macOS UserProfile struct.
/// </summary>
public class UserProfileModel
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string ProfileName { get; set; } = "Default Profile";

    // Core details
    public string Industry { get; set; } = "Tech";
    public string Role { get; set; } = "Software Engineer";
    public string ExperienceLevel { get; set; } = "Mid-Level";

    // Meeting / Interview context
    public string MeetingType { get; set; } = "Interview";
    public string Tone { get; set; } = "Balanced";
    public string ResponseLength { get; set; } = "Detailed";

    // Formatting preferences
    public bool UseBulletPoints { get; set; } = true;
    public bool SimpleLanguage { get; set; } = false;

    // Job-specific
    public string ExtraContext { get; set; } = "";
    public string ResumeText { get; set; } = "";
    public string CompanyName { get; set; } = "";
    public string JobDescription { get; set; } = "";
    public string JobPostURL { get; set; } = "";
    public string InterviewLanguage { get; set; } = "en";

    public static UserProfileModel CreateDefault() => new()
    {
        ProfileName = "Default Profile",
        Industry = "Tech",
        Role = "Software Engineer",
        ExperienceLevel = "Mid-Level",
        MeetingType = "Interview",
        Tone = "Balanced",
        ResponseLength = "Detailed",
        UseBulletPoints = true,
        ResumeText = "",
        InterviewLanguage = "en"
    };
}




