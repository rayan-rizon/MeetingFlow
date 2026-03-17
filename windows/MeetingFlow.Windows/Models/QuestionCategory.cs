namespace MeetingFlow.Windows.Models;

/// <summary>
/// Categorization of interview question types for tailored prompt engineering.
/// Maps to macOS QuestionCategory enum for cross-platform consistency.
/// </summary>
public enum QuestionCategory
{
    Behavioral,      // "Tell me about a time..."
    Technical,       // "How does X work?"
    Situational,     // "What would you do if..."
    Competency,      // "What are your strengths?"
    RolePlay,        // Scenario-based
    SmallTalk,       // Introductory / closing
    CaseStudy,       // "Let's work through a scenario..."
    SystemDesign,    // "Design a system that..."
    CultureFit,      // "How would your coworkers describe you?"
    Unknown          // Fallback
}

public static class QuestionCategoryExtensions
{
    public static string DisplayName(this QuestionCategory category) => category switch
    {
        QuestionCategory.Behavioral => "Behavioral",
        QuestionCategory.Technical => "Technical",
        QuestionCategory.Situational => "Situational",
        QuestionCategory.Competency => "Competency",
        QuestionCategory.RolePlay => "Role-play",
        QuestionCategory.SmallTalk => "Small Talk",
        QuestionCategory.CaseStudy => "Case Study",
        QuestionCategory.SystemDesign => "System Design",
        QuestionCategory.CultureFit => "Culture Fit",
        _ => "General"
    };

    public static string ToFirestoreString(this QuestionCategory category) => category switch
    {
        QuestionCategory.Behavioral => "behavioral",
        QuestionCategory.Technical => "technical",
        QuestionCategory.Situational => "situational",
        QuestionCategory.Competency => "competency",
        QuestionCategory.RolePlay => "roleplay",
        QuestionCategory.SmallTalk => "small_talk",
        QuestionCategory.CaseStudy => "case_study",
        QuestionCategory.SystemDesign => "system_design",
        QuestionCategory.CultureFit => "culture_fit",
        _ => "unknown"
    };
}
