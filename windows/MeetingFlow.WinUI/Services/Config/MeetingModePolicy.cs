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
        [new("shorter", "Shorter"), new("giveExample", "Add example"), new("moreTechnical", "More technical"), new("strongerResult", "Stronger result"), new("clarify", "Clarify")] : IsClient(type) ?
        [new("shorter", "Shorter"), new("discovery", "Ask a question"), new("handleObjection", "Handle objection"), new("nextStep", "Next step"), new("clarify", "Clarify")] : IsPresentation(type) ?
        [new("shorter", "Shorter"), new("giveExample", "Add example"), new("clarify", "Clarify"), new("recap", "Recent recap"), new("nextStep", "Next step")] :
        [new("shorter", "Shorter"), new("recap", "Recent recap"), new("decision", "Decision"), new("action", "Action item"), new("clarify", "Clarify")];
}

public sealed record MeetingAction(string Key, string Label);
