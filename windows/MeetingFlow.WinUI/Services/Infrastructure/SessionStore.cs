using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text.Json;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Persists interview sessions to disk for history/replay.
/// Port of SessionStore.swift (macOS).
/// </summary>
public sealed class SessionStore
{
    public static readonly SessionStore Shared = new();
    private readonly object _lock = new();
    private readonly Dictionary<Guid, MeetingSession> _failedSaves = new();
    public event Action? Changed;
    public bool HasFailedSaves { get { lock (_lock) return _failedSaves.Count > 0; } }
    private void NotifyChanged() => Changed?.Invoke();
    public void RetryFailedSaves()
    {
        lock (_lock) foreach (var session in _failedSaves.Values.ToArray()) Save(session);
    }
    private string _currentScopeId = LocalDataScope.SignedOutScope;

    private SessionStore() { }

    private string SessionsDirectory =>
        LocalDataScope.ScopedSessionsDirectoryForScopeId(_currentScopeId);

    public void Save(MeetingSession session)
    {
        lock (_lock)
        {
            try
            {
                Directory.CreateDirectory(SessionsDirectory);
                var filename = $"session_{session.Id:N}.json";
                var path = Path.Combine(SessionsDirectory, filename);
                var json = JsonSerializer.SerializeToUtf8Bytes(
                    session,
                    new JsonSerializerOptions { WriteIndented = true });
                LocalDataProtection.WriteFile(path, json, SessionContext(_currentScopeId, path));
                _failedSaves.Remove(session.Id);
                AppLogger.Core.Info($"Session saved: {session.Id}");
            }
            catch (Exception ex)
            {
                _failedSaves[session.Id] = session;
                AppLogger.Core.Error("Failed to save session", ex);
                EventBus.Shared.PublishWarning(new WarningEvent("Storage", "Couldn’t save meeting history. " + ErrorPresentation.Message(ex, "Check storage space and folder permissions, then retry saving.")));
            }
        }
        NotifyChanged();
    }

    public List<MeetingSession> LoadAll()
    {
        var sessions = new List<MeetingSession>();
        lock (_lock)
        {
            try
            {
                if (!Directory.Exists(SessionsDirectory))
                    return sessions;

                var files = Directory.GetFiles(SessionsDirectory, "session_*.json");
                foreach (var file in files)
                {
                    try
                    {
                        var opened = LocalDataProtection.ReadFile(
                            file,
                            SessionContext(_currentScopeId, file));
                        var session = JsonSerializer.Deserialize<MeetingSession>(opened.Data);
                        if (session != null)
                        {
                            sessions.Add(session);
                            if (opened.WasPlaintext)
                            {
                                LocalDataProtection.WriteFile(
                                    file,
                                    opened.Data,
                                    SessionContext(_currentScopeId, file));
                            }
                        }
                    }
                    catch { /* skip corrupted files */ }
                }
            }
            catch (Exception ex)
            {
                AppLogger.Core.Error("Failed to load sessions", ex);
            }
        }

        return sessions.OrderByDescending(s => s.StartedAt).ToList();
    }

    public MeetingSession? Load(Guid id)
    {
        lock (_lock)
        {
            try
            {
                var path = Path.Combine(SessionsDirectory, $"session_{id:N}.json");
                if (!File.Exists(path)) return null;
                var opened = LocalDataProtection.ReadFile(
                    path,
                    SessionContext(_currentScopeId, path));
                var session = JsonSerializer.Deserialize<MeetingSession>(opened.Data);
                if (session is not null && opened.WasPlaintext)
                    LocalDataProtection.WriteFile(path, opened.Data, SessionContext(_currentScopeId, path));
                return session;
            }
            catch (Exception ex)
            {
                AppLogger.Core.Error($"Failed to load session {id}", ex);
                return null;
            }
        }
    }

    public void UpdateRecap(Guid id, MeetingFlow.WinUI.Models.MeetingRecap recap)
    {
        // Keep the existence check and write under the same account-scoped lock.
        // A late AI result must never recreate a deleted session.
        lock (_lock)
        {
            if (Load(id) is not { } session) return;
            session.Report ??= new MeetingReport();
            session.Report.Recap = recap;
            Save(session);
        }
    }

    public bool NameSpeaker(Guid sessionId, Guid turnId, string name, bool allVoice) {
        lock (_lock) {
            if (Load(sessionId) is not { } session) return false;
            var selected = session.Turns.FirstOrDefault(t => t.Id == turnId);
            if (selected is null || selected.Speaker == "ai") return false;
            name = name.Trim(); if (name.Length > 80) name = name[..80];
            foreach (var turn in session.Turns.Where(t => t.Id == turnId || (allVoice && selected.SpeakerIdentityId != null && t.SpeakerIdentityId == selected.SpeakerIdentityId))) {
                turn.SpeakerName = name.Length == 0 ? null : name;
                turn.SpeakerNameAppliesToVoice = allVoice;
            }
            Save(session); return true;
        }
    }

    public void Delete(Guid id)
    {
        lock (_lock)
        {
            _failedSaves.Remove(id);
            try
            {
                var path = Path.Combine(SessionsDirectory, $"session_{id:N}.json");
                if (File.Exists(path))
                {
                    File.Delete(path);
                    AppLogger.Core.Info($"Session deleted: {id}");
                }
            }
            catch (Exception ex)
            {
                AppLogger.Core.Error($"Failed to delete session {id}", ex);
            }
        }
        NotifyChanged();
    }

    // ── Recently Deleted (macOS SessionStore.moveToRecentlyDeleted parity) ──
    //
    // A deleted meeting moves to sessions/deleted/ for RecentlyDeletedDays, sealed as
    // before, so a slip of the Delete key is never permanent. The file's write time is
    // when it was deleted. LoadAll and Load only read the top folder, so a deleted
    // meeting can be neither opened nor edited until it is restored.

    public const int RecentlyDeletedDays = 30;

    private string DeletedDirectory => Path.Combine(SessionsDirectory, "deleted");

    public void MoveToRecentlyDeleted(Guid id)
    {
        lock (_lock)
        {
            _failedSaves.Remove(id);
            if (Load(id) is not { } session) return;
            try
            {
                Directory.CreateDirectory(DeletedDirectory);
                var target = Path.Combine(DeletedDirectory, $"session_{id:N}.json");
                LocalDataProtection.WriteFile(target, JsonSerializer.SerializeToUtf8Bytes(session), SessionContext(_currentScopeId, target));
                File.Delete(Path.Combine(SessionsDirectory, $"session_{id:N}.json"));
                AppLogger.Core.Info($"Session moved to Recently Deleted: {id}");
            }
            catch (Exception ex)
            {
                AppLogger.Core.Error($"Failed to move session {id} to Recently Deleted", ex);
            }
        }
        NotifyChanged();
    }

    /// <summary>Deleted meetings, newest deletion first. Expired ones are erased on the way.</summary>
    public List<DeletedMeeting> LoadRecentlyDeleted()
    {
        var result = new List<DeletedMeeting>();
        lock (_lock)
        {
            if (!Directory.Exists(DeletedDirectory)) return result;
            foreach (var file in Directory.GetFiles(DeletedDirectory, "session_*.json"))
            {
                try
                {
                    var deletedAt = File.GetLastWriteTimeUtc(file);
                    if (DeletedMeeting.IsExpired(deletedAt, DateTime.UtcNow)) { File.Delete(file); continue; }
                    var opened = LocalDataProtection.ReadFile(file, SessionContext(_currentScopeId, file));
                    if (JsonSerializer.Deserialize<MeetingSession>(opened.Data) is { } session)
                        result.Add(new DeletedMeeting(session, deletedAt));
                }
                catch { /* skip corrupted files */ }
            }
        }
        return result.OrderByDescending(entry => entry.DeletedAtUtc).ToList();
    }

    public bool RestoreDeleted(Guid id)
    {
        lock (_lock)
        {
            var path = Path.Combine(DeletedDirectory, $"session_{id:N}.json");
            try
            {
                if (!File.Exists(path)) return false;
                var opened = LocalDataProtection.ReadFile(path, SessionContext(_currentScopeId, path));
                if (JsonSerializer.Deserialize<MeetingSession>(opened.Data) is not { } session) return false;
                Save(session);
                if (_failedSaves.ContainsKey(id)) return false;
                File.Delete(path);
                return true;
            }
            catch (Exception ex)
            {
                AppLogger.Core.Error($"Failed to restore session {id}", ex);
                return false;
            }
        }
    }

    /// <summary>Erase one deleted meeting now.</summary>
    public void EraseDeleted(Guid id)
    {
        lock (_lock)
        {
            try { File.Delete(Path.Combine(DeletedDirectory, $"session_{id:N}.json")); }
            catch (Exception ex) { AppLogger.Core.Error($"Failed to erase session {id}", ex); }
        }
        NotifyChanged();
    }

    public void EmptyRecentlyDeleted()
    {
        lock (_lock)
        {
            try { if (Directory.Exists(DeletedDirectory)) Directory.Delete(DeletedDirectory, true); }
            catch (Exception ex) { AppLogger.Core.Error("Failed to empty Recently Deleted", ex); }
        }
        NotifyChanged();
    }

    public void DeleteAll()
    {
        lock (_lock)
        {
            _failedSaves.Clear();
            try
            {
                if (Directory.Exists(SessionsDirectory))
                    Directory.Delete(SessionsDirectory, true);
                AppLogger.Core.Info("All sessions deleted");
            }
            catch (Exception ex)
            {
                AppLogger.Core.Error("Failed to delete all sessions", ex);
            }
        }
        NotifyChanged();
    }

    public void ReloadForUser(string? userId)
    {
        var nextScopeId = LocalDataScope.ScopeIdFor(userId);
        lock (_lock)
        {
            if (string.Equals(_currentScopeId, nextScopeId, StringComparison.Ordinal))
                return;

            if (!string.Equals(nextScopeId, LocalDataScope.SignedOutScope, StringComparison.Ordinal))
                MigrateLegacySessionsIfNeeded(nextScopeId);

            ProtectScopeSessions(nextScopeId);

            _failedSaves.Clear();
            _currentScopeId = nextScopeId;
        }
        AppLogger.Core.Info($"Session store scope switched to {_currentScopeId}");
        NotifyChanged();
    }

    public void WipeAllData()
    {
        lock (_lock) _failedSaves.Clear();
        lock (_lock)
        {
            try
            {
                if (Directory.Exists(LocalDataScope.AccountsDirectory))
                {
                    foreach (var scopeDirectory in Directory.GetDirectories(LocalDataScope.AccountsDirectory))
                    {
                        var sessionsPath = Path.Combine(scopeDirectory, "sessions");
                        if (Directory.Exists(sessionsPath))
                            Directory.Delete(sessionsPath, true);
                    }
                }

                if (Directory.Exists(LocalDataScope.LegacySessionsDirectory))
                    Directory.Delete(LocalDataScope.LegacySessionsDirectory, true);
            }
            catch (Exception ex)
            {
                AppLogger.Core.Error("Failed to wipe session history", ex);
            }
            finally
            {
                ReloadForUser(null);
            }
        }
    }

    private static void MigrateLegacySessionsIfNeeded(string scopeId)
    {
        try
        {
            if (!Directory.Exists(LocalDataScope.LegacySessionsDirectory))
                return;

            var destination = LocalDataScope.ScopedSessionsDirectoryForScopeId(scopeId);
            Directory.CreateDirectory(destination);
            var migratedAll = true;
            foreach (var sourcePath in Directory.GetFiles(LocalDataScope.LegacySessionsDirectory, "session_*.json"))
            {
                var destinationPath = Path.Combine(destination, Path.GetFileName(sourcePath));
                try
                {
                    if (!File.Exists(destinationPath))
                    {
                        var plaintext = File.ReadAllBytes(sourcePath);
                        if (JsonSerializer.Deserialize<MeetingSession>(plaintext) is null)
                            throw new JsonException("Legacy session is invalid.");
                        LocalDataProtection.WriteFile(
                            destinationPath,
                            plaintext,
                            SessionContext(scopeId, destinationPath));
                    }

                    var verified = LocalDataProtection.ReadFile(
                        destinationPath,
                        SessionContext(scopeId, destinationPath));
                    if (JsonSerializer.Deserialize<MeetingSession>(verified.Data) is null)
                        throw new JsonException("Protected session verification failed.");
                    if (verified.WasPlaintext)
                    {
                        LocalDataProtection.WriteFile(
                            destinationPath,
                            verified.Data,
                            SessionContext(scopeId, destinationPath));
                        verified = LocalDataProtection.ReadFile(
                            destinationPath,
                            SessionContext(scopeId, destinationPath));
                        if (verified.WasPlaintext)
                            throw new CryptographicException("Session remained plaintext after migration.");
                    }
                }
                catch
                {
                    migratedAll = false;
                }
            }
            if (migratedAll)
                Directory.Delete(LocalDataScope.LegacySessionsDirectory, recursive: true);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to migrate legacy sessions", ex);
        }
    }

    private static void ProtectScopeSessions(string scopeId)
    {
        var directory = LocalDataScope.ScopedSessionsDirectoryForScopeId(scopeId);
        if (!Directory.Exists(directory)) return;

        foreach (var path in Directory.EnumerateFiles(directory, "session_*.json"))
        {
            try
            {
                var opened = LocalDataProtection.ReadFile(path, SessionContext(scopeId, path));
                if (!opened.WasPlaintext) continue;
                if (JsonSerializer.Deserialize<MeetingSession>(opened.Data) is null) continue;
                LocalDataProtection.WriteFile(path, opened.Data, SessionContext(scopeId, path));
            }
            catch (Exception ex)
            {
                AppLogger.Core.Error("Failed to protect a legacy session", ex);
            }
        }
    }

    private static string SessionContext(string scopeId, string path) =>
        $"session:{scopeId}:{Path.GetFileName(path).ToLowerInvariant()}";
}

/// <summary>A meeting in Recently Deleted and when it was deleted.</summary>
public sealed record DeletedMeeting(MeetingSession Session, DateTime DeletedAtUtc)
{
    public static bool IsExpired(DateTime deletedAtUtc, DateTime nowUtc) =>
        (nowUtc - deletedAtUtc).TotalDays >= SessionStore.RecentlyDeletedDays;

    /// <summary>Whole days left before it is erased; 0 on its last day.</summary>
    public int DaysLeft(DateTime nowUtc) =>
        Math.Max(0, (int)(SessionStore.RecentlyDeletedDays - (nowUtc - DeletedAtUtc).TotalDays));
}

public class MeetingSession
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public DateTime StartedAt { get; set; } = DateTime.UtcNow;
    public DateTime? EndedAt { get; set; }
    public string ProfileName { get; set; } = "";
    /// <summary>Who the meeting was with (the interview's target, or the other party), so an untitled meeting still says so. Null for older sessions.</summary>
    public string? Company { get; set; }
    public string Role { get; set; } = "";
    public string Industry { get; set; } = "";
    public List<ConversationTurn> Turns { get; set; } = new();
    public int TotalResponses { get; set; }

    // Persisted report snapshot (built at end of session)
    public MeetingReport? Report { get; set; }

    public double DurationMinutes => EndedAt.HasValue
        ? (EndedAt.Value - StartedAt).TotalMinutes
        : (DateTime.UtcNow - StartedAt).TotalMinutes;
}

/// <summary>Lightweight report snapshot persisted alongside a MeetingSession.</summary>
public class MeetingReport
{
    public string? MeetingType { get; set; }
    public string AnswerLanguage { get; set; } = "en";
    public MeetingFlow.WinUI.Models.MeetingRecap? Recap { get; set; }
    public List<MeetingFlow.WinUI.Models.ReportCapture> Captures { get; set; } = new();
    public double DurationSeconds { get; set; }
    public int InterviewerQuestions { get; set; }
    public int CandidateResponses { get; set; }
    public int AiResponsesGenerated { get; set; }
    public int AvgCandidateWordCount { get; set; }
    public int TotalInputTokens { get; set; }
    public int TotalOutputTokens { get; set; }
    public double EstimatedCost { get; set; }
    public int AvgResponseLatencyMs { get; set; }
    public float AvgConfidence { get; set; }
    public Dictionary<string, int> CategoryBreakdown { get; set; } = new();
    public string? AiInsights { get; set; }
}
