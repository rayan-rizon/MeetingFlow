using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.UI.Dispatching;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Manages user profiles with persistence.
/// Port of ProfileManager.swift (macOS) — adapted for WinUI 3 DispatcherQueue.
/// </summary>
public sealed class ProfileManager : INotifyPropertyChanged
{
    public static readonly ProfileManager Shared = new();

    private ObservableCollection<UserProfileModel> _profiles = new();
    private UserProfileModel _activeProfile;
    private Timer? _debounceTimer;
    private UserProfileModel? _pendingProfile;
    private readonly object _debounceLock = new();
    private string _currentScopeId = LocalDataScope.SignedOutScope;
    public Guid EditGeneration { get; private set; } = Guid.NewGuid();
    /// <summary>The account folder the profiles (and their reference documents) live in.</summary>
    internal string ScopeId => _currentScopeId;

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

    private ProfileManager()
    {
        var loaded = LoadProfilesForScope(_currentScopeId);
        var createdDefault = loaded.Count == 0;
        if (createdDefault)
            loaded.Add(UserProfileModel.CreateDefaultForScope(_currentScopeId));

        _profiles = new ObservableCollection<UserProfileModel>(loaded);
        _activeProfile = loaded.First();

        var activeId = LoadActiveProfileIdForScope(_currentScopeId);
        if (activeId.HasValue)
        {
            var found = loaded.FirstOrDefault(p => p.Id == activeId.Value);
            if (found != null) _activeProfile = found;
        }

        if (createdDefault) PersistProfiles();
        AppLogger.Core.Info($"ProfileManager initialized with {_profiles.Count} profiles");
    }

    public void SetActiveProfile(Guid id)
    {
        var profile = _profiles.FirstOrDefault(p => p.Id == id);
        if (profile == null) return;
        if (ActiveProfile.Id != id) EditGeneration = Guid.NewGuid();
        ActiveProfile = profile;
        SaveActiveProfileId(id);
        AppLogger.Core.Info($"Active profile: {profile.ProfileName}");
    }

    internal void ApplySyncedProfiles(List<UserProfileModel> incoming)
    {
        if (incoming.Count == 0) return;
        EditGeneration = Guid.NewGuid();
        var activeId = ActiveProfile.Id;
        Profiles = new ObservableCollection<UserProfileModel>(incoming);
        ActiveProfile = incoming.FirstOrDefault(p => p.Id == activeId) ?? incoming[0];
        ConversationContextManager.Shared.InvalidateSystemPromptCache();
        PersistProfiles();
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(Profiles)));
    }

    public void SaveProfile(UserProfileModel profile)
    {
        var existing = _profiles.FirstOrDefault(p => p.Id == profile.Id);
        if (existing != null)
        {
            // Avoid churning the ObservableCollection when the stored item is already
            // this exact instance (the common case — callers mutate ActiveProfile in
            // place and save it back). Replacing an element with the same reference
            // still raises CollectionChanged(Replace), which crashes consumers that
            // bind the collection inside an ItemsRepeater (e.g. the overlay profile
            // flyout). Only replace when it is genuinely a different object.
            if (!ReferenceEquals(existing, profile))
            {
                var index = _profiles.IndexOf(existing);
                _profiles[index] = profile;
            }
        }
        else
        {
            _profiles.Add(profile);
        }

        if (ActiveProfile.Id == profile.Id && !ReferenceEquals(ActiveProfile, profile))
            ActiveProfile = profile;

        PersistProfiles();
        // SaveProfile often mutates the same instance; notify mode-dependent UI too.
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(ActiveProfile)));
    }

    public void DeleteProfile(Guid id)
    {
        if (_profiles.Count <= 1) return;
        var profile = _profiles.FirstOrDefault(p => p.Id == id);
        if (profile == null) return;
        _profiles.Remove(profile);
        ReferenceDocumentStore.DeleteDocuments(_currentScopeId, id);
        if (ActiveProfile.Id == id)
            SetActiveProfile(_profiles.First().Id);
        PersistProfiles();
        _ = SupabaseService.Shared.ReleaseSavedProfileSlotAsync(id);
    }

    /// <summary>
    /// Copy the onboarding values stored in AppPreferences into the active profile so
    /// they actually shape AI responses (the AI runtime reads ProfileManager.ActiveProfile,
    /// not AppPreferences). Maps the onboarding's compact length/tone labels onto the
    /// canonical ResponseLength / ResponseTone values used everywhere else.
    /// </summary>
    public void SeedFromPreferences()
    {
        try
        {
            var p = AppPreferences.Shared;
            var profile = ActiveProfile;

            if (!string.IsNullOrWhiteSpace(p.JobRole)) profile.Role = p.JobRole;
            if (!string.IsNullOrWhiteSpace(p.Industry)) profile.Industry = p.Industry;
            if (!string.IsNullOrWhiteSpace(p.ExperienceLevel)) profile.ExperienceLevel = p.ExperienceLevel;
            if (!string.IsNullOrWhiteSpace(p.MeetingType)) profile.MeetingType = p.MeetingType;
            profile.Tone = MapPreferenceTone(p.ResponseTone);
            profile.ResponseLength = MapPreferenceLength(p.ResponseLength);
            profile.UseBulletPoints = p.UseBulletPoints;
            profile.SimpleLanguage = p.SimpleLanguage;

            SaveProfile(profile);
            ConversationContextManager.Shared.InvalidateSystemPromptCache();
            AppPreferences.Shared.ClearProfileMirrors();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to seed profile from preferences", ex);
        }
    }

    private static string MapPreferenceTone(string? tone) => (tone ?? string.Empty).ToLowerInvariant() switch
    {
        var t when t.Contains("formal") || t.Contains("professional") => "Formal & Professional",
        var t when t.Contains("casual") || t.Contains("friendly") => "Friendly & Casual",
        var t when t.Contains("technical") => "Highly Technical",
        var t when t.Contains("executive") || t.Contains("strategic") => "Executive/Strategic",
        _ => "Balanced"
    };

    private static string MapPreferenceLength(string? length) => (length ?? string.Empty).ToLowerInvariant() switch
    {
        var l when l.StartsWith("short") || l.Contains("concise") => "Concise & Direct",
        var l when l.StartsWith("long") || l.Contains("comprehensive") => "Comprehensive",
        _ => "Detailed & Thorough"
    };

    public UserProfileModel CreateNewProfile(string name = "New Profile")
    {
        var profile = UserProfileModel.CreateDefault();
        profile.ProfileName = name;
        _profiles.Add(profile);
        PersistProfiles();
        return profile;
    }

    /// <summary>
    /// Creates a profile only after the authenticated account has claimed a server
    /// slot. Local profile JSON remains the source of profile contents, while the
    /// server-side row prevents the Windows shell from bypassing plan limits.
    /// </summary>
    public async Task<UserProfileModel> CreateProfileAsync(string name = "New Profile")
    {
        if (!SubscriptionService.Shared.CanCreateProfile)
            throw new SavedProfileSlotException();

        var profile = UserProfileModel.CreateDefault();
        profile.ProfileName = name.Trim();
        await SupabaseService.Shared.ClaimSavedProfileSlotAsync(profile.Id);
        _profiles.Add(profile);
        PersistProfiles();
        SetActiveProfile(profile.Id);
        return profile;
    }

    /// <summary>
    /// Save after 400ms of inactivity — prevents excessive saves during typing.
    /// Uses DispatcherQueue for WinUI 3 thread marshalling.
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
                    var dq = DispatcherQueue.GetForCurrentThread();
                    if (dq != null)
                        dq.TryEnqueue(() => SaveProfile(p));
                    else
                        SaveProfile(p);
                }
            }, null, 400, Timeout.Infinite);
        }
    }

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
        AppPreferences.Shared.ClearProfileMirrors();
        var nextScopeId = LocalDataScope.ScopeIdFor(userId);
        if (!string.Equals(nextScopeId, LocalDataScope.SignedOutScope, StringComparison.Ordinal))
            MigrateLegacyProfilesIfNeeded(nextScopeId);

        if (_currentScopeId != nextScopeId) EditGeneration = Guid.NewGuid();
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
                        Directory.Delete(profilesDirectory, true);
                }
            }
            if (File.Exists(LocalDataScope.LegacyProfilesFilePath))
                File.Delete(LocalDataScope.LegacyProfilesFilePath);
            if (File.Exists(LocalDataScope.LegacyActiveProfilePath))
                File.Delete(LocalDataScope.LegacyActiveProfilePath);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to wipe profiles", ex);
        }
        finally
        {
            EditGeneration = Guid.NewGuid();
            _currentScopeId = LocalDataScope.SignedOutScope;
            LoadIntoMemory(_currentScopeId);
        }
    }

    private void PersistProfiles()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(CurrentProfilesFilePath)!);
            var json = JsonSerializer.SerializeToUtf8Bytes(
                _profiles.ToList(),
                new JsonSerializerOptions { WriteIndented = true });
            LocalDataProtection.WriteFile(
                CurrentProfilesFilePath,
                json,
                ProfileContext(_currentScopeId));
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
                var opened = LocalDataProtection.ReadFile(path, ProfileContext(scopeId));
                var profiles = JsonSerializer.Deserialize<List<UserProfileModel>>(opened.Data) ?? new();
                if (profiles.Count > 0 && opened.WasPlaintext)
                    LocalDataProtection.WriteFile(path, opened.Data, ProfileContext(scopeId));
                return profiles;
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
        var createdDefault = loaded.Count == 0;
        if (createdDefault) loaded.Add(UserProfileModel.CreateDefaultForScope(scopeId));

        Profiles = new ObservableCollection<UserProfileModel>(loaded);
        var activeProfile = loaded.First();
        var activeId = LoadActiveProfileIdForScope(scopeId);
        if (activeId.HasValue)
        {
            var found = loaded.FirstOrDefault(p => p.Id == activeId.Value);
            if (found != null) activeProfile = found;
        }
        ActiveProfile = activeProfile;
        if (createdDefault) PersistProfiles();
    }

    private static void MigrateLegacyProfilesIfNeeded(string scopeId)
    {
        try
        {
            var destinationProfilesPath = LocalDataScope.ScopedProfilesFilePathForScopeId(scopeId);
            if (File.Exists(destinationProfilesPath))
            {
                var opened = LocalDataProtection.ReadFile(
                    destinationProfilesPath,
                    ProfileContext(scopeId));
                var existing = JsonSerializer.Deserialize<List<UserProfileModel>>(opened.Data);
                if (existing is not { Count: > 0 })
                    throw new JsonException("Existing profiles are invalid.");
                if (opened.WasPlaintext)
                {
                    LocalDataProtection.WriteFile(
                        destinationProfilesPath,
                        opened.Data,
                        ProfileContext(scopeId));
                }
                if (File.Exists(LocalDataScope.LegacyProfilesFilePath))
                    File.Delete(LocalDataScope.LegacyProfilesFilePath);
            }
            else if (File.Exists(LocalDataScope.LegacyProfilesFilePath))
            {
                Directory.CreateDirectory(Path.GetDirectoryName(destinationProfilesPath)!);
                var plaintext = File.ReadAllBytes(LocalDataScope.LegacyProfilesFilePath);
                var profiles = JsonSerializer.Deserialize<List<UserProfileModel>>(plaintext);
                if (profiles is { Count: > 0 })
                {
                    LocalDataProtection.WriteFile(
                        destinationProfilesPath,
                        plaintext,
                        ProfileContext(scopeId));
                    _ = LocalDataProtection.ReadFile(
                        destinationProfilesPath,
                        ProfileContext(scopeId));
                    File.Delete(LocalDataScope.LegacyProfilesFilePath);
                }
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

    private static string ProfileContext(string scopeId) => $"profiles:{scopeId}";

    public event PropertyChangedEventHandler? PropertyChanged;
    private void SetField<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return;
        field = value;
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
    }
}

public class UserProfileModel
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string ProfileName { get; set; } = "Default Profile";
    public string Industry { get; set; } = "Tech";
    public string Role { get; set; } = "Software Engineer";
    public string ExperienceLevel { get; set; } = "Mid-Level";
    public string MeetingType { get; set; } = "Interview";
    public string Tone { get; set; } = "Balanced";
    public string ResponseLength { get; set; } = "Detailed";
    public bool UseBulletPoints { get; set; } = true;
    public bool SimpleLanguage { get; set; } = false;
    public string ExtraContext { get; set; } = "";
    public string ResumeText { get; set; } = "";
    public string CompanyName { get; set; } = "";
    public string JobDescription { get; set; } = "";
    public string JobPostURL { get; set; } = "";
    public string InterviewLanguage { get; set; } = "en";
    public MeetingContextData? MeetingContext { get; set; }
    [System.Text.Json.Serialization.JsonIgnore]
    public string EffectiveExtraContext => MeetingModePolicy.IsInterview(MeetingType) ? ExtraContext
        : string.Join("\n\n", new[] { MeetingContext?.PromptText ?? "", ExtraContext.Length > 300 ? ExtraContext[..300] : ExtraContext }.Where(s => s.Length > 0));

    /// <summary>
    /// The profile a scope starts with when it has none saved. Its ID is derived
    /// from the scope instead of random: the server counts saved profiles by the
    /// ID each request carries, and an unsaved default used to get a new random
    /// ID on every launch, so a one-profile plan was refused AI answers
    /// ("Saved profile limit reached") after the first restart.
    /// </summary>
    public static UserProfileModel CreateDefaultForScope(string scopeId)
    {
        var profile = CreateDefault();
        profile.Id = DefaultProfileId(scopeId);
        return profile;
    }

    /// <summary>A name-based (version 5 layout) GUID for the scope's default profile.</summary>
    public static Guid DefaultProfileId(string scopeId)
    {
        var bytes = System.Security.Cryptography.SHA256.HashData(
            System.Text.Encoding.UTF8.GetBytes($"meetingflow.default-profile:{scopeId}"));
        bytes[6] = (byte)((bytes[6] & 0x0F) | 0x50);
        bytes[8] = (byte)((bytes[8] & 0x3F) | 0x80);
        // Parse from hex so the textual form (what the proxy validates) keeps the
        // version and variant nibbles where RFC 9562 puts them.
        return Guid.ParseExact(Convert.ToHexString(bytes, 0, 16), "N");
    }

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
        InterviewLanguage = "en"
    };
}
