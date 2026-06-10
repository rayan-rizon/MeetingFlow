using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using CoreTemplateMatcher = uniffi.meeting_flow_core.TemplateMatcher;
using CoreTemplateRecord = uniffi.meeting_flow_core.TemplateRecord;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Offline fallback answer library, backed by the shared questions.json resource.
///
/// JSON loading stays native; the keyword-index match logic is delegated to the
/// shared Rust core (<see cref="CoreTemplateMatcher"/>, byte-exact). The native
/// matcher is retained as <see cref="FindBestMatchNative"/> for WinUIParityTests
/// comparison and as a fallback. Mirrors macOS a3b9cdd8.
/// </summary>
public static class TemplateLibrary
{
    private static readonly IReadOnlyList<TemplateMatch> Templates = LoadTemplates();

    // Shared Rust keyword-index matcher, built from the loaded templates.
    private static readonly CoreTemplateMatcher Core =
        new CoreTemplateMatcher(Templates.Select(ToRecord).ToList());

    public static TemplateMatch? FindBestMatch(string question)
    {
        var record = Core.FindBestMatch(question);
        return record is null ? null : FromRecord(record);
    }

    private static CoreTemplateRecord ToRecord(TemplateMatch t) =>
        new CoreTemplateRecord(
            id: t.Id,
            question: t.Question,
            category: t.Category,
            answer: t.Answer,
            keywords: t.Keywords,
            confidence: t.Confidence);

    private static TemplateMatch FromRecord(CoreTemplateRecord r) =>
        new TemplateMatch
        {
            Id = r.id,
            Question = r.question,
            Category = r.category,
            Answer = r.answer,
            Keywords = r.keywords.ToList(),
            Confidence = r.confidence,
        };

    /// <summary>
    /// Native (pre-Rust) keyword-overlap matcher. Retained for WinUIParityTests
    /// comparison and as a fallback if the core is unavailable.
    /// </summary>
    private static TemplateMatch? FindBestMatchNative(string question)
    {
        var tokens = Tokenize(question);
        if (tokens.Count == 0)
        {
            return null;
        }

        return Templates
            .Select(template => new
            {
                Template = template,
                Score = template.Keywords.Intersect(tokens).Count(),
            })
            .Where(item => item.Score >= 2)
            .OrderByDescending(item => item.Score)
            .Select(item => item.Template)
            .FirstOrDefault();
    }

    public static string GetOfflineMessage()
    {
        return "I'm offline right now, so I can't generate a live answer. Check your internet connection and try again.";
    }

    private static IReadOnlyList<TemplateMatch> LoadTemplates()
    {
        var candidatePaths = new[]
        {
            Path.Combine(AppContext.BaseDirectory, "questions.json"),
            Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..", "Sources", "MeetingFlow", "Resources", "questions.json")),
        };

        foreach (var path in candidatePaths)
        {
            try
            {
                if (!File.Exists(path))
                {
                    continue;
                }

                var json = File.ReadAllText(path);
                var templates = JsonSerializer.Deserialize<List<TemplateMatch>>(json);
                if (templates is { Count: > 0 })
                {
                    AppLogger.Core.Info($"Loaded {templates.Count} offline templates");
                    return templates;
                }
            }
            catch (Exception ex)
            {
                AppLogger.Core.Error($"Failed to load template library from {path}", ex);
            }
        }

        return [];
    }

    private static HashSet<string> Tokenize(string text)
    {
        return text
            .ToLowerInvariant()
            .Split([' ', '\t', '\r', '\n', '.', ',', '?', '!', ':', ';', '-', '(', ')'], StringSplitOptions.RemoveEmptyEntries)
            .Where(token => token.Length > 2)
            .ToHashSet();
    }

    public sealed class TemplateMatch
    {
        public string Id { get; set; } = string.Empty;
        public string Question { get; set; } = string.Empty;
        public string Category { get; set; } = "General";
        public string Answer { get; set; } = string.Empty;
        public List<string> Keywords { get; set; } = new();
        public float Confidence { get; set; }
    }
}
