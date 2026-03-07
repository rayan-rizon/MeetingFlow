using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Persists interview sessions to disk for history/replay.
/// Port of SessionStore.swift (macOS).
/// </summary>
public sealed class SessionStore
{
    public static readonly SessionStore Shared = new();
    private readonly object _lock = new();

    private SessionStore() { }

    // ── Save ──────────────────────────────────────────────────

    /// <summary>Save a completed session.</summary>
    public void Save(MeetingSession session)
    {
        try
        {
            Directory.CreateDirectory(AppConfig.SessionsDirectory);
            var filename = $"session_{session.Id:N}.json";
            var path = Path.Combine(AppConfig.SessionsDirectory, filename);
            var json = JsonSerializer.Serialize(session, new JsonSerializerOptions
            {
                WriteIndented = true
            });
            File.WriteAllText(path, json);
            AppLogger.Core.Info($"Session saved: {session.Id}");
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to save session", ex);
        }
    }

    // ── Load ──────────────────────────────────────────────────

    /// <summary>Load all sessions, sorted by date descending.</summary>
    public List<MeetingSession> LoadAll()
    {
        var sessions = new List<MeetingSession>();
        try
        {
            if (!Directory.Exists(AppConfig.SessionsDirectory))
                return sessions;

            var files = Directory.GetFiles(AppConfig.SessionsDirectory, "session_*.json");
            foreach (var file in files)
            {
                try
                {
                    var json = File.ReadAllText(file);
                    var session = JsonSerializer.Deserialize<MeetingSession>(json);
                    if (session != null)
                        sessions.Add(session);
                }
                catch { /* skip corrupted files */ }
            }
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to load sessions", ex);
        }

        return sessions.OrderByDescending(s => s.StartedAt).ToList();
    }

    /// <summary>Load a specific session.</summary>
    public MeetingSession? Load(Guid id)
    {
        try
        {
            var path = Path.Combine(AppConfig.SessionsDirectory, $"session_{id:N}.json");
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

    // ── Delete ─────────────────────────────────────────────────

    public void Delete(Guid id)
    {
        try
        {
            var path = Path.Combine(AppConfig.SessionsDirectory, $"session_{id:N}.json");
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

    /// <summary>Delete all sessions.</summary>
    public void DeleteAll()
    {
        try
        {
            if (Directory.Exists(AppConfig.SessionsDirectory))
                Directory.Delete(AppConfig.SessionsDirectory, true);
            AppLogger.Core.Info("All sessions deleted");
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to delete all sessions", ex);
        }
    }
}

/// <summary>
/// An interview session record.
/// </summary>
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
    public double DurationMinutes => EndedAt.HasValue
        ? (EndedAt.Value - StartedAt).TotalMinutes
        : (DateTime.UtcNow - StartedAt).TotalMinutes;
}

/// <summary>A single turn in the conversation.</summary>
public class ConversationTurn
{
    public DateTime Timestamp { get; set; } = DateTime.UtcNow;
    public string Speaker { get; set; } = "candidate";
    public string Text { get; set; } = "";
    public string? AiResponse { get; set; }
    public string? Category { get; set; }
}
