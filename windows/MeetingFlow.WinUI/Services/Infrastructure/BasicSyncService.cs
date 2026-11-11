using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.UI.Dispatching;

namespace MeetingFlow.WinUI.Services;

public sealed class BasicSyncRecord
{
    [JsonPropertyName("record_key")] public string Key { get; set; } = "";
    [JsonPropertyName("revision")] public long Revision { get; set; }
    [JsonPropertyName("payload")] public JsonObject Payload { get; set; } = new();
    [JsonPropertyName("deleted")] public bool Deleted { get; set; }
    [JsonIgnore] public JsonObject? LivePayload => Deleted ? null : Payload;
}

/// <summary>Account-scoped, optimistic sync. Local writes work while offline; conflicts require a choice.</summary>
public sealed class BasicSyncService : INotifyPropertyChanged
{
    public static readonly BasicSyncService Shared = new();
    public event PropertyChangedEventHandler? PropertyChanged;
    private string _status = "Available on Starter, Pro and Premium.";
    public string Status { get => _status; private set { _status = value; PropertyChanged?.Invoke(this, new(nameof(Status))); } }
    public bool IsPaid => !SubscriptionService.Shared.IsFreePlan;
    public bool HasConflicts => _conflicts.Count > 0;
    /// <summary>The profiles and preferences that differ on another device, by name (macOS <c>conflictNames</c>).</summary>
    public string ConflictNames => string.Join(", ", _conflicts.Values.Select(row =>
        row.Payload["profileName"] is JsonValue name && name.TryGetValue<string>(out var text) ? text
        : row.Key.StartsWith("profile:", StringComparison.Ordinal) ? "Deleted profile" : "Shared preference").Order());
    public bool IsSyncing => _busy;
    /// <summary>When a sync last completed in this app session. Survives closing Settings, so a fresh window knows a sync is already confirmed.</summary>
    public System.DateTime? LastSyncedAt { get; private set; }
    private Dictionary<string, BasicSyncRecord> _baseline = new();
    private Dictionary<string, BasicSyncRecord> _conflicts = new();
    private string? _userId;
    private Guid _generation;
    private DispatcherQueue? _dispatcher;
    private CancellationTokenSource? _debounce;
    private bool _applying, _observing, _busyState;
    private bool _busy
    {
        get => _busyState;
        set
        {
            if (_busyState == value) return;
            _busyState = value;
            PropertyChanged?.Invoke(this, new(nameof(IsSyncing)));
        }
    }
    private static readonly JsonSerializerOptions Camel = new() { PropertyNamingPolicy = JsonNamingPolicy.CamelCase, PropertyNameCaseInsensitive = true };

    public async Task StartAsync(string? userId, DispatcherQueue? dispatcher = null)
    {
        if (_userId is not null) SaveLocalSettings(_userId);
        _generation = Guid.NewGuid(); _debounce?.Cancel(); _userId = userId;
        _baseline = new(); _conflicts = new(); NotifyConflicts(); _lastSynced = null;
        PropertyChanged?.Invoke(this, new(nameof(IsPaid)));
        if (userId is null) { Status = "Sign in to sync."; return; }
        _dispatcher = dispatcher ?? DispatcherQueue.GetForCurrentThread();
        try {
            var path = StatePath(userId);
            if (File.Exists(path)) _baseline = JsonSerializer.Deserialize<Dictionary<string, BasicSyncRecord>>(LocalDataProtection.ReadFile(path, Context(userId)).Data) ?? new();
        } catch { Status = "Could not read sync state. Local profiles are safe."; return; }
        RestoreLocalSettings(userId);
        if (!_observing) {
            ProfileManager.Shared.PropertyChanged += (_, _) => Schedule(localChange: true);
            AppPreferences.Shared.PropertyChanged += (_, _) => Schedule(localChange: true);
            // A full account refresh also pulls remote edits; the balance
            // re-read after every answer only matters when it changes the plan.
            SubscriptionService.Shared.PropertyChanged += (_, e) => {
                if (e.PropertyName is "PlanId" or "Subscription") { PropertyChanged?.Invoke(this, new(nameof(IsPaid))); Schedule(); }
                else if (e.PropertyName is "CreditStatus") {
                    PropertyChanged?.Invoke(this, new(nameof(IsPaid)));
                    if (IsPaid != _wasPaid) { _wasPaid = IsPaid; Schedule(); }
                }
            };
            _wasPaid = IsPaid;
            _observing = true;
        }
        await SyncAsync();
    }
    /// <summary>
    /// <paramref name="localChange"/> triggers only matter when the synced data
    /// changed since the last sync; the others also pull remote edits.
    /// </summary>
    public void Schedule(bool localChange = false)
    {
        if (_applying || _userId is null) return;
        // A pending full sync must not be downgraded by a later local trigger.
        localChange = localChange && (_debounce is null || _debounce.IsCancellationRequested || _scheduledLocalOnly);
        _debounce?.Cancel(); _debounce = new();
        _scheduledLocalOnly = localChange;
        var token = _debounce.Token;
        _ = Task.Run(async () => {
            try { await Task.Delay(2000, token); if (!token.IsCancellationRequested) _dispatcher?.TryEnqueue(async () => {
                if (token.IsCancellationRequested) return;
                _debounce = null;
                if (_userId is not null) SaveLocalSettings(_userId);
                if (localChange && _lastSynced is { } synced && SameSnapshot(Snapshot(), synced)) return;
                await SyncAsync();
            }); }
            catch (OperationCanceledException) { }
        });
    }
    private bool _scheduledLocalOnly;
    private bool _wasPaid;
    /// <summary>The synced data as of the last completed sync.</summary>
    private Dictionary<string, JsonObject>? _lastSynced;
    private Dictionary<string, JsonObject> Snapshot()
    {
        var result = new Dictionary<string, JsonObject>();
        foreach (var profile in ProfileManager.Shared.Profiles) result[$"profile:{profile.Id:D}"] = ToWire(profile);
        var prefs = AppPreferences.Shared;
        result["setting:selectedModel"] = new() { ["value"] = prefs.SelectedModel };
        result["setting:onboardingMeetingAudioLanguage"] = new() { ["value"] = prefs.MeetingAudioLanguage };
        result["setting:highlightKeyLines"] = new() { ["value"] = prefs.HighlightKeyLines };
        result["setting:answerReadyChime"] = new() { ["value"] = prefs.AnswerReadyChime };
        return result;
    }
    internal static JsonObject ToWire(UserProfileModel profile)
    {
        var json = JsonSerializer.SerializeToNode(profile, Camel)!.AsObject();
        json["length"] = json["responseLength"]!.DeepClone(); json.Remove("responseLength");
        // Legacy default values are normalized without changing the local format.
        if (json["length"]?.GetValue<string>() == "Detailed") json["length"] = "Detailed & Thorough";
        if (json["meetingContext"] is null) json["meetingContext"] = new JsonObject { ["goal"] = "", ["agenda"] = "", ["reference"] = "", ["boundaries"] = "" };
        return json;
    }
    internal static UserProfileModel FromWire(JsonObject payload)
    {
        var json = payload.DeepClone().AsObject(); json["responseLength"] = json["length"]?.DeepClone(); json.Remove("length");
        return json.Deserialize<UserProfileModel>(Camel) ?? throw new InvalidDataException("Invalid synced profile");
    }
    private static bool Same(JsonObject? a, JsonObject? b) => JsonNode.DeepEquals(a, b);
    private static bool SameSnapshot(Dictionary<string, JsonObject> a, Dictionary<string, JsonObject> b) => a.Count == b.Count && a.All(pair => b.TryGetValue(pair.Key, out var v) && Same(pair.Value, v));
    public async Task SyncAsync()
    {
        var user = _userId; var generation = _generation;
        if (_busy || user is null || SupabaseService.Shared.CurrentUser?.Id != user) return;
        if (SubscriptionService.Shared.IsFreePlan) { Status = "Device sync requires an active paid plan."; return; }
        _busy = true; Status = "Syncing…";
        try {
            ProfileManager.Shared.FlushPendingSave();
            var original = Snapshot();
            var rows = (await SupabaseService.Shared.ReadBasicSyncAsync(user)).Where(r => r.Key != "setting:codingLanguage").ToList();
            if (generation != _generation || SupabaseService.Shared.CurrentUser?.Id != user) return;
            ProfileManager.Shared.FlushPendingSave();
            if (!SameSnapshot(original, Snapshot())) { Schedule(); return; }
            var local = new Dictionary<string, JsonObject>(original);
            var remote = rows.ToDictionary(r => r.Key);
            if (_baseline.Count == 0) {
                var profiles = ProfileManager.Shared.Profiles;
                if (rows.Any(r => r.Key.StartsWith("profile:") && !r.Deleted) && profiles.Count == 1 &&
                    Same(ToWire(profiles[0]), ToWire(UserProfileModel.CreateDefaultForScope(LocalDataScope.ScopeIdFor(user)))))
                    foreach (var key in local.Keys.Where(k => k.StartsWith("profile:")).ToList()) local.Remove(key);
                foreach (var row in rows.Where(r => !r.Deleted && (r.Key.StartsWith("setting:") || !local.ContainsKey(r.Key)))) local[row.Key] = row.Payload;
            }
            var keys = local.Keys.Union(_baseline.Keys).Union(remote.Keys).Order().ToList();
            _conflicts.Clear();
            foreach (var key in keys) {
                local.TryGetValue(key, out var l); _baseline.TryGetValue(key, out var b); remote.TryGetValue(key, out var r);
                if (r is not null && ((r.Deleted && b is null && l is not null) || (!Same(l, r.LivePayload) && !Same(l, b?.LivePayload) && !Same(r.LivePayload, b?.LivePayload)))) _conflicts[key] = r;
            }
            NotifyConflicts();
            if (HasConflicts) { Status = "Changes on another device need review. Choose which versions to keep."; return; }
            foreach (var key in keys) {
                local.TryGetValue(key, out var l); _baseline.TryGetValue(key, out var b); remote.TryGetValue(key, out var r);
                if (!Same(l, r?.LivePayload) && !Same(l, b?.LivePayload)) {
                    var saved = await SupabaseService.Shared.WriteBasicSyncAsync(user, key, r?.Revision ?? 0, l ?? new(), l is null);
                    if (generation != _generation || SupabaseService.Shared.CurrentUser?.Id != user) return;
                    remote[key] = saved; _baseline[key] = saved; Persist(user);
                }
            }
            ProfileManager.Shared.FlushPendingSave();
            if (!SameSnapshot(original, Snapshot())) { Schedule(); return; }
            Apply(remote); _baseline = remote; Persist(user); _lastSynced = Snapshot(); LastSyncedAt = System.DateTime.UtcNow; Status = "Synced across your devices.";
        } catch (Exception) {
            if (generation == _generation) Status = "Sync paused. Local changes are safe. Check your plan and connection, then retry sync.";
        } finally { _busy = false; if (generation != _generation && _userId is not null) Schedule(); }
    }
    public async Task ResolveConflictsAsync(bool useCloud)
    {
        if (_busy || _userId is null) return;
        try {
            if (useCloud) {
                var current = Snapshot();
                foreach (var (key, row) in _conflicts) { if (row.Deleted) current.Remove(key); else current[key] = row.Payload; }
                Apply(current.ToDictionary(pair => pair.Key, pair => new BasicSyncRecord { Key = pair.Key, Payload = pair.Value }));
            }
            foreach (var (key, row) in _conflicts) _baseline[key] = row;
            Persist(_userId); _conflicts.Clear(); NotifyConflicts(); await SyncAsync();
        } catch { Status = "Could not resolve sync. Local data is safe. Retry."; }
    }
    private void Apply(Dictionary<string, BasicSyncRecord> records)
    {
        var profiles = records.Values.Where(r => r.Key.StartsWith("profile:") && !r.Deleted).Select(r => FromWire(r.Payload)).OrderBy(p => p.Id).ToList();
        _applying = true;
        try {
            ProfileManager.Shared.ApplySyncedProfiles(profiles);
            var prefs = AppPreferences.Shared;
            foreach (var row in records.Values.Where(r => !r.Deleted && r.Key.StartsWith("setting:"))) {
                var v = row.Payload["value"]!;
                switch (row.Key) {
                    case "setting:selectedModel": prefs.SelectedModel = v.GetValue<string>(); break;
                    case "setting:onboardingMeetingAudioLanguage": prefs.MeetingAudioLanguage = v.GetValue<string>(); break;
                    case "setting:highlightKeyLines": prefs.HighlightKeyLines = v.GetValue<bool>(); break;
                    case "setting:answerReadyChime": prefs.AnswerReadyChime = v.GetValue<bool>(); break;
                }
            }
        } finally { _applying = false; }
    }
    private void SaveLocalSettings(string user)
    {
        try {
            Directory.CreateDirectory(LocalDataScope.ScopedDirectory(user));
            var settings = Snapshot().Where(pair => pair.Key.StartsWith("setting:")).ToDictionary(pair => pair.Key, pair => pair.Value);
            LocalDataProtection.WriteFile(Path.Combine(LocalDataScope.ScopedDirectory(user), "sync-local-settings.json"), JsonSerializer.SerializeToUtf8Bytes(settings), $"sync-settings:{user}");
        } catch { Status = "Could not save account preferences. Retry sync."; }
    }
    private void RestoreLocalSettings(string user)
    {
        try {
            var path = Path.Combine(LocalDataScope.ScopedDirectory(user), "sync-local-settings.json");
            if (!File.Exists(path)) {
                var prefs = AppPreferences.Shared;
                if (prefs.SyncSettingsAccount is not null && prefs.SyncSettingsAccount != user) {
                    _applying = true;
                    try { prefs.SelectedModel = AppConfig.PrimaryGeminiModel; prefs.MeetingAudioLanguage = "English"; prefs.HighlightKeyLines = true; prefs.AnswerReadyChime = false; }
                    finally { _applying = false; }
                }
                prefs.SyncSettingsAccount = user;
                return;
            }
            var settings = JsonSerializer.Deserialize<Dictionary<string, JsonObject>>(LocalDataProtection.ReadFile(path, $"sync-settings:{user}").Data);
            if (settings is not null) Apply(settings.ToDictionary(pair => pair.Key, pair => new BasicSyncRecord { Key = pair.Key, Payload = pair.Value }));
            AppPreferences.Shared.SyncSettingsAccount = user;
        } catch { Status = "Could not load account preferences. Retry sync."; }
    }
    private void NotifyConflicts()
    {
        PropertyChanged?.Invoke(this, new(nameof(HasConflicts)));
        PropertyChanged?.Invoke(this, new(nameof(ConflictNames)));
    }
    private static string StatePath(string user) => Path.Combine(LocalDataScope.ScopedDirectory(user), "basic-sync-state.json");
    private static string Context(string user) => $"basic-sync:{user}";
    private void Persist(string user) { Directory.CreateDirectory(LocalDataScope.ScopedDirectory(user)); LocalDataProtection.WriteFile(StatePath(user), JsonSerializer.SerializeToUtf8Bytes(_baseline), Context(user)); }
}
