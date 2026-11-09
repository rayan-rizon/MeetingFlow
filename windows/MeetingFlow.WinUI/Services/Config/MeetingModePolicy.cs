using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Serialization;

namespace MeetingFlow.WinUI.Services;

public sealed class MeetingContextData
{
    public string Goal { get; set; } = "";
    public string Agenda { get; set; } = "";
    public string Reference { get; set; } = "";
    public string Boundaries { get; set; } = "";

    // The line a calendar Start writes into Reference facts. That field is the one place outside
    // interviews where the user can read and edit a meeting's facts, and the fixed label lets the
    // next Start find and replace the line without touching their own notes (macOS parity:
    // MeetingContext.otherPartyCompany).
    private const string OtherPartyCompanyLabel = "Other party's company: ";
    private const int FieldLimit = 400;

    /// <summary>The company a calendar event named for this meeting, if Start put one in Reference facts.</summary>
    public string? OtherPartyCompany()
    {
        foreach (var line in Reference.Split('\n'))
        {
            if (!line.StartsWith(OtherPartyCompanyLabel, StringComparison.Ordinal)) continue;
            var name = line[OtherPartyCompanyLabel.Length..].Trim();
            return name.Length == 0 ? null : name;
        }
        return null;
    }

    /// <summary>
    /// Replaces the calendar's company line (null removes it), first so the prompt's 400-character cut
    /// of the field keeps it, and leaves the user's other lines as they are.
    /// </summary>
    public void SetOtherPartyCompany(string? company)
    {
        var lines = Reference.Length == 0
            ? new List<string>()
            : Reference.Split('\n').Where(l => !l.StartsWith(OtherPartyCompanyLabel, StringComparison.Ordinal)).ToList();
        var name = (company ?? "").Trim();
        if (name.Length > 0)
            lines.Insert(0, OtherPartyCompanyLabel + name[..Math.Min(AppConfig.PromptCompanyNameMaxCharacters, name.Length)]);
        var joined = string.Join("\n", lines);
        Reference = joined[..Math.Min(FieldLimit, joined.Length)];
    }

    // The line Resume writes into Reference facts: what the last meeting with this person or company
    // settled. Labelled like the company line so the next Resume replaces it and the user's own notes
    // stay (macOS parity: MeetingContext.lastMeeting).
    private const string LastMeetingLabel = "Last meeting: ";

    public string? LastMeeting()
    {
        foreach (var line in Reference.Split('\n'))
        {
            if (!line.StartsWith(LastMeetingLabel, StringComparison.Ordinal)) continue;
            var note = line[LastMeetingLabel.Length..].Trim();
            return note.Length == 0 ? null : note;
        }
        return null;
    }

    /// <summary>
    /// Replaces the last-meeting line (null removes it). It goes right after the company line, so the
    /// prompt's 400-character cut of the field keeps both before the user's own lines, and it is capped
    /// so it can never push the company out.
    /// </summary>
    public void SetLastMeeting(string? note)
    {
        var lines = Reference.Length == 0
            ? new List<string>()
            : Reference.Split('\n').Where(l => !l.StartsWith(LastMeetingLabel, StringComparison.Ordinal)).ToList();
        var text = (note ?? "").Trim().Replace("\n", " ");
        if (text.Length > 0)
        {
            var at = lines.Count > 0 && lines[0].StartsWith(OtherPartyCompanyLabel, StringComparison.Ordinal) ? 1 : 0;
            lines.Insert(at, LastMeetingLabel + text[..Math.Min(MeetingResume.NoteLimit, text.Length)]);
        }
        var joined = string.Join("\n", lines);
        Reference = joined[..Math.Min(FieldLimit, joined.Length)];
    }

    [JsonIgnore]
    public string PromptText => string.Join("\n", new[] { ("Goal", Goal), ("Agenda", Agenda), ("Reference facts", Reference), ("Constraints", Boundaries) }
        .Where(p => !string.IsNullOrWhiteSpace(p.Item2))
        .Select(p => $"{p.Item1}: {p.Item2[..Math.Min(400, p.Item2.Length)]}"));
}

/// <summary>UI policy over the canonical picker labels; it does not require the native core.</summary>
public static class MeetingModePolicy
{
    public static string ContextFingerprint(string context) => Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(context)));
    public static bool IsInterview(string? type) => string.Equals(type?.Trim(), "Interview", StringComparison.OrdinalIgnoreCase);
    /// <summary>
    /// The company to boost in live transcription. The other side's company is said aloud wherever the
    /// calendar put it; in an interview the Target Company is the one that counts, whatever an earlier
    /// call left in the meeting context.
    /// </summary>
    public static string KeytermCompany(string? type, string? companyName, MeetingContextData? context) =>
        IsInterview(type) ? companyName ?? "" : context?.OtherPartyCompany() ?? companyName ?? "";
    public static bool IsClient(string? type) => type is "Client / Support Call" or "Sales / Client Meeting" or "Customer Support / Success";
    public static bool IsPresentation(string? type) => type is "Presentation / Workshop" or "Presentation/Speech" or "Training / Workshop";
    public static string ContextTitle(string type) => IsClient(type) ? "Client context" : IsPresentation(type) ? "Presentation context"
        : type == "Brainstorming / Ideation" ? "Ideas and constraints" : "Meeting context";
    public static string GoalPlaceholder(string type) => IsClient(type) ? "e.g. Agree the project scope and next step"
        : IsPresentation(type) ? "e.g. Explain the proposal and answer audience questions"
        : type == "Brainstorming / Ideation" ? "e.g. Choose three ideas for the next experiment" : "What should this conversation achieve?";
    public static string ReferencePlaceholder(string type) => IsClient(type) ? "Proposal, agreed pricing, scope and client facts…"
        : IsPresentation(type) ? "Slide notes, audience background and supporting facts…" : "Project status, previous decisions and relevant facts…";
    public static IReadOnlyList<MeetingAction> Actions(string type) => IsInterview(type) ?
        [new("clarify", "Clarify"), new("shorter", "Shorter"), new("giveExample", "Add example"), new("moreTechnical", "More technical"), new("strongerResult", "Stronger result")] : IsClient(type) ?
        [new("clarify", "Clarify"), new("shorter", "Shorter"), new("discovery", "Ask a question"), new("handleObjection", "Handle objection"), new("nextStep", "Next step")] : IsPresentation(type) ?
        [new("clarify", "Clarify"), new("shorter", "Shorter"), new("giveExample", "Add example"), new("recap", "Recent recap"), new("nextStep", "Next step")] :
        // Small talk has no decisions or action items to extract (macOS parity).
        IsCasual(type) ?
        [new("clarify", "Clarify"), new("shorter", "Shorter"), new("discovery", "Ask a question"), new("recap", "Recent recap")] :
        [new("clarify", "Clarify"), new("shorter", "Shorter"), new("recap", "Recent recap"), new("decision", "Decision"), new("action", "Action item")];
    // Settings labels over the persisted (synced) values, macOS parity: "Friendly & Casual"
    // shows as Natural and carries the conversational delivery the retired Natural tone
    // switch used to set; Length reads Short / Medium / Long.
    private static readonly (string Value, string Label)[] Tones =
        [("Friendly & Casual", "Natural"), ("Balanced", "Balanced"), ("Formal & Professional", "Formal"),
         ("Highly Technical", "Technical"), ("Executive/Strategic", "Executive")];
    private static readonly (string Value, string Label)[] Lengths =
        [("Concise & Direct", "Short"), ("Detailed & Thorough", "Medium"), ("Comprehensive", "Long")];
    public static IReadOnlyList<string> ToneLabels { get; } = Tones.Select(t => t.Label).ToArray();
    public static IReadOnlyList<string> LengthLabels { get; } = Lengths.Select(t => t.Label).ToArray();
    public static string ToneLabel(string? value) => value switch
    {
        "Casual" or "Friendly & Casual" => "Natural", "Formal" or "Formal & Professional" => "Formal",
        "Technical" or "Highly Technical" => "Technical", "Executive" or "Executive/Strategic" => "Executive", _ => "Balanced",
    };
    public static string ToneValue(string? label) => Tones.FirstOrDefault(t => t.Label == label).Value ?? "Balanced";
    public static string LengthLabel(string? value) => value switch
    {
        "Detailed" or "Detailed & Thorough" => "Medium", "Comprehensive" => "Long", _ => "Short",
    };
    public static string LengthValue(string? label) => Lengths.FirstOrDefault(t => t.Label == label).Value ?? "Detailed & Thorough";
    /// <summary>Natural speech is the casual tone's delivery; every other tone follows itself.</summary>
    public static string DeliveryForTone(string? tone) => ToneLabel(tone) == "Natural" ? "Conversational" : "Follow tone";
    public static bool IsCasual(string? type) => type is "Casual Conversation" or "Networking Event";
}

public sealed record MeetingAction(string Key, string Label);

/// <summary>
/// Resuming a saved meeting, or starting again with the same client or company: the saved notes
/// become one "Last meeting:" line in the meeting context, then the usual start check opens. The
/// transcript is not carried over, so a long history can never crowd out what is said now
/// (macOS parity: MeetingResume).
/// </summary>
public static class MeetingResume
{
    /// <summary>Characters of the note itself, label excluded.</summary>
    public const int NoteLimit = 220;

    /// <summary>"Nov 6: Scope review. Pricing agreed." Null when the meeting left nothing to carry.</summary>
    public static string? Note(DateTime date, string? title, IEnumerable<string> summary)
    {
        var parts = new List<string>();
        var name = (title ?? "").Trim();
        if (name.Length > 0) parts.Add(Sentence(name));
        foreach (var item in summary)
        {
            var clean = (item ?? "").Trim();
            if (clean.Length > 0) parts.Add(Sentence(clean));
        }
        if (parts.Count == 0) return null;
        var full = date.ToString("MMM d", System.Globalization.CultureInfo.InvariantCulture) + ": " + string.Join(" ", parts);
        if (full.Length <= NoteLimit) return full;
        var cut = full[..(NoteLimit - 1)];
        var space = cut.LastIndexOf(' ');
        if (space >= 0) cut = cut[..space];
        return cut.TrimEnd() + "…";
    }

    /// <summary>
    /// Applies a resumed meeting to the profile in place; returns whether anything changed. An interview
    /// has no meeting-context block (its résumé and job post already carry over), so it is left as it is.
    /// </summary>
    public static bool Apply(string meetingType, string? note, UserProfileModel profile)
    {
        var changed = false;
        if (profile.MeetingType != meetingType) { profile.MeetingType = meetingType; changed = true; }
        if (MeetingModePolicy.IsInterview(profile.MeetingType)) return changed;
        var context = profile.MeetingContext ?? new MeetingContextData();
        var before = context.Reference;
        context.SetLastMeeting(note);
        if (context.Reference != before)
        {
            profile.MeetingContext = context;
            changed = true;
        }
        return changed;
    }

    /// <summary>
    /// Applies a new meeting with the same client or company to the profile in place; returns whether
    /// anything changed. The same kind of meeting, the same company, the last meeting's notes as
    /// context; the transcript is not carried over (that is what Resume is for).
    /// </summary>
    public static bool ApplyStartAgain(string meetingType, string? company, string? note, UserProfileModel profile)
    {
        var changed = false;
        if (profile.MeetingType != meetingType) { profile.MeetingType = meetingType; changed = true; }
        var name = (company ?? "").Trim();
        if (MeetingModePolicy.IsInterview(profile.MeetingType))
        {
            // An interview's company is its Target Company; the résumé and job post stay.
            if (name.Length > 0 && profile.CompanyName != name) { profile.CompanyName = name; changed = true; }
            return changed;
        }
        // Outside interviews the company lives in the meeting context. An unknown one clears the last
        // meeting's, so it cannot ride along into a different meeting.
        var context = profile.MeetingContext ?? new MeetingContextData();
        var before = context.Reference;
        context.SetOtherPartyCompany(name.Length == 0 ? null : name);
        context.SetLastMeeting(note);
        if (context.Reference != before)
        {
            profile.MeetingContext = context;
            changed = true;
        }
        return changed;
    }

    /// <summary>"Start Again with Acme", or just "Start Again".</summary>
    public static string StartAgainTitle(string? company)
    {
        var name = (company ?? "").Trim();
        return name.Length == 0 ? "Start Again" : $"Start Again with {name}";
    }

    /// <summary>Human turns put back on screen and in the AI's context when a meeting is resumed: the last ones only.</summary>
    public const int HumanTurnLimit = 80;

    /// <summary>How long a Resume waits for its meeting to start (the user may close the start check).</summary>
    public static readonly TimeSpan RequestLifetime = TimeSpan.FromMinutes(10);

    public static bool IsStale(DateTime queuedAtUtc, DateTime nowUtc) => nowUtc - queuedAtUtc > RequestLifetime;

    /// <summary>The last human turns in spoken order; answers ("ai") are not put back in front of the model.</summary>
    public static List<T> LastHumanTurns<T>(IEnumerable<T> turns, Func<T, string> speaker, int limit = HumanTurnLimit) =>
        turns.Where(t => speaker(t) is "candidate" or "interviewer").TakeLast(limit).ToList();

    private static string Sentence(string text) => ".!?…".Contains(text[^1]) ? text : text + ".";
}

/// <summary>
/// How a saved meeting is named: what it was about when there are notes, else what kind of meeting
/// it was and who it was with (macOS parity: MeetingTitle).
/// </summary>
public static class MeetingTitle
{
    /// <summary>The short name history uses for a kind of meeting. A null type is a session saved before the type was recorded: an interview.</summary>
    public static string Label(string? type)
    {
        if (type is null || MeetingModePolicy.IsInterview(type)) return "Interview";
        if (MeetingModePolicy.IsClient(type)) return "Client call";
        if (MeetingModePolicy.IsPresentation(type)) return "Presentation";
        return type switch
        {
            "Casual Conversation" or "Networking Event" => "Conversation",
            "Brainstorming / Ideation" => "Brainstorm",
            "Business Meeting" or "Team Sync / Standup" or "1:1 Meeting" or "Project Planning" => "Team meeting",
            _ => "Meeting",
        };
    }

    /// <summary>"Client call · Acme", or just "Client call".</summary>
    public static string Context(string? type, string? company)
    {
        var name = (company ?? "").Trim();
        return name.Length == 0 ? Label(type) : $"{Label(type)} · {name}";
    }

    /// <summary>The notes' title when notes exist; a title saved before that (the first sentence) is not a topic and is not shown.</summary>
    public static string Display(string? notesTitle, bool hasNotes, string? type, string? company) =>
        hasNotes && !string.IsNullOrEmpty(notesTitle) ? notesTitle : Context(type, company);

    /// <summary>An interview's target company, else the other party the calendar named; null when neither is known.</summary>
    public static string? Company(string? type, string? companyName, MeetingContextData? context)
    {
        var name = (MeetingModePolicy.IsInterview(type) ? companyName : context?.OtherPartyCompany() ?? "")?.Trim();
        return string.IsNullOrEmpty(name) ? null : name;
    }
}
