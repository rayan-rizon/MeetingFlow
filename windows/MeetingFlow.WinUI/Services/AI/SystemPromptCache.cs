using System.Collections.Generic;
using System.Linq;
using CacheHeaderEntry = uniffi.meeting_flow_core.CacheHeaderEntry;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;
using CorePromptCache = uniffi.meeting_flow_core.SystemPromptCache;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Caches the Gemini "cached content" resource name keyed by a SHA-256 hash of
/// the system prompt, so unchanged system instructions can be referenced
/// instead of resent.
///
/// The hash/state logic and the response-header selection live in the shared
/// Rust core (<see cref="CorePromptCache"/>); this class is a thin platform
/// façade. Windows does not track a profile hash yet, so <c>null</c> is passed
/// consistently (macOS passes its profile hash — see the Swift façade).
/// </summary>
internal sealed class SystemPromptCache
{
    public static readonly SystemPromptCache Shared = new();

    private readonly CorePromptCache _core = new();

    private SystemPromptCache()
    {
    }

    public string? GetIfValid(string systemPrompt)
    {
        return _core.GetIfValid(systemPrompt, null);
    }

    public void Store(string name, string systemPrompt)
    {
        _core.Store(name, systemPrompt, null);
    }

    public void Invalidate()
    {
        _core.Invalidate();
    }

    public void StoreFromResponseHeaders(System.Net.Http.Headers.HttpResponseHeaders headers, string systemPrompt)
    {
        var entries = new List<CacheHeaderEntry>();
        foreach (var header in headers)
        {
            entries.AddRange(header.Value.Select(value => new CacheHeaderEntry(header.Key, value)));
        }

        var name = CoreMethods.SelectCachedContentHeader(entries);
        if (name != null)
        {
            Store(name, systemPrompt);
        }
    }
}
