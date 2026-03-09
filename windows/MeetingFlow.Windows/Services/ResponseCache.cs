using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// In-memory cache with incremental per-entry disk persistence.
/// Avoids rewriting the full cache on every insert.
/// </summary>
public sealed class ResponseCache
{
    public static readonly ResponseCache Shared = new();

    private readonly ConcurrentDictionary<string, CacheEntry> _cache = new();
    private readonly object _cleanupLock = new();
    private string _currentScopeId = LocalDataScope.SignedOutScope;

    private ResponseCache()
    {
        LoadFromDisk();
    }

    public CachedResponse? Get(string question, string? scopeKey = null)
    {
        var key = ComputeKey(question, scopeKey);
        if (!_cache.TryGetValue(key, out var entry))
        {
            return null;
        }

        if ((DateTime.UtcNow - entry.CreatedAt).TotalSeconds > AppConfig.CacheExpirySeconds)
        {
            RemoveEntry(key);
            return null;
        }

        entry.LastAccessedAt = DateTime.UtcNow;
        entry.AccessCount++;
        _ = System.Threading.Tasks.Task.Run(() => PersistEntry(entry));
        return entry.Response;
    }

    public void Put(string question, CachedResponse response, string? scopeKey = null)
    {
        var key = ComputeKey(question, scopeKey);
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

        if (_cache.Count > AppConfig.CacheMaxItems)
        {
            EvictOldest();
        }

        _ = System.Threading.Tasks.Task.Run(() => PersistEntry(entry));
    }

    public void Clear()
    {
        _cache.Clear();
        try
        {
            if (Directory.Exists(CacheEntriesDirectory))
            {
                Directory.Delete(CacheEntriesDirectory, true);
            }

            if (File.Exists(LegacyCacheFilePath))
            {
                File.Delete(LegacyCacheFilePath);
            }
        }
        catch
        {
        }

        AppLogger.Core.Info("Response cache cleared");
    }

    public int Count => _cache.Count;

    public long EstimatedSizeBytes =>
        _cache.Values.Sum(e => (long)(e.Question.Length + e.Response.Text.Length) * 2);

    public void SwitchScope(string? userId)
    {
        var nextScopeId = LocalDataScope.ScopeIdFor(userId);

        lock (_cleanupLock)
        {
            if (string.Equals(_currentScopeId, nextScopeId, StringComparison.Ordinal))
            {
                return;
            }

            _currentScopeId = nextScopeId;
            _cache.Clear();
            LoadFromDisk();
        }

        AppLogger.Core.Info($"Response cache scope switched to {_currentScopeId}");
    }

    public void WipeAllData()
    {
        _cache.Clear();

        try
        {
            if (Directory.Exists(LocalDataScope.AccountsDirectory))
            {
                foreach (var scopeDirectory in Directory.GetDirectories(LocalDataScope.AccountsDirectory))
                {
                    var cacheDirectory = Path.Combine(scopeDirectory, "cache");
                    if (Directory.Exists(cacheDirectory))
                    {
                        Directory.Delete(cacheDirectory, true);
                    }
                }
            }

            if (File.Exists(LocalDataScope.LegacyCacheFilePath))
            {
                File.Delete(LocalDataScope.LegacyCacheFilePath);
            }
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to wipe response cache", ex);
        }
        finally
        {
            SwitchScope(null);
        }
    }

    private static string ComputeKey(string question, string? scopeKey = null)
    {
        var normalizedQuestion = Regex.Replace((question ?? string.Empty).Trim().ToLowerInvariant(), @"\s+", " ");
        var normalizedScope = Regex.Replace((scopeKey ?? string.Empty).Trim().ToLowerInvariant(), @"\s+", " ");
        var source = string.IsNullOrWhiteSpace(normalizedScope)
            ? normalizedQuestion
            : normalizedScope + "\n" + normalizedQuestion;
        var hash = SHA256.HashData(Encoding.UTF8.GetBytes(source));
        return Convert.ToHexString(hash)[..16];
    }

    private void EvictOldest()
    {
        lock (_cleanupLock)
        {
            var overflow = _cache.Count - AppConfig.CacheMaxItems;
            if (overflow < 0)
            {
                return;
            }

            var toRemove = _cache.Values
                .OrderBy(entry => entry.LastAccessedAt)
                .Take(overflow + 10)
                .Select(entry => entry.Key)
                .ToList();

            foreach (var key in toRemove)
            {
                RemoveEntry(key);
            }
        }
    }

    private void RemoveEntry(string key)
    {
        _cache.TryRemove(key, out _);

        try
        {
            var path = CacheEntryPath(key);
            if (File.Exists(path))
            {
                File.Delete(path);
            }
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error($"Failed to remove cached response {key}", ex);
        }
    }

    private string LegacyCacheFilePath =>
        LocalDataScope.ScopedCacheFilePathForScopeId(_currentScopeId);

    private string CacheEntriesDirectory =>
        Path.Combine(Path.GetDirectoryName(LegacyCacheFilePath)!, "entries");

    private string CacheEntryPath(string key) =>
        Path.Combine(CacheEntriesDirectory, $"{key}.json");

    private void PersistEntry(CacheEntry entry)
    {
        try
        {
            Directory.CreateDirectory(CacheEntriesDirectory);
            var json = JsonSerializer.Serialize(entry, new JsonSerializerOptions
            {
                WriteIndented = false
            });
            File.WriteAllText(CacheEntryPath(entry.Key), json);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to persist response cache entry", ex);
        }
    }

    private void LoadFromDisk()
    {
        _cache.Clear();

        try
        {
            if (Directory.Exists(CacheEntriesDirectory))
            {
                foreach (var file in Directory.EnumerateFiles(CacheEntriesDirectory, "*.json", SearchOption.TopDirectoryOnly))
                {
                    LoadEntryFile(file);
                }
                return;
            }

            LoadLegacyCacheIfPresent();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to load response cache", ex);
        }
    }

    private void LoadEntryFile(string file)
    {
        try
        {
            var json = File.ReadAllText(file);
            var entry = JsonSerializer.Deserialize<CacheEntry>(json);
            if (entry == null)
            {
                return;
            }

            if ((DateTime.UtcNow - entry.CreatedAt).TotalSeconds > AppConfig.CacheExpirySeconds)
            {
                File.Delete(file);
                return;
            }

            _cache[entry.Key] = entry;
        }
        catch
        {
        }
    }

    private void LoadLegacyCacheIfPresent()
    {
        if (!File.Exists(LegacyCacheFilePath))
        {
            return;
        }

        var json = File.ReadAllText(LegacyCacheFilePath);
        var entries = JsonSerializer.Deserialize<List<CacheEntry>>(json);
        if (entries == null)
        {
            return;
        }

        foreach (var entry in entries)
        {
            if ((DateTime.UtcNow - entry.CreatedAt).TotalSeconds > AppConfig.CacheExpirySeconds)
            {
                continue;
            }

            _cache[entry.Key] = entry;
            PersistEntry(entry);
        }

        try
        {
            File.Delete(LegacyCacheFilePath);
        }
        catch
        {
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
