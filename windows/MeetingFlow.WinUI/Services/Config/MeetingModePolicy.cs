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
