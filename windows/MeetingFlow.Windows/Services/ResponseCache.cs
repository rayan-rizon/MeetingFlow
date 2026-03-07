using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// In-memory + disk response cache.
/// Port of ResponseCache.swift (macOS).
///
/// Caches AI responses keyed by question text to avoid redundant Gemini calls.
/// - In-memory LRU with configurable max items
/// - Disk persistence for session-to-session cache
/// - TTL-based expiry
/// </summary>
public sealed class ResponseCache
{
    public static readonly ResponseCache Shared = new();

    private readonly ConcurrentDictionary<string, CacheEntry> _cache = new();
    private readonly object _cleanupLock = new();

    private ResponseCache()
    {
        LoadFromDisk();
    }

    // ── Lookup ─────────────────────────────────────────────────

    /// <summary>
    /// Try to get a cached response for a question.
    /// Returns null if not found or expired.
    /// </summary>
    public CachedResponse? Get(string question)
    {
        var key = ComputeKey(question);
        if (!_cache.TryGetValue(key, out var entry)) return null;

        // Check expiry
        if ((DateTime.UtcNow - entry.CreatedAt).TotalSeconds > AppConfig.CacheExpirySeconds)
        {
            _cache.TryRemove(key, out _);
            return null;
        }

        entry.LastAccessedAt = DateTime.UtcNow;
        entry.AccessCount++;
        return entry.Response;
    }

    // ── Store ──────────────────────────────────────────────────

    /// <summary>Cache a response for future lookups.</summary>
    public void Put(string question, CachedResponse response)
    {
        var key = ComputeKey(question);
        var entry = new CacheEntry
        {
            Key = key,
            Question = question,
            Response = response,
            CreatedAt = DateTime.UtcNow,
            LastAccessedAt = DateTime.UtcNow,
            AccessCount = 1
        };

        _cache[key] = entry;

        // Evict if over limit
        if (_cache.Count > AppConfig.CacheMaxItems)
            EvictOldest();

        // Persist asynchronously
        _ = System.Threading.Tasks.Task.Run(SaveToDisk);
    }

    // ── Management ────────────────────────────────────────────

    /// <summary>Clear all cached responses.</summary>
    public void Clear()
    {
        _cache.Clear();
        try
        {
            var path = CacheFilePath;
            if (File.Exists(path)) File.Delete(path);
        }
        catch { }
        AppLogger.Core.Info("Response cache cleared");
    }

    /// <summary>Number of cached entries.</summary>
    public int Count => _cache.Count;

    /// <summary>Approximate size in bytes.</summary>
    public long EstimatedSizeBytes =>
        _cache.Values.Sum(e => (long)(e.Question.Length + e.Response.Text.Length) * 2);

    // ── Private ───────────────────────────────────────────────

    private static string ComputeKey(string question)
    {
        // Normalize: lowercase, trim, collapse whitespace
        var normalized = question.Trim().ToLowerInvariant();
        normalized = System.Text.RegularExpressions.Regex.Replace(normalized, @"\s+", " ");
        var hash = SHA256.HashData(Encoding.UTF8.GetBytes(normalized));
        return Convert.ToHexString(hash)[..16]; // First 16 hex chars
    }

    private void EvictOldest()
    {
        lock (_cleanupLock)
        {
            var toRemove = _cache.Values
                .OrderBy(e => e.LastAccessedAt)
                .Take(_cache.Count - AppConfig.CacheMaxItems + 10) // Remove 10 extra
                .Select(e => e.Key)
                .ToList();

            foreach (var key in toRemove)
                _cache.TryRemove(key, out _);
        }
    }

    private static string CacheFilePath =>
        Path.Combine(AppConfig.CacheDirectory, "responses.json");

    private void SaveToDisk()
    {
        try
        {
            Directory.CreateDirectory(AppConfig.CacheDirectory);
            var entries = _cache.Values.ToList();
            var json = JsonSerializer.Serialize(entries, new JsonSerializerOptions
            {
                WriteIndented = false
            });
            File.WriteAllText(CacheFilePath, json);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to save response cache", ex);
        }
    }

    private void LoadFromDisk()
    {
        try
        {
            if (!File.Exists(CacheFilePath)) return;

            var json = File.ReadAllText(CacheFilePath);
            var entries = JsonSerializer.Deserialize<List<CacheEntry>>(json);
            if (entries == null) return;

            var now = DateTime.UtcNow;
            foreach (var entry in entries)
            {
                // Skip expired entries
                if ((now - entry.CreatedAt).TotalSeconds > AppConfig.CacheExpirySeconds)
                    continue;
                _cache[entry.Key] = entry;
            }

            AppLogger.Core.Info($"Loaded {_cache.Count} cached responses from disk");
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to load response cache", ex);
        }
    }
}

/// <summary>A cached response with metadata.</summary>
public class CachedResponse
{
    public string Text { get; set; } = "";
    public string Category { get; set; } = "General";
    public double LatencyMs { get; set; }
    public int EstimatedTokens { get; set; }
    public List<string> AlternativeTexts { get; set; } = new();
    public DateTime GeneratedAt { get; set; } = DateTime.UtcNow;
}

/// <summary>Internal cache entry.</summary>
public class CacheEntry
{
    public string Key { get; set; } = "";
    public string Question { get; set; } = "";
    public CachedResponse Response { get; set; } = new();
    public DateTime CreatedAt { get; set; } = DateTime.UtcNow;
    public DateTime LastAccessedAt { get; set; } = DateTime.UtcNow;
    public int AccessCount { get; set; }
}
