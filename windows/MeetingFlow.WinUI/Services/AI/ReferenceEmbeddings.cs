using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// The question side of reference-document search: one embedding per question,
/// fetched while Jev decides whether to answer, read synchronously when the
/// prompt is built. An answer waits at most <see cref="AnswerDeadline"/> for it,
/// then ranks by words alone; a late vector stays cached for regenerations.
/// Mirrors macOS <c>ReferenceQueryEmbedder</c>.
/// </summary>
internal sealed partial class ReferenceQueryEmbedder
{
    internal static readonly TimeSpan AnswerDeadline = TimeSpan.FromMilliseconds(300);
    private const int MaxQueryCharacters = 1_000;
    private const int Capacity = 64;

    private readonly object _lock = new();
    private readonly Dictionary<string, string> _vectors = new();
    private readonly LinkedList<string> _recency = new();
    private readonly Dictionary<string, Task<string?>> _inFlight = new();
    private CancellationTokenSource _session = new();

    private readonly Func<bool> _isIndexed;
    private readonly Func<string, CancellationToken, Task<string?>> _embed;
    private readonly Action<string>? _log;

    internal ReferenceQueryEmbedder(
        Func<bool> isIndexed, Func<string, CancellationToken, Task<string?>> embed, Action<string>? log = null)
    {
        _isIndexed = isIndexed;
        _embed = embed;
        _log = log;
    }

    /// <summary>Starts embedding <paramref name="query"/> unless cached or on its way.</summary>
    internal void Prefetch(string query) => _ = TaskFor(query);

    internal string? CachedVector(string query)
    {
        lock (_lock) return _vectors.TryGetValue(Key(query), out var vector) ? vector : null;
    }

    /// <summary>The vector for <paramref name="query"/>, waiting at most <paramref name="deadline"/>.</summary>
    internal async Task<string?> VectorAsync(string query, TimeSpan? deadline = null, CancellationToken cancellationToken = default)
    {
        if (CachedVector(query) is { } cached) return cached;
        var task = TaskFor(query);
        if (task is null) return null;
        try { return await task.WaitAsync(deadline ?? AnswerDeadline, cancellationToken); }
        catch (TimeoutException) { return null; }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { return null; }
    }

    /// <summary>Clears vectors for a new meeting or account.</summary>
    internal void Reset()
    {
        lock (_lock)
        {
            _session.Cancel();
            _session.Dispose();
            _session = new CancellationTokenSource();
            _inFlight.Clear();
            _vectors.Clear();
            _recency.Clear();
        }
    }

    private Task<string?>? TaskFor(string query)
    {
        string key = Key(query);
        if (key.Length == 0 || !_isIndexed()) return null;
        lock (_lock)
        {
            if (_vectors.TryGetValue(key, out var cached)) return Task.FromResult<string?>(cached);
            if (_inFlight.TryGetValue(key, out var running)) return running;
            string text = query.Trim();
            if (text.Length > MaxQueryCharacters) text = text[..MaxQueryCharacters];
            var token = _session.Token;
            var task = Task.Run(async () =>
            {
                var started = Stopwatch.StartNew();
                string? vector = null;
                try { vector = await _embed(text, token); }
                catch (Exception) { }
                _log?.Invoke($"RETRIEVAL query-vector ok={vector != null} ms={started.ElapsedMilliseconds}");
                Store(key, vector, token);
                return token.IsCancellationRequested ? null : vector;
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
