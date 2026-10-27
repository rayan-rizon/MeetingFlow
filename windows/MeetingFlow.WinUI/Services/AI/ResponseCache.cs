using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Two-tier LRU response cache:
/// - L1: in-memory ConcurrentDictionary for instant access (warmed with most recent entries)
/// - L2: per-entry JSON files on disk for cross-session recall
/// Port architecture matches macOS ResponseCache (actor-isolated in-memory + SQLite).
/// </summary>
public sealed class ResponseCache
{
    public static readonly ResponseCache Shared = new();

    private const int WarmLimit = 100;
    private const string ProtectedEntryPrefix = "MFDPAPI1:";

    private readonly ConcurrentDictionary<string, CacheEntry> _cache = new();
    private readonly object _cleanupLock = new();
    private string _currentScopeId = LocalDataScope.SignedOutScope;

    private ResponseCache()
    {
        LoadFromDisk();
    }

    public CachedResponse? Get(string question, string? scopeKey = null, string? policyVariant = null)
    {
        var key = ComputeKey(question, scopeKey, policyVariant);

        // L1: in-memory lookup
        if (_cache.TryGetValue(key, out var entry))
        {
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

        // L2: disk fallback for cold entries not warmed into L1
        var diskEntry = LoadEntryFromDisk(key);
        if (diskEntry == null) return null;

        if ((DateTime.UtcNow - diskEntry.CreatedAt).TotalSeconds > AppConfig.CacheExpirySeconds)
        {
            RemoveEntry(key);
            return null;
        }

        diskEntry.LastAccessedAt = DateTime.UtcNow;
        diskEntry.AccessCount++;
        _cache[key] = diskEntry; // Promote to L1
        _ = System.Threading.Tasks.Task.Run(() => PersistEntry(diskEntry));
        return diskEntry.Response;
    }

    public void Put(string question, CachedResponse response, string? scopeKey = null, string? policyVariant = null)
    {
        var key = ComputeKey(question, scopeKey, policyVariant);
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

    /// <summary>
    /// Trim the in-memory tier to fit within the given byte budget by evicting
    /// least-recently-used entries. Like macOS <c>trimToSize</c> this gives back
    /// memory only: the entries stay on disk (L2) and are promoted again on a hit.
    /// </summary>
    public void TrimToSize(int maxBytes)
    {
        lock (_cleanupLock)
        {
            while (EstimatedSizeBytes > maxBytes && _cache.Count > 0)
            {
                var oldest = _cache.Values
                    .OrderBy(e => e.LastAccessedAt)
                    .FirstOrDefault();

                if (oldest != null)
                {
                    _cache.TryRemove(oldest.Key, out _);
                }
                else
                {
                    break;
                }
            }
        }

        AppLogger.Core.Info($"Response cache trimmed to {_cache.Count} entries ({EstimatedSizeBytes / 1024}KB)");
    }

    /// <summary>
    /// Evict L1 memory entries that were generated with a different user profile.
    /// Called when the user edits their profile (name, resume, job description, etc.).
    /// Port of macOS invalidateStaleProfileEntries().
    /// </summary>
    public void InvalidateStaleProfileEntries(string currentProfileHash)
    {
        if (string.IsNullOrWhiteSpace(currentProfileHash)) return;

        var staleKeys = _cache.Keys
            .Where(k => !k.EndsWith(currentProfileHash, StringComparison.Ordinal))
            .ToList();

        foreach (var key in staleKeys)
        {
            _cache.TryRemove(key, out _);
        }

        if (staleKeys.Count > 0)
        {
            AppLogger.Core.Debug($"ResponseCache: evicted {staleKeys.Count} stale profile entries");
        }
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

    /// <summary>Bump when an answer-prompt change should retire cached answers
    /// (macOS <c>ResponseCache.answerPromptRevision</c>).</summary>
    internal const string AnswerPromptRevision = "2026-10-27.answer-language-rule";

    private static string ComputeKey(string question, string? scopeKey = null, string? policyVariant = null)
    {
        var normalizedQuestion = Regex.Replace((question ?? string.Empty).Trim().ToLowerInvariant(), @"\s+", " ");
        var normalizedScope = Regex.Replace((scopeKey ?? string.Empty).Trim().ToLowerInvariant(), @"\s+", " ");
        var normalizedPolicy = Regex.Replace((policyVariant ?? string.Empty).Trim().ToLowerInvariant(), @"\s+", " ");

        var parts = new[] { normalizedQuestion, normalizedScope, normalizedPolicy, AnswerPromptRevision }
            .Where(p => !string.IsNullOrWhiteSpace(p))
            .ToList();
        var source = string.Join("\n", parts);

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

            // Quality-aware eviction: higher score = more evictable
            var now = DateTime.UtcNow;
            var toRemove = _cache.Values
                .OrderByDescending(entry =>
                {
                    var daysSinceAccess = (now - entry.LastAccessedAt).TotalDays;
                    return daysSinceAccess - (2.0 * entry.Confidence) - (0.5 * entry.AccessCount);
                })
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
        string? temporaryPath = null;
        try
        {
            Directory.CreateDirectory(CacheEntriesDirectory);
            var json = JsonSerializer.Serialize(entry, new JsonSerializerOptions
            {
                WriteIndented = false
            });
            var protectedBytes = ProtectedData.Protect(
                Encoding.UTF8.GetBytes(json), null, DataProtectionScope.CurrentUser);
            var payload = ProtectedEntryPrefix + Convert.ToBase64String(protectedBytes);
            temporaryPath = $"{CacheEntryPath(entry.Key)}.{Guid.NewGuid():N}.tmp";
            File.WriteAllText(temporaryPath, payload, Encoding.UTF8);
            File.Move(temporaryPath, CacheEntryPath(entry.Key), overwrite: true);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to persist response cache entry", ex);
        }
        finally
        {
            if (temporaryPath is not null)
            {
                try
                {
                    if (File.Exists(temporaryPath)) File.Delete(temporaryPath);
                }
                catch { }
            }
        }
    }

    private void LoadFromDisk()
    {
        _cache.Clear();

        try
        {
            if (Directory.Exists(CacheEntriesDirectory))
            {
                WarmMemoryCache();
                return;
            }

            LoadLegacyCacheIfPresent();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to load response cache", ex);
        }
    }

    /// <summary>
    /// Warm L1 memory cache with the most recently accessed entries from disk (L2).
    /// Matches macOS warmMemoryCache() which loads top 100 by access time.
    /// </summary>
    private void WarmMemoryCache()
    {
        if (!Directory.Exists(CacheEntriesDirectory)) return;

        var entries = new List<(CacheEntry Entry, string File)>();

        foreach (var file in Directory.EnumerateFiles(CacheEntriesDirectory, "*.json", SearchOption.TopDirectoryOnly))
        {
            try
            {
                var entry = ReadEntryFile(file, migratePlaintext: true);
                if (entry == null) continue;

                if ((DateTime.UtcNow - entry.CreatedAt).TotalSeconds > AppConfig.CacheExpirySeconds)
                {
                    System.IO.File.Delete(file);
                    continue;
                }

                entries.Add((entry, file));
            }
            catch { }
        }

        // Only warm the most recently accessed entries into L1
        var warmEntries = entries
            .OrderByDescending(e => e.Entry.LastAccessedAt)
            .Take(WarmLimit);

        foreach (var (entry, _) in warmEntries)
        {
            _cache[entry.Key] = entry;
        }

        AppLogger.Core.Info($"ResponseCache: warmed {_cache.Count} entries from disk ({entries.Count} total on disk)");
    }

    /// <summary>
    /// L2 disk fallback: load a single entry by key from disk.
    /// Called when L1 memory cache misses.
    /// </summary>
    private CacheEntry? LoadEntryFromDisk(string key)
    {
        try
        {
            var path = CacheEntryPath(key);
            if (!File.Exists(path)) return null;

            return ReadEntryFile(path, migratePlaintext: true);
        }
        catch
        {
            return null;
        }
    }

    private static CacheEntry? ReadEntryFile(string path, bool migratePlaintext)
    {
        var payload = File.ReadAllText(path, Encoding.UTF8);
        if (payload.StartsWith(ProtectedEntryPrefix, StringComparison.Ordinal))
        {
            var protectedBytes = Convert.FromBase64String(payload[ProtectedEntryPrefix.Length..]);
            var plaintext = ProtectedData.Unprotect(protectedBytes, null, DataProtectionScope.CurrentUser);
            return JsonSerializer.Deserialize<CacheEntry>(Encoding.UTF8.GetString(plaintext));
        }

        var legacyEntry = JsonSerializer.Deserialize<CacheEntry>(payload);
        if (legacyEntry is not null && migratePlaintext)
            PersistMigratedEntry(path, legacyEntry);
        return legacyEntry;
    }

    private static void PersistMigratedEntry(string path, CacheEntry entry)
    {
        try
        {
            var json = JsonSerializer.Serialize(entry);
            var protectedBytes = ProtectedData.Protect(
                Encoding.UTF8.GetBytes(json), null, DataProtectionScope.CurrentUser);
            File.WriteAllText(path,
                ProtectedEntryPrefix + Convert.ToBase64String(protectedBytes), Encoding.UTF8);
        }
        catch { }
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
    public float Confidence { get; set; } = 0.85f;
}
