using System;
using System.Linq;
using System.Security.Cryptography;
using System.Text;

namespace MeetingFlow.Windows.Services;

internal sealed class SystemPromptCache
{
    public static readonly SystemPromptCache Shared = new();

    private readonly object _lock = new();
    private string? _cachedContentName;
    private string? _contentHash;

    private SystemPromptCache()
    {
    }

    public string? GetIfValid(string systemPrompt)
    {
        var hash = Hash(systemPrompt);
        lock (_lock)
        {
            return string.Equals(hash, _contentHash, StringComparison.Ordinal)
                ? _cachedContentName
                : null;
        }
    }

    public void Store(string name, string systemPrompt)
    {
        if (string.IsNullOrWhiteSpace(name))
        {
            return;
        }

        lock (_lock)
        {
            _cachedContentName = name.Trim();
            _contentHash = Hash(systemPrompt);
        }
    }

    public void Invalidate()
    {
        lock (_lock)
        {
            _cachedContentName = null;
            _contentHash = null;
        }
    }

    public void StoreFromResponseHeaders(System.Net.Http.Headers.HttpResponseHeaders headers, string systemPrompt)
    {
        var headerNames = new[]
        {
            "x-cached-content",
            "x-cached-content-name",
            "x-system-prompt-cache"
        };

        foreach (var headerName in headerNames)
        {
            if (!headers.TryGetValues(headerName, out var values))
            {
                continue;
            }

            var value = values.FirstOrDefault()?.Trim();
            if (!string.IsNullOrWhiteSpace(value))
            {
                Store(value, systemPrompt);
                return;
            }
        }
    }

    private static string Hash(string input)
    {
        var bytes = SHA256.HashData(Encoding.UTF8.GetBytes(input));
        return Convert.ToHexString(bytes);
    }
}
