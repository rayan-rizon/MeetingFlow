using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Serialization;
using uniffi.meeting_flow_core;

namespace MeetingFlow.WinUI.Models;

public sealed record MeetingActionReview(string Text, string Owner, string Due, bool Completed = false);

public sealed record MeetingRecapEntry
{
    public string? SourceId { get; init; }
    public MeetingActionReview? Review { get; init; }
    [JsonIgnore] public string Id => $"{SourceId ?? Source.ToString()}:{Quote}:{Text}";
    [JsonIgnore] public string ReviewedText => Review?.Text ?? Text;
    [JsonIgnore] public string ReviewedOwner => DisplayValue(Review?.Owner ?? Owner, "Not assigned");
    [JsonIgnore] public string ReviewedDue => DisplayValue(Review?.Due ?? Due, "Not specified");
    private static string DisplayValue(string? value, string fallback) => string.IsNullOrWhiteSpace(value) ? fallback : value.Trim();
    public string Text { get; init; } = "";
    public int Source { get; init; } = -1;
    public string Quote { get; init; } = "";
    public string? Owner { get; init; }
    public string? Due { get; init; }
    public double Seconds { get; init; }
    [JsonIgnore]
    public string TimeLabel => $"{(int)Math.Max(0, Seconds) / 60}:{(int)Math.Max(0, Seconds) % 60:00}";
}

public sealed record MeetingRecap
{
    /// A short name for the meeting, shown as its title in history. A label, not a claim.
    public string? Title { get; init; }
    public List<MeetingRecapEntry> Summary { get; init; } = [];
    public List<MeetingRecapEntry> Decisions { get; init; } = [];
    public List<MeetingRecapEntry> Actions { get; init; } = [];
    public List<MeetingRecapEntry> OpenQuestions { get; init; } = [];
    public bool? IsPartial { get; init; }
    public int? OmittedItemCount { get; init; }
    public string? FollowUpDraft { get; init; }
    public string? SourceFingerprint { get; init; }
    public DateTime? GeneratedAt { get; init; }
    public bool NeedsUpdate(IReadOnlyList<RecapSource> turns) => SourceFingerprint != MeetingRecapBuilder.SourceFingerprint(turns);
    public MeetingRecap PreservingReviews(MeetingRecap? previous) {
        if (previous is null) return this;
        var reviewed = previous.Actions.Where(x => x.Review != null).ToArray();
        var used = new HashSet<string>();
        var actions = Actions.Select(item => {
            var anchored = reviewed.Where(x => x.SourceId != null && x.SourceId == item.SourceId && x.Quote == item.Quote).ToArray();
            bool uniqueAnchor = anchored.Length == 1 && Actions.Count(x => x.SourceId == item.SourceId && x.Quote == item.Quote) == 1;
            var old = reviewed.FirstOrDefault(x => x.Id == item.Id) ?? (uniqueAnchor ? anchored[0] : null);
            return old != null && used.Add(old.Id) ? item with { Review = old.Review } : item;
        }).ToList();
        actions.AddRange(reviewed.Where(x => !used.Contains(x.Id)));
        return this with { Actions = actions, FollowUpDraft = previous.FollowUpDraft };
    }
    [JsonIgnore] public int ReviewedActionCount => Actions.Count(x => x.Review != null);
    [JsonIgnore] public int CompletedActionCount => Actions.Count(x => x.Review?.Completed == true);
    [JsonIgnore] public string SuggestedFollowUp {
        get {
            var lines = new List<string> { "Hi everyone,", "", "Here is the meeting follow-up for review." };
            if (Decisions.Count > 0) { lines.AddRange(["", "Decisions:"]); lines.AddRange(Decisions.Select(x => "• " + x.Text)); }
            var reviewed = Actions.Where(x => x.Review is not null).ToArray();
            if (reviewed.Length > 0) { lines.AddRange(["", "Action items:"]); lines.AddRange(reviewed.Select(x => $"• {x.ReviewedText} — {x.ReviewedOwner}; due: {x.ReviewedDue}{(x.Review?.Completed == true ? " [Completed]" : "")}")); }
            if (OpenQuestions.Count > 0) { lines.AddRange(["", "Open questions:"]); lines.AddRange(OpenQuestions.Select(x => "• " + x.Text)); }
            lines.AddRange(["", "Please reply with any corrections."]);
            return string.Join("\n", lines);
        }
    }
    [JsonIgnore]
    public IEnumerable<(string Title, List<MeetingRecapEntry> Items)> Sections =>
        [("Summary", Summary), ("Decisions", Decisions), ("Action items", Actions), ("Open questions", OpenQuestions)];
    [JsonIgnore]
    public string PlainText => (IsPartial == true ? "Based on captured excerpts; review the full transcript for other commitments.\n\n" : "") + string.Join("\n\n", Sections.Select(section => section.Title + "\n" +
        (section.Items.Count == 0 ? "None captured." : string.Join("\n", section.Items.Select(item =>
            $"• {item.ReviewedText}" + (section.Title == "Action items" ? $"\n  Owner: {item.ReviewedOwner} · Due: {item.ReviewedDue}{(item.Review?.Completed == true ? " · Completed" : "")}" : "") + $"\n  {item.TimeLabel} · “{item.Quote}”")))));
}

public sealed record RecapSource(string Text, string Speaker, DateTime Timestamp, string? Id = null, string? DisplayName = null);

/// <summary>
/// The recap's prompt and checks are the shared core's (<c>meeting_recap.rs</c>),
/// the same functions macOS calls; this adapts the turns and builds the recap
/// model from what the core kept.
/// </summary>
public static class MeetingRecapBuilder
{
    public static string SourceFingerprint(IReadOnlyList<RecapSource> turns) =>
        MeetingFlowCoreMethods.MeetingRecapFingerprint(CoreTurns(turns));

    public static string Prompt(IReadOnlyList<RecapSource> turns, string language) =>
        MeetingFlowCoreMethods.MeetingRecapPrompt(CoreTurns(turns), language);

    /// <summary>
    /// The validated recap. A reply that is not the recap JSON shape throws
    /// <see cref="JsonException"/>, never an empty recap.
    /// </summary>
    public static MeetingRecap Parse(string text, IReadOnlyList<RecapSource> turns, DateTime startedAt)
    {
        ParsedMeetingRecap parsed;
        try
        {
            parsed = MeetingFlowCoreMethods.ParseMeetingRecap(text, CoreTurns(turns), Seconds(startedAt));
        }
        catch (MeetingRecapException error)
        {
            throw new JsonException(error.Message, error);
        }
        // Reviews and the follow-up draft are the user's; nothing generated sets them.
        return new MeetingRecap
        {
            Title = parsed.title,
            Summary = parsed.summary.Select(Entry).ToList(),
            Decisions = parsed.decisions.Select(Entry).ToList(),
            Actions = parsed.actions.Select(Entry).ToList(),
            OpenQuestions = parsed.openQuestions.Select(Entry).ToList(),
            IsPartial = parsed.isPartial,
            OmittedItemCount = (int)parsed.omittedItemCount,
            SourceFingerprint = parsed.sourceFingerprint,
            GeneratedAt = DateTime.UtcNow,
        };
    }

    private static List<RecapTurn> CoreTurns(IReadOnlyList<RecapSource> turns) => turns
        .Select(turn => new RecapTurn(
            @id: turn.Id, @text: turn.Text, @speaker: turn.Speaker,
            @displaySpeaker: turn.DisplayName ?? (turn.Speaker == "candidate" ? "You" : "Speaker"),
            @timeS: Seconds(turn.Timestamp)))
        .ToList();

    private static MeetingRecapEntry Entry(RecapEntry item) => new()
    {
        Text = item.text, Source = (int)item.source, Quote = item.quote, Owner = item.owner, Due = item.due,
        Seconds = item.seconds, SourceId = item.sourceId,
    };

    private static double Seconds(DateTime time) => time.Ticks / (double)TimeSpan.TicksPerSecond;
}
