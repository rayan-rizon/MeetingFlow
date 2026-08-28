using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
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
                var json = JsonSerializer.Serialize(session, new JsonSerializerOptions { WriteIndented = true });
                File.WriteAllText(path, json);
                AppLogger.Core.Info($"Session saved: {session.Id}");
            }
            catch (Exception ex)
            {
                AppLogger.Core.Error("Failed to save session", ex);
            }
        }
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
                        var json = File.ReadAllText(file);
                        var session = JsonSerializer.Deserialize<MeetingSession>(json);
                        if (session != null) sessions.Add(session);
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
                var json = File.ReadAllText(path);
                return JsonSerializer.Deserialize<MeetingSession>(json);
            }
            catch (Exception ex)
            {
                AppLogger.Core.Error($"Failed to load session {id}", ex);
                return null;
            }
        }
    }

    public void Delete(Guid id)
    {
        lock (_lock)
        {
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
    }

    public void DeleteAll()
    {
        lock (_lock)
        {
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

            _currentScopeId = nextScopeId;
        }
        AppLogger.Core.Info($"Session store scope switched to {_currentScopeId}");
    }

    public void WipeAllData()
    {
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
            if (Directory.Exists(destination) &&
                Directory.EnumerateFiles(destination, "session_*.json", SearchOption.TopDirectoryOnly).Any())
                return;

            Directory.CreateDirectory(destination);
            foreach (var sourcePath in Directory.GetFiles(LocalDataScope.LegacySessionsDirectory, "session_*.json"))
            {
                var destinationPath = Path.Combine(destination, Path.GetFileName(sourcePath));
                if (!File.Exists(destinationPath))
                    File.Copy(sourcePath, destinationPath, overwrite: false);
            }
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to migrate legacy sessions", ex);
        }
    }
}

public class MeetingSession
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public DateTime StartedAt { get; set; } = DateTime.UtcNow;
    public DateTime? EndedAt { get; set; }
    public string ProfileName { get; set; } = "";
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
