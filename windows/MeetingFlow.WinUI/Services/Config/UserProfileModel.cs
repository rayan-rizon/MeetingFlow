using System;
using System.Linq;

namespace MeetingFlow.WinUI.Services;

public class UserProfileModel
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string ProfileName { get; set; } = "Default Profile";
    public string Industry { get; set; } = "Tech";
    public string Role { get; set; } = "Software Engineer";
    public string ExperienceLevel { get; set; } = "Mid-Level";
    public string MeetingType { get; set; } = "Interview";
    public string Tone { get; set; } = "Balanced";
    public string ResponseLength { get; set; } = "Detailed";
    [System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull)]
    public AnswerPreferenceSettings? AnswerPreferences { get; set; }
    [System.Text.Json.Serialization.JsonIgnore]
    public string AnswerFormat { get => AnswerPreferences?.Format ?? "Full answer"; set { AnswerPreferences ??= new(); AnswerPreferences.Format = value; } }
    [System.Text.Json.Serialization.JsonIgnore]
    public string AnswerDelivery { get => AnswerPreferences?.Delivery ?? "Follow tone"; set { AnswerPreferences ??= new(); AnswerPreferences.Delivery = value; } }
    [System.Text.Json.Serialization.JsonIgnore]
    public string AnswerContextScope { get => AnswerPreferences?.ContextScope ?? "Conversation"; set { AnswerPreferences ??= new(); AnswerPreferences.ContextScope = value; } }
    [System.Text.Json.Serialization.JsonIgnore]
    public string AnswerMissingDetails { get => AnswerPreferences?.MissingDetails ?? "Editable cues"; set { AnswerPreferences ??= new(); AnswerPreferences.MissingDetails = value; } }
    public bool UseBulletPoints { get; set; } = true;
    public bool SimpleLanguage { get; set; } = false;
    public string ExtraContext { get; set; } = "";
    public string ResumeText { get; set; } = "";
    public string CompanyName { get; set; } = "";
    public string JobDescription { get; set; } = "";
    public string JobPostURL { get; set; } = "";
    public string InterviewLanguage { get; set; } = "en";
    public MeetingContextData? MeetingContext { get; set; }
    /// <summary>Facts entered before a meeting so answers need no «your …» cue (macOS parity).
    /// Omitted from JSON while empty, so profiles without it keep their sync identity.</summary>
    [System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull)]
    public QuickFactsData? QuickFacts { get; set; }
    // Quick facts come first so the 2,000-character instruction cap keeps them.
    [System.Text.Json.Serialization.JsonIgnore]
    public string EffectiveExtraContext => uniffi.meeting_flow_core.MeetingFlowCoreMethods.ProfileAnswerContext(
        MeetingContext?.PromptText ?? "",
        string.Join("\n\n", new[] { QuickFacts?.PromptText ?? "", ExtraContext }.Where(t => t.Length > 0)),
        MeetingModePolicy.IsInterview(MeetingType));

    /// <summary>
    /// The profile a scope starts with when it has none saved. Its ID is derived
    /// from the scope instead of random: the server counts saved profiles by the
    /// ID each request carries, and an unsaved default used to get a new random
    /// ID on every launch, so a one-profile plan was refused AI answers
    /// ("Saved profile limit reached") after the first restart.
    /// </summary>
    public static UserProfileModel CreateDefaultForScope(string scopeId)
    {
        var profile = CreateDefault();
        profile.Id = DefaultProfileId(scopeId);
        return profile;
    }

    /// <summary>A name-based (version 5 layout) GUID for the scope's default profile.</summary>
    public static Guid DefaultProfileId(string scopeId)
    {
        var bytes = System.Security.Cryptography.SHA256.HashData(
            System.Text.Encoding.UTF8.GetBytes($"meetingflow.default-profile:{scopeId}"));
        bytes[6] = (byte)((bytes[6] & 0x0F) | 0x50);
        bytes[8] = (byte)((bytes[8] & 0x3F) | 0x80);
        // Parse from hex so the textual form (what the proxy validates) keeps the
        // version and variant nibbles where RFC 9562 puts them.
        return Guid.ParseExact(Convert.ToHexString(bytes, 0, 16), "N");
    }

    public static UserProfileModel CreateDefault() => new()
    {
        ProfileName = "Default Profile",
        Industry = "Tech",
        Role = "Software Engineer",
        ExperienceLevel = "Mid-Level",
        MeetingType = "Interview",
        Tone = "Balanced",
        ResponseLength = "Detailed",
        UseBulletPoints = true,
        InterviewLanguage = "en"
    };
}

public sealed class QuickFactsData
{
    public const int FieldLimit = 120;
    public string Name { get; set; } = "";
    public string CurrentRole { get; set; } = "";
    public string Location { get; set; } = "";
    public string NoticePeriod { get; set; } = "";
    public string SalaryExpectation { get; set; } = "";
    public string Interests { get; set; } = "";

    [System.Text.Json.Serialization.JsonIgnore]
    public bool IsEmpty => PromptText.Length == 0;

    /// <summary>Exact facts for the prompt, labelled so a figure keeps its meaning (macOS QuickFacts.promptText).</summary>
    [System.Text.Json.Serialization.JsonIgnore]
    public string PromptText
    {
        get
        {
            var lines = new[] { ("Name", Name), ("Current role and employer", CurrentRole), ("Location", Location),
                    ("Notice period", NoticePeriod), ("Salary expectation", SalaryExpectation), ("Interests outside work", Interests) }
                .Select(p => (p.Item1, Value: (p.Item2 ?? "").Trim()))
                .Where(p => p.Value.Length > 0)
                .Select(p => $"{p.Item1}: {p.Value[..System.Math.Min(FieldLimit, p.Value.Length)]}")
                .ToList();
            return lines.Count == 0 ? "" : "QUICK FACTS ABOUT YOU (exact; use them as stated):\n" + string.Join("\n", lines);
        }
    }
}

public sealed class AnswerPreferenceSettings
{
    public string Format { get; set; } = "Full answer";
    public string Delivery { get; set; } = "Follow tone";
    public string ContextScope { get; set; } = "Conversation";
    public string MissingDetails { get; set; } = "Editable cues";
}
