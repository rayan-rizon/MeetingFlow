using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using System.Xml.Linq;
using UglyToad.PdfPig;
using uniffi.meeting_flow_core;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;

namespace MeetingFlow.WinUI.Services;

/// <summary>One file the user attached to a profile, as text.</summary>
internal sealed record ReferenceDocumentFile(Guid Id, string Name, string Text, DateTimeOffset AddedAt);

/// <summary>
/// Reference documents for the active profile: price sheets, product briefs,
/// notes. Text is extracted on this PC and stored encrypted next to the
/// profiles; each answer gets only the few passages its question is about
/// (<c>reference_documents.rs</c> in the shared core). Each passage is embedded
/// once through the proxy (voyage-4-lite), which sends the document text to the
/// embedding provider at indexing time; the vectors are stored encrypted beside
/// the documents. Until indexing finishes, or if it fails, search runs on words
/// alone. Mirrors macOS <c>ReferenceDocumentStore</c>.
/// </summary>
internal sealed class ReferenceDocumentStore
{
    internal static readonly ReferenceDocumentStore Shared = new();

    internal enum IndexingPhase { Idle, Indexing, Failed }

    /// <summary>Embedding batches sent at once while indexing.</summary>
    private const int IndexingConcurrency = 3;

    private readonly object _lock = new();
    private List<ReferenceDocumentFile> _documents = new();
    private ReferenceLibrary? _library;
    private string _loadedKey = string.Empty;
    /// <summary>Stored chunk vectors (chunk key → base64 float32) for the current model.</summary>
    private Dictionary<string, string> _vectors = new();
    private CancellationTokenSource? _indexing;

    internal IndexingPhase Indexing { get; private set; } = IndexingPhase.Idle;
    internal int IndexedDone { get; private set; }
    internal int IndexedTotal { get; private set; }

    internal static int MaxDocuments => (int)CoreMethods.MaxReferenceDocuments();

    /// <summary>Raised after the documents change (any thread).</summary>
    internal event EventHandler? Changed;

    private ReferenceDocumentStore()
    {
        ProfileManager.Shared.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(ProfileManager.ActiveProfile)) ReloadForActiveProfile();
        };
        ReloadForActiveProfile();
    }

    internal IReadOnlyList<ReferenceDocumentFile> Documents
    {
        get { lock (_lock) return _documents.ToList(); }
    }

    /// <summary>The searchable passages of <see cref="Documents"/>; null when there are none.</summary>
    internal ReferenceLibrary? Library
    {
        get { lock (_lock) return _library; }
    }

    /// <summary>True when at least one passage has a vector, so a question's own vector is worth fetching.</summary>
    internal bool IsSemanticallyIndexed
    {
        get { lock (_lock) return _library is { } library && library.IndexedCount() > 0; }
    }

    /// <summary>
    /// Indexes whatever is missing — after a failure, or for documents added
    /// before semantic search existed. Called when a meeting starts.
    /// </summary>
    internal void ResumeIndexingIfNeeded()
    {
        lock (_lock)
        {
            if (_indexing is not null) return;
            ScheduleIndexing();
        }
    }

    /// <summary>Loads the active profile's documents when the profile or account changed.</summary>
    internal void ReloadForActiveProfile()
    {
        var (scopeId, profileId) = CurrentKey();
        lock (_lock)
        {
            var key = $"{scopeId}/{profileId}";
            if (key == _loadedKey) return;
            _loadedKey = key;
            _indexing?.Cancel();
            _indexing = null;
            _documents = Load(scopeId, profileId);
            _vectors = LoadVectors(scopeId, profileId);
            RebuildLibrary();
            ScheduleIndexing();
        }
        Changed?.Invoke(this, EventArgs.Empty);
    }

    /// <summary>Reads the file's text and saves it with the active profile.</summary>
    internal ReferenceDocumentFile Add(string name, Stream content)
    {
        lock (_lock)
        {
            if (_documents.Count >= MaxDocuments)
                throw new InvalidOperationException($"A profile can hold up to {MaxDocuments} documents. Remove one first.");
        }
        var text = Cleaned(ExtractText(name, content));
        if (text.Length == 0)
            throw new InvalidOperationException($"{name} has no text to read. A scanned PDF needs text recognition first.");
        var document = new ReferenceDocumentFile(Guid.NewGuid(), name, text, DateTimeOffset.UtcNow);
        lock (_lock) _documents.Add(document);
        PersistAndRebuild();
        return document;
    }

    internal void Remove(Guid id)
    {
        lock (_lock) _documents.RemoveAll(d => d.Id == id);
        PersistAndRebuild();
    }

    /// <summary>Replaces the active profile's documents (tests and debug tooling).</summary>
    internal void SetForTesting(IEnumerable<(string Name, string Text)> documents)
    {
        lock (_lock)
            _documents = documents.Select(d => new ReferenceDocumentFile(Guid.NewGuid(), d.Name, Cleaned(d.Text), DateTimeOffset.UtcNow)).ToList();
        PersistAndRebuild();
    }

    /// <summary>Removes a deleted profile's files.</summary>
    internal static void DeleteDocuments(string scopeId, Guid profileId)
    {
        try { File.Delete(FilePath(scopeId, profileId)); } catch { }
        try { File.Delete(VectorsPath(scopeId, profileId)); } catch { }
    }

    // ── Text extraction ───────────────────────────────────────────────────

    internal static string ExtractText(string name, Stream content)
    {
        try
        {
            switch (Path.GetExtension(name).ToLowerInvariant())
            {
                case ".pdf":
                    using (var buffer = new MemoryStream())
                    {
                        content.CopyTo(buffer);
                        buffer.Position = 0;
                        using var pdf = PdfDocument.Open(buffer);
                        return string.Join("\n\n", pdf.GetPages().Select(p => p.Text));
                    }
                case ".docx":
                    return DocxText(content);
                default:
                    using (var reader = new StreamReader(content, Encoding.UTF8, detectEncodingFromByteOrderMarks: true))
                        return reader.ReadToEnd();
            }
        }
        catch (Exception ex) when (ex is not InvalidOperationException)
        {
            throw new InvalidOperationException($"Couldn't read {name}. Try a PDF, Word, text or Markdown file.", ex);
        }
    }

    /// <summary>The paragraphs of a Word document's body, one per line.</summary>
    private static string DocxText(Stream content)
    {
        using var zip = new ZipArchive(content, ZipArchiveMode.Read);
        var entry = zip.GetEntry("word/document.xml")
            ?? throw new InvalidDataException("Not a Word document.");
        using var stream = entry.Open();
        XNamespace w = "http://schemas.openxmlformats.org/wordprocessingml/2006/main";
        var paragraphs = XDocument.Load(stream).Descendants(w + "p").Select(p =>
            string.Concat(p.Descendants().Select(node =>
                node.Name == w + "t" ? node.Value
                : node.Name == w + "tab" ? "\t"
                : node.Name == w + "br" ? "\n"
                : string.Empty)));
        return string.Join("\n\n", paragraphs);
    }

    internal static string Cleaned(string text) => CoreMethods.CleanReferenceText(text);

    // ── Storage ───────────────────────────────────────────────────────────

    private void PersistAndRebuild()
    {
        var (scopeId, profileId) = CurrentKey();
        List<ReferenceDocumentFile> snapshot;
        lock (_lock)
        {
            snapshot = _documents.ToList();
            RebuildLibrary();
            ScheduleIndexing();
        }
        try
        {
            var path = FilePath(scopeId, profileId);
            if (snapshot.Count == 0)
                File.Delete(path);
            else
                LocalDataProtection.WriteFile(path, JsonSerializer.SerializeToUtf8Bytes(snapshot), Context(scopeId, profileId));
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to save reference documents", ex);
        }
        // Answers cached before the change were grounded in the old documents.
        ResponseCache.Shared.Clear();
        Changed?.Invoke(this, EventArgs.Empty);
    }

    /// <summary>Caller holds <c>_lock</c>.</summary>
    private void RebuildLibrary()
    {
        _library = _documents.Count == 0
            ? null
            : ReferenceLibrary.WithVectors(
                _documents.Select(d => new ReferenceDocument(d.Name, d.Text)).ToList(),
                _vectors.Select(v => new ReferenceChunkVector(@key: v.Key, @vectorBase64: v.Value)).ToList());
    }

    // ── Indexing ──────────────────────────────────────────────────────────

    /// <summary>
    /// Embeds every chunk that has no stored vector, a few batches at a time,
    /// saving after each so an interrupted run resumes where it stopped.
    /// Caller holds <c>_lock</c>.
    /// </summary>
    private void ScheduleIndexing()
    {
        _indexing?.Cancel();
        _indexing = null;
        if (_library is null)
        {
            SetIndexing(IndexingPhase.Idle, 0, 0);
            return;
        }
        var chunks = _library.Chunks();
        var live = chunks.Select(c => c.@key).ToHashSet();
        if (_vectors.Keys.Any(k => !live.Contains(k)))
        {
            _vectors = _vectors.Where(v => live.Contains(v.Key)).ToDictionary(v => v.Key, v => v.Value);
            PersistVectors();
        }
        var missing = chunks.Where(c => !_vectors.ContainsKey(c.@key)).Select(c => (Key: c.@key, Text: c.@text)).ToList();
        if (missing.Count == 0)
        {
            SetIndexing(IndexingPhase.Idle, 0, 0);
            return;
        }
        int batchSize = (int)CoreMethods.ReferenceEmbeddingBatch();
        var batches = missing.Chunk(batchSize).ToList();
        var cts = new CancellationTokenSource();
        _indexing = cts;
        string key = _loadedKey;
        SetIndexing(IndexingPhase.Indexing, 0, missing.Count);
        _ = Task.Run(() => IndexAsync(batches, missing.Count, key, cts));
    }

    private async Task IndexAsync(List<(string Key, string Text)[]> batches, int total, string key, CancellationTokenSource cts)
    {
        int done = 0;
        bool failed = false;
        foreach (var wave in batches.Chunk(IndexingConcurrency))
        {
            var results = await Task.WhenAll(wave.Select(batch => EmbedAsync(batch, cts.Token)));
            lock (_lock)
            {
                if (cts.IsCancellationRequested || _loadedKey != key) return;
                foreach (var result in results)
                {
                    if (result is null) { failed = true; continue; }
                    foreach (var (chunkKey, vector) in result) _vectors[chunkKey] = vector;
                    done += result.Count;
                }
                PersistVectors();
            }
            SetIndexing(IndexingPhase.Indexing, done, total);
            if (failed) break;
        }
        lock (_lock)
        {
            if (cts.IsCancellationRequested || _loadedKey != key) return;
            _indexing = null;
            RebuildLibrary();
        }
        AppLogger.Core.Info($"RETRIEVAL indexed {done}/{total} chunks failed={failed}");
        SetIndexing(failed ? IndexingPhase.Failed : IndexingPhase.Idle, done, total);
        // Answers cached before indexing were grounded in words-only passages.
        if (done > 0) ResponseCache.Shared.Clear();
    }

    /// <summary>One metered embedding request; null when it failed.</summary>
    private static async Task<List<(string Key, string Vector)>?> EmbedAsync((string Key, string Text)[] batch, CancellationToken ct)
    {
        var ticket = SubscriptionService.Shared.BeginMeteredAIRequest();
        try
        {
            var vectors = await ReferenceEmbeddingClient.EmbedAsync(batch.Select(b => b.Text).ToList(), "document", ct);
            return batch.Select(b => b.Key).Zip(vectors).ToList();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Reference indexing batch failed: {ex.Message}");
            return null;
        }
        finally
        {
            SubscriptionService.Shared.FinishMeteredAIRequest(ticket);
        }
    }

    private void SetIndexing(IndexingPhase phase, int done, int total)
    {
        Indexing = phase;
        IndexedDone = done;
        IndexedTotal = total;
        Changed?.Invoke(this, EventArgs.Empty);
    }

    private sealed record StoredVectors(string Model, Dictionary<string, string> Vectors);

    /// <summary>Caller holds <c>_lock</c>.</summary>
    private void PersistVectors()
    {
        var (scopeId, profileId) = CurrentKey();
        try
        {
            var path = VectorsPath(scopeId, profileId);
            if (_vectors.Count == 0)
                File.Delete(path);
            else
                LocalDataProtection.WriteFile(path,
                    JsonSerializer.SerializeToUtf8Bytes(new StoredVectors(CoreMethods.ReferenceEmbeddingModel(), _vectors)),
                    VectorsContext(scopeId, profileId));
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to save reference vectors", ex);
        }
    }

    /// <summary>Stored vectors, or none when they belong to another embedding model.</summary>
    private static Dictionary<string, string> LoadVectors(string scopeId, Guid profileId)
    {
        try
        {
            var path = VectorsPath(scopeId, profileId);
            if (!File.Exists(path)) return new();
            var opened = LocalDataProtection.ReadFile(path, VectorsContext(scopeId, profileId));
            var stored = JsonSerializer.Deserialize<StoredVectors>(opened.Data);
            return stored is not null && stored.Model == CoreMethods.ReferenceEmbeddingModel() ? stored.Vectors : new();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Reference vectors unreadable: {ex.Message}");
            return new();
        }
    }

    private static List<ReferenceDocumentFile> Load(string scopeId, Guid profileId)
    {
        try
        {
            var path = FilePath(scopeId, profileId);
            if (!File.Exists(path)) return new();
            var opened = LocalDataProtection.ReadFile(path, Context(scopeId, profileId));
            return JsonSerializer.Deserialize<List<ReferenceDocumentFile>>(opened.Data) ?? new();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Reference documents unreadable: {ex.Message}");
            return new();
        }
    }

    private static (string ScopeId, Guid ProfileId) CurrentKey() =>
        (ProfileManager.Shared.ScopeId, ProfileManager.Shared.ActiveProfile.Id);

    private static string FilePath(string scopeId, Guid profileId) =>
        Path.Combine(LocalDataScope.ScopedDirectoryForScopeId(scopeId), "reference-documents", $"{profileId}.json");

    private static string Context(string scopeId, Guid profileId) =>
        $"reference-documents:{scopeId}:{profileId}";

    private static string VectorsPath(string scopeId, Guid profileId) =>
        Path.Combine(LocalDataScope.ScopedDirectoryForScopeId(scopeId), "reference-documents", $"{profileId}.vectors.json");

    private static string VectorsContext(string scopeId, Guid profileId) =>
        $"reference-vectors:{scopeId}:{profileId}";
}
