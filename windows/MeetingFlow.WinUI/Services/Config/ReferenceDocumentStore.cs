using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Xml.Linq;
using UglyToad.PdfPig;
using uniffi.meeting_flow_core;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;

namespace MeetingFlow.WinUI.Services;

/// <summary>One file the user attached to a profile, as text.</summary>
internal sealed record ReferenceDocumentFile(Guid Id, string Name, string Text, DateTimeOffset AddedAt);

/// <summary>
/// Reference documents for the active profile: price sheets, product briefs,
/// notes. Text is extracted on this PC, stored encrypted next to the profiles
/// and never uploaded; each answer gets only the few passages its question is
/// about (<c>reference_documents.rs</c> in the shared core). Mirrors macOS
/// <c>ReferenceDocumentStore</c>.
/// </summary>
internal sealed class ReferenceDocumentStore
{
    internal static readonly ReferenceDocumentStore Shared = new();

    private readonly object _lock = new();
    private List<ReferenceDocumentFile> _documents = new();
    private ReferenceLibrary? _library;
    private string _loadedKey = string.Empty;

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

    /// <summary>Loads the active profile's documents when the profile or account changed.</summary>
    internal void ReloadForActiveProfile()
    {
        var (scopeId, profileId) = CurrentKey();
        lock (_lock)
        {
            var key = $"{scopeId}/{profileId}";
            if (key == _loadedKey) return;
            _loadedKey = key;
            _documents = Load(scopeId, profileId);
            RebuildLibrary();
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

    /// <summary>Removes a deleted profile's file.</summary>
    internal static void DeleteDocuments(string scopeId, Guid profileId)
    {
        try { File.Delete(FilePath(scopeId, profileId)); } catch { }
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
            : new ReferenceLibrary(_documents.Select(d => new ReferenceDocument(d.Name, d.Text)).ToList());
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
}
