using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using MeetingFlow.WinUI.Controls;
using MeetingFlow.WinUI.Models;
using CoreExportActionItem = uniffi.meeting_flow_core.ExportActionItem;
using CoreFollowUpActionLine = uniffi.meeting_flow_core.FollowUpActionLine;
using CoreFollowUpEmailInput = uniffi.meeting_flow_core.FollowUpEmailInput;
using CoreMeetingNotesExport = uniffi.meeting_flow_core.MeetingNotesExport;
using CoreMeetingSearchDocument = uniffi.meeting_flow_core.MeetingSearchDocument;
using CoreMeetingSearchField = uniffi.meeting_flow_core.MeetingSearchField;
using CoreMeetingSearchHit = uniffi.meeting_flow_core.MeetingSearchHit;
using CoreMeetingSearchIndex = uniffi.meeting_flow_core.MeetingSearchIndex;
using CoreMeetingSearchPassage = uniffi.meeting_flow_core.MeetingSearchPassage;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;
using CoreWritingStyleProfile = uniffi.meeting_flow_core.WritingStyleProfile;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// The user's own writing, kept on this PC so follow-ups sound like them (macOS
/// WritingStyleStore). Sealed with the same per-account protection as saved meetings.
/// </summary>
internal sealed class WritingStyleStore
{
    public static readonly WritingStyleStore Shared = new();

    private readonly Func<string, string> _directory;
    private string? _scopeId;

    public WritingStyleStore(Func<string, string>? directory = null) =>
        _directory = directory ?? LocalDataScope.ScopedDirectoryForScopeId;

    public List<string> Samples { get; private set; } = [];

    public CoreWritingStyleProfile Profile => CoreMethods.LearnWritingStyle(Samples);

    private static string Context(string scope) => $"writing-style:{scope}";
    private string FilePath(string scope) => Path.Combine(_directory(scope), "writing_style.json");

    public void Load(string scopeId)
    {
        if (scopeId == _scopeId) return;
        _scopeId = scopeId;
        try
        {
            var opened = LocalDataProtection.ReadFile(FilePath(scopeId), Context(scopeId));
            Samples = JsonSerializer.Deserialize<List<string>>(opened.Data) ?? [];
        }
        catch
        {
            Samples = [];
        }
    }

    private string Scope()
    {
        if (_scopeId is null) Load(LocalDataScope.ScopeIdFor(SupabaseService.Shared.CurrentUser?.Id));
        return _scopeId!;
    }

    public void Add(string sample)
    {
        var scope = Scope();
        var next = CoreMethods.AddWritingSample(Samples, sample);
        if (next.SequenceEqual(Samples)) return;
        Samples = next;
        Persist(scope);
    }

    public void Clear()
    {
        var scope = Scope();
        Samples = [];
        try { File.Delete(FilePath(scope)); } catch { /* already gone */ }
    }

    private void Persist(string scope)
    {
        try
        {
            Directory.CreateDirectory(_directory(scope));
            LocalDataProtection.WriteFile(FilePath(scope), JsonSerializer.SerializeToUtf8Bytes(Samples), Context(scope));
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Writing style save failed: {ex.Message}");
        }
    }
}

/// <summary>Drafts the follow-up email in the user's voice (macOS FollowUpEmailService).</summary>
internal sealed class FollowUpEmailService
{
    public static readonly FollowUpEmailService Shared = new();

    /// <summary>Wired by App to the session's metered ai-proxy call.</summary>
    public Func<string, CancellationToken, Task<string>>? Generate { get; set; }

    /// <summary>The plan allows notes and there is credit to start a request.</summary>
    public Func<bool> Allowed { get; set; } = () => SubscriptionService.Shared.CanUseAIInsights && SubscriptionService.Shared.CanStartBillableRequest;

    public bool IsDrafting { get; private set; }
    public string? Error { get; private set; }

    internal static CoreFollowUpEmailInput Input(MeetingRecap recap, string title, string language, string senderName, CoreWritingStyleProfile style) =>
        new(
            meetingTitle: title,
            summary: recap.Summary.Select(x => x.ReviewedText).ToList(),
            decisions: recap.Decisions.Select(x => x.ReviewedText).ToList(),
            // Only confirmed actions, as the local draft does.
            actions: recap.Actions.Where(x => x.Review is not null)
                .Select(x => new CoreFollowUpActionLine(text: x.ReviewedText, owner: x.Review?.Owner ?? x.Owner ?? "", due: x.Review?.Due ?? x.Due ?? ""))
                .ToList(),
            openQuestions: recap.OpenQuestions.Select(x => x.ReviewedText).ToList(),
            language: language,
            senderName: senderName,
            style: style);

    /// <summary>Returns the stored form ("Subject: …", blank line, body) or null.</summary>
    public async Task<string?> DraftAsync(MeetingRecap recap, string title, string language, CancellationToken cancellationToken = default)
    {
        if (IsDrafting) return null;
        if (!Allowed() || Generate is null)
        {
            Error = "Drafting in your style uses AI credits on a plan with meeting notes.";
            return null;
        }
        IsDrafting = true;
        Error = null;
        try
        {
            var prompt = CoreMethods.BuildFollowUpEmailPrompt(Input(recap, title, language, "", WritingStyleStore.Shared.Profile));
            var raw = await Generate(prompt, cancellationToken);
            var fallback = string.IsNullOrWhiteSpace(title) ? FollowUpEmail.DefaultSubject : $"Follow-up: {title}";
            var parsed = CoreMethods.ParseFollowUpEmail(raw, fallback);
            if (string.IsNullOrWhiteSpace(parsed.body))
            {
                Error = "The draft came back empty. Try again.";
                return null;
            }
            return $"Subject: {parsed.subject}\n\n{parsed.body}";
        }
        catch (OperationCanceledException)
        {
            return null;
        }
        catch (Exception ex)
        {
            AppLogger.AI.Warning($"Follow-up draft failed — {ex.Message}");
            Error = "Couldn't draft the email. Your notes are unchanged. Try again.";
            return null;
        }
        finally
        {
            IsDrafting = false;
        }
    }

    /// <summary>A real rewrite of the starting text is the user's own writing and teaches the style.</summary>
    public static void LearnFromEdit(string original, string saved)
    {
        var body = FollowUpEmail.Compose(saved).Body;
        if (CoreMethods.IsMeaningfulEdit(FollowUpEmail.Compose(original).Body, body))
            WritingStyleStore.Shared.Add(body);
    }
}

/// <summary>
/// Sends meeting notes to Slack (incoming webhook) or Notion (internal
/// integration), as the user connected them (macOS MeetingNotesExporter).
/// Secrets live in Credential Manager per account; only the notes are sent.
/// </summary>
internal sealed class MeetingNotesExporter
{
    public static readonly MeetingNotesExporter Shared = new();

    public enum Destination { Slack, Notion }

    private readonly Func<HttpRequestMessage, Task<HttpResponseMessage>> _send;
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(20) };

    public MeetingNotesExporter(Func<HttpRequestMessage, Task<HttpResponseMessage>>? send = null) =>
        _send = send ?? (request => Http.SendAsync(request));

    private static string Key(string name) =>
        $"export.{LocalDataScope.ScopeIdFor(SupabaseService.Shared.CurrentUser?.Id)}.{name}";

    public bool IsConnected(Destination destination) => destination == Destination.Slack
        ? CredentialService.Exists(Key("slack.webhook"))
        : CredentialService.Exists(Key("notion.secret")) && CredentialService.Exists(Key("notion.page"));

    /// <returns>An error message, or null when connected.</returns>
    public string? ConnectSlack(string webhookUrl)
    {
        var url = webhookUrl.Trim();
        if (!CoreMethods.IsValidSlackWebhookUrl(url)) return "That isn't a Slack incoming-webhook URL. It starts with https://hooks.slack.com/.";
        return CredentialService.Save(Key("slack.webhook"), url) ? null : "Couldn't save to Credential Manager.";
    }

    public string? ConnectNotion(string secret, string page)
    {
        if (string.IsNullOrWhiteSpace(secret)) return "Paste your Notion integration secret.";
        if (CoreMethods.NormalizeNotionPageId(page) is not { } pageId) return "Paste the Notion page link or its 32-character ID.";
        return CredentialService.Save(Key("notion.secret"), secret.Trim()) && CredentialService.Save(Key("notion.page"), pageId)
            ? null : "Couldn't save to Credential Manager.";
    }

    public void Disconnect(Destination destination)
    {
        if (destination == Destination.Slack) { CredentialService.Delete(Key("slack.webhook")); return; }
        CredentialService.Delete(Key("notion.secret"));
        CredentialService.Delete(Key("notion.page"));
    }

    internal static CoreMeetingNotesExport Export(MeetingRecap recap, string title, DateTime startedAt, double durationMinutes) =>
        new(
            title: title,
            dateLabel: startedAt.ToLocalTime().ToString("d MMM yyyy, HH:mm"),
            durationMinutes: (uint)Math.Max(0, Math.Round(durationMinutes)),
            summary: recap.Summary.Select(x => x.ReviewedText).ToList(),
            decisions: recap.Decisions.Select(x => x.ReviewedText).ToList(),
            actions: recap.Actions.Select(x => new CoreExportActionItem(
                text: x.ReviewedText,
                owner: x.Review?.Owner ?? x.Owner ?? "",
                due: x.Review?.Due ?? x.Due ?? "",
                completed: x.Review?.Completed == true)).ToList(),
            openQuestions: recap.OpenQuestions.Select(x => x.ReviewedText).ToList(),
            followUp: recap.FollowUpDraft is { } draft ? FollowUpEmail.Compose(draft).Body : null);

    internal static HttpRequestMessage? Request(Destination destination, CoreMeetingNotesExport export, string secret, string target)
    {
        if (destination == Destination.Slack)
        {
            if (!CoreMethods.IsValidSlackWebhookUrl(target)) return null;
            return new HttpRequestMessage(HttpMethod.Post, target)
            {
                Content = new StringContent(CoreMethods.BuildSlackNotesPayload(export), Encoding.UTF8, "application/json"),
            };
        }
        var request = new HttpRequestMessage(HttpMethod.Post, "https://api.notion.com/v1/pages")
        {
            Content = new StringContent(CoreMethods.BuildNotionPagePayload(export, target), Encoding.UTF8, "application/json"),
        };
        request.Headers.TryAddWithoutValidation("Authorization", $"Bearer {secret}");
        request.Headers.TryAddWithoutValidation("Notion-Version", CoreMethods.NotionApiVersion());
        return request;
    }

    /// <returns>(error, Notion page URL).</returns>
    public async Task<(string? Error, string? PageUrl)> SendAsync(CoreMeetingNotesExport export, Destination destination)
    {
        HttpRequestMessage? request = destination == Destination.Slack
            ? CredentialService.Read(Key("slack.webhook")) is { } hook ? Request(destination, export, "", hook) : null
            : CredentialService.Read(Key("notion.secret")) is { } secret && CredentialService.Read(Key("notion.page")) is { } page
                ? Request(destination, export, secret, page) : null;
        if (request is null) return ("Connect this destination first.", null);
        try
        {
            using var response = await _send(request);
            var body = await response.Content.ReadAsStringAsync();
            if (!response.IsSuccessStatusCode)
            {
                var detail = ErrorDetail(body);
                var status = (int)response.StatusCode;
                return (status is 401 or 403 or 404
                    ? $"{(detail.Length == 0 ? "Access was refused" : detail)}. Check the secret, and that the page is shared with your integration."
                    : $"The service refused the notes ({status}). {detail}", null);
            }
            if (destination == Destination.Notion)
            {
                using var doc = JsonDocument.Parse(body);
                if (doc.RootElement.TryGetProperty("url", out var url)) return (null, url.GetString());
            }
            return (null, null);
        }
        catch (Exception ex)
        {
            return ($"Couldn't reach the service: {ex.Message}", null);
        }
    }

    internal static string ErrorDetail(string body)
    {
        try
        {
            using var doc = JsonDocument.Parse(body);
            if (doc.RootElement.TryGetProperty("message", out var message) && message.GetString() is { } text)
                return text.Length > 160 ? text[..160] : text;
        }
        catch (JsonException) { }
        return body.Length > 160 ? body[..160] : body;
    }
}

/// <summary>
/// Full-text search over saved meetings (macOS MeetingSearchService). Ranking is
/// the shared core's BM25 index; meetings are read once and re-read when changed.
/// </summary>
internal sealed class MeetingSearchService
{
    public static readonly MeetingSearchService Shared = new();

    private readonly CoreMeetingSearchIndex _index = new();
    private readonly Dictionary<Guid, string> _indexed = [];
    private readonly object _gate = new();

    /// <summary>A cheap change key: a meeting re-indexes when it changes.</summary>
    private static string Fingerprint(MeetingSession s) =>
        $"{s.Turns.Count}:{s.Report?.Recap?.GeneratedAt?.Ticks}:{s.Report?.Recap?.FollowUpDraft?.Length}:{s.Report?.Recap?.Title}:{s.EndedAt?.Ticks}";

    public void Refresh(IReadOnlyList<MeetingSession> sessions)
    {
        lock (_gate)
        {
            var live = sessions.Select(s => s.Id).ToHashSet();
            foreach (var id in _indexed.Keys.Where(id => !live.Contains(id)).ToList())
            {
                _index.Remove(id.ToString());
                _indexed.Remove(id);
            }
            foreach (var session in sessions)
            {
                var key = Fingerprint(session);
                if (_indexed.TryGetValue(session.Id, out var known) && known == key) continue;
                _index.Upsert(Document(session, SessionHistoryTitle(session)));
                _indexed[session.Id] = key;
            }
        }
    }

    public List<CoreMeetingSearchHit> Search(string query, uint limit = 200)
    {
        lock (_gate) { return _index.Search(query, limit); }
    }

    private static string SessionHistoryTitle(MeetingSession s) =>
        s.Report?.Recap?.Title is { Length: > 0 } title ? title : s.ProfileName;

    internal static CoreMeetingSearchDocument Document(MeetingSession session, string title)
    {
        var passages = new List<CoreMeetingSearchPassage>
        {
            new(field: CoreMeetingSearchField.Title, text: title, speaker: null, offsetSeconds: null),
        };
        if (!string.IsNullOrWhiteSpace(session.ProfileName))
            passages.Add(new(field: CoreMeetingSearchField.Title, text: session.ProfileName, speaker: null, offsetSeconds: null));
        if (session.Report?.Recap is { } recap)
        {
            foreach (var (_, items) in recap.Sections)
                foreach (var item in items)
                    passages.Add(new(field: CoreMeetingSearchField.Notes, text: item.ReviewedText, speaker: null, offsetSeconds: item.Seconds));
            if (recap.FollowUpDraft is { } draft)
                passages.Add(new(field: CoreMeetingSearchField.Notes, text: draft, speaker: null, offsetSeconds: null));
        }
        var start = session.Turns.FirstOrDefault()?.Timestamp ?? session.StartedAt;
        foreach (var turn in session.Turns.Where(t => t.Speaker != "ai" && !string.IsNullOrWhiteSpace(t.Text)))
        {
            passages.Add(new(
                field: CoreMeetingSearchField.Transcript,
                text: turn.Text.Trim(),
                speaker: turn.DisplaySpeaker,
                offsetSeconds: Math.Max(0, (turn.Timestamp - start).TotalSeconds)));
        }
        return new CoreMeetingSearchDocument(meetingId: session.Id.ToString(), passages: passages);
    }

    /// <summary>"Speaker · 4:12 — …the budget was approved…" (macOS HistoryFormat.searchSnippet).</summary>
    internal static string Snippet(CoreMeetingSearchHit hit)
    {
        var prefix = new List<string>();
        if (!string.IsNullOrEmpty(hit.speaker)) prefix.Add(hit.speaker);
        if (hit.field == CoreMeetingSearchField.Transcript && hit.offsetSeconds is { } offset)
        {
            var value = (int)Math.Max(0, offset);
            prefix.Add($"{value / 60}:{value % 60:00}");
        }
        return prefix.Count == 0 ? hit.snippet : string.Join(" · ", prefix) + " — " + hit.snippet;
    }
}
