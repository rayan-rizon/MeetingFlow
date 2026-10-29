using System;
using System.Collections.Generic;
using System.Linq;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Reference-document embeddings through the proxy (<c>openrouter_embed</c>).
/// Returns one base64 float32 vector per input, in order — the format the
/// shared core's <c>ReferenceLibrary</c> reads. Mirrors macOS
/// <c>GeminiAPIClient.generateEmbeddings</c>.
/// </summary>
internal static class ReferenceEmbeddingClient
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(40) };

    /// <param name="inputType"><c>query</c>: one question on the live path, not
    /// billed per call. <c>document</c>: a batch of chunks, billed on its cost.</param>
    internal static async Task<IReadOnlyList<string>> EmbedAsync(
        IReadOnlyList<string> inputs, string inputType, CancellationToken ct = default)
    {
        string token = await SupabaseService.Shared.GetAccessTokenAsync(false);
        using var request = new HttpRequestMessage(HttpMethod.Post, SupabaseService.ProxyUrl);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Headers.Add(DeviceIdentity.HeaderName, DeviceIdentity.Identifier);
        request.Headers.Add("x-request-type", "openrouter_embed");
        request.Headers.Add("x-model", CoreMethods.ReferenceEmbeddingModel());
        request.Content = new StringContent(
            JsonSerializer.Serialize(new { input_type = inputType, inputs }), Encoding.UTF8, "application/json");

        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(inputType == "query" ? TimeSpan.FromSeconds(5) : TimeSpan.FromSeconds(40));
        using var response = await Http.SendAsync(request, timeout.Token);
        response.EnsureSuccessStatusCode();
        using var json = JsonDocument.Parse(await response.Content.ReadAsStringAsync(timeout.Token));
        var vectors = json.RootElement.GetProperty("vectors").EnumerateArray().Select(v => v.GetString() ?? string.Empty).ToList();
        if (vectors.Count != inputs.Count || vectors.Any(string.IsNullOrEmpty))
            throw new InvalidOperationException("Embedding response did not match its inputs.");
        return vectors;
    }
}

/// <summary>
/// The question side of reference-document search: one embedding per question,
/// fetched while Jev decides whether to answer, read synchronously when the
/// prompt is built. An answer waits at most <see cref="AnswerDeadline"/> for it,
/// then ranks by words alone; a late vector stays cached for regenerations.
/// Mirrors macOS <c>ReferenceQueryEmbedder</c>.
/// </summary>
internal sealed class ReferenceQueryEmbedder
{
    internal static readonly ReferenceQueryEmbedder Shared = new();
    internal static readonly TimeSpan AnswerDeadline = TimeSpan.FromMilliseconds(300);
    private const int MaxQueryCharacters = 1_000;
    private const int Capacity = 64;

    private readonly object _lock = new();
    private readonly Dictionary<string, string> _vectors = new();
    private readonly LinkedList<string> _recency = new();
    private readonly Dictionary<string, Task<string?>> _inFlight = new();
    private CancellationTokenSource _session = new();

    private ReferenceQueryEmbedder() { }

    /// <summary>Starts embedding <paramref name="query"/> unless cached or on its way.</summary>
    internal void Prefetch(string query) => _ = TaskFor(query);

    internal string? CachedVector(string query)
    {
        lock (_lock) return _vectors.TryGetValue(Key(query), out var vector) ? vector : null;
    }

    /// <summary>The vector for <paramref name="query"/>, waiting at most <paramref name="deadline"/>.</summary>
    internal async Task<string?> VectorAsync(string query, TimeSpan? deadline = null)
    {
        if (CachedVector(query) is { } cached) return cached;
        var task = TaskFor(query);
        if (task is null) return null;
        var finished = await Task.WhenAny(task, Task.Delay(deadline ?? AnswerDeadline));
        return finished == task ? await task : null;
    }

    /// <summary>Clears vectors for a new meeting or account.</summary>
    internal void Reset()
    {
        lock (_lock)
        {
            _session.Cancel();
            _session = new CancellationTokenSource();
            _inFlight.Clear();
            _vectors.Clear();
            _recency.Clear();
        }
    }

    private Task<string?>? TaskFor(string query)
    {
        string key = Key(query);
        if (key.Length == 0 || !ReferenceDocumentStore.Shared.IsSemanticallyIndexed) return null;
        lock (_lock)
        {
            if (_inFlight.TryGetValue(key, out var running)) return running;
            string text = query.Trim();
            if (text.Length > MaxQueryCharacters) text = text[..MaxQueryCharacters];
            var token = _session.Token;
            var task = Task.Run(async () =>
            {
                var started = DateTime.UtcNow;
                string? vector = null;
                try { vector = (await ReferenceEmbeddingClient.EmbedAsync(new[] { text }, "query", token))[0]; }
                catch (Exception) { }
                AppLogger.AI.Info($"RETRIEVAL query-vector ok={vector != null} ms={(int)(DateTime.UtcNow - started).TotalMilliseconds}");
                Store(key, vector, token);
                return vector;
            });
            _inFlight[key] = task;
            return task;
        }
    }

    private void Store(string key, string? vector, CancellationToken session)
    {
        lock (_lock)
        {
            if (session.IsCancellationRequested) return;
            _inFlight.Remove(key);
            if (vector is null) return;
            _vectors[key] = vector;
            _recency.Remove(key);
            _recency.AddLast(key);
            if (_recency.Count > Capacity)
            {
                _vectors.Remove(_recency.First!.Value);
                _recency.RemoveFirst();
            }
        }
    }

    /// <summary>Same question, same vector: case and spacing do not change the meaning.</summary>
    private static string Key(string query) =>
        string.Join(' ', query.ToLowerInvariant().Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
}
