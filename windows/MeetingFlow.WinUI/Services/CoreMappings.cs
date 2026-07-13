using System;
using MeetingFlow.WinUI.Models;
using CoreConversationTurn = uniffi.meeting_flow_core.ConversationTurn;
using CoreGeminiModel = uniffi.meeting_flow_core.GeminiModel;
using CoreMeetingType = uniffi.meeting_flow_core.MeetingType;
using CoreQuestionCategory = uniffi.meeting_flow_core.QuestionCategory;
using CoreResponseLength = uniffi.meeting_flow_core.ResponseLength;
using CoreResponseTone = uniffi.meeting_flow_core.ResponseTone;
using CoreSpeakerLabel = uniffi.meeting_flow_core.SpeakerLabel;
using CoreTranscriptionEnvelope = uniffi.meeting_flow_core.TranscriptionEnvelope;
using CoreUserProfile = uniffi.meeting_flow_core.UserProfile;
using CoreUtteranceIntent = uniffi.meeting_flow_core.UtteranceIntent;

namespace MeetingFlow.WinUI.Services;

internal static class CoreMappings
{
    public static CoreUserProfile ToCoreProfile(this UserProfileModel profile)
    {
        return new CoreUserProfile(
            id: profile.Id.ToString(),
            profileName: profile.ProfileName,
            industry: profile.Industry,
            role: profile.Role,
            experienceLevel: profile.ExperienceLevel,
            meetingType: ParseMeetingType(profile.MeetingType),
            tone: ParseTone(profile.Tone),
            length: ParseResponseLength(profile.ResponseLength),
            useBulletPoints: profile.UseBulletPoints,
            simpleLanguage: profile.SimpleLanguage,
            extraContext: profile.ExtraContext,
            resumeText: profile.ResumeText,
            companyName: profile.CompanyName,
            jobDescription: profile.JobDescription,
            jobPostUrl: profile.JobPostURL,
            interviewLanguage: profile.InterviewLanguage);
    }

    public static CoreConversationTurn ToCoreTurn(
        string text,
        SpeakerLabel speaker,
        float confidence,
        string detectedLanguage,
        string category,
        string intent)
    {
        return new CoreConversationTurn(
            id: Guid.NewGuid().ToString(),
            speaker: speaker.ToCoreSpeaker(),
            text: text,
            timestampMs: DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(),
            confidence: confidence,
            detectedLanguage: string.IsNullOrWhiteSpace(detectedLanguage) ? "en" : detectedLanguage,
            questionCategory: ParseQuestionCategory(category),
            utteranceIntent: ParseUtteranceIntent(intent));
    }

    public static CoreSpeakerLabel ToCoreSpeaker(this SpeakerLabel speaker) => speaker switch
    {
        SpeakerLabel.Interviewer => CoreSpeakerLabel.Interviewer,
        SpeakerLabel.Candidate => CoreSpeakerLabel.Candidate,
        _ => CoreSpeakerLabel.Unknown,
    };

    public static string ToSessionSpeaker(this SpeakerLabel speaker) => speaker switch
    {
        SpeakerLabel.Interviewer => "interviewer",
        SpeakerLabel.Candidate => "candidate",
        _ => "unknown",
    };

    public static string ToDisplayCategory(this CoreQuestionCategory category) => category switch
    {
        CoreQuestionCategory.Behavioral => "Behavioral",
        CoreQuestionCategory.Technical => "Technical",
        CoreQuestionCategory.Situational => "Situational",
        CoreQuestionCategory.Competency => "Competency",
        CoreQuestionCategory.Roleplay => "Role-play",
        CoreQuestionCategory.SmallTalk => "Small Talk",
        CoreQuestionCategory.SystemDesign => "System Design",
        CoreQuestionCategory.CaseStudy => "Case Study",
        CoreQuestionCategory.CultureFit => "Culture Fit",
        _ => "General",
    };

    // ----- Total Core <-> App enum converters (all 10 categories / 8 intents) -----

    /// <summary>
    /// Map a core <see cref="CoreQuestionCategory"/> to the WinUI app's
    /// <see cref="QuestionCategory"/>. Total: every core variant has an app target.
    /// </summary>
    public static QuestionCategory ToAppCategory(this CoreQuestionCategory category) => category switch
    {
        CoreQuestionCategory.Behavioral => QuestionCategory.Behavioral,
        CoreQuestionCategory.Technical => QuestionCategory.Technical,
        CoreQuestionCategory.Situational => QuestionCategory.Situational,
        CoreQuestionCategory.Competency => QuestionCategory.Competency,
        CoreQuestionCategory.Roleplay => QuestionCategory.RolePlay,
        CoreQuestionCategory.SmallTalk => QuestionCategory.SmallTalk,
        CoreQuestionCategory.SystemDesign => QuestionCategory.SystemDesign,
        CoreQuestionCategory.CaseStudy => QuestionCategory.CaseStudy,
        CoreQuestionCategory.CultureFit => QuestionCategory.CultureFit,
        _ => QuestionCategory.Unknown,
    };

    /// <summary>
    /// Map the WinUI app's <see cref="QuestionCategory"/> to a core
    /// <see cref="CoreQuestionCategory"/>. Total: every app variant has a core target.
    /// </summary>
    public static CoreQuestionCategory ToCoreCategory(this QuestionCategory category) => category switch
    {
        QuestionCategory.Behavioral => CoreQuestionCategory.Behavioral,
        QuestionCategory.Technical => CoreQuestionCategory.Technical,
        QuestionCategory.Situational => CoreQuestionCategory.Situational,
        QuestionCategory.Competency => CoreQuestionCategory.Competency,
        QuestionCategory.RolePlay => CoreQuestionCategory.Roleplay,
        QuestionCategory.SmallTalk => CoreQuestionCategory.SmallTalk,
        QuestionCategory.SystemDesign => CoreQuestionCategory.SystemDesign,
        QuestionCategory.CaseStudy => CoreQuestionCategory.CaseStudy,
        QuestionCategory.CultureFit => CoreQuestionCategory.CultureFit,
        _ => CoreQuestionCategory.Unknown,
    };

    /// <summary>
    /// Map a core <see cref="CoreUtteranceIntent"/> to the WinUI app's
    /// <see cref="UtteranceIntent"/>. Total: every core variant has an app target.
    /// </summary>
    public static UtteranceIntent ToAppIntent(this CoreUtteranceIntent intent) => intent switch
    {
        CoreUtteranceIntent.Question => UtteranceIntent.Question,
        CoreUtteranceIntent.CheckIn => UtteranceIntent.CheckIn,
        CoreUtteranceIntent.Acknowledgement => UtteranceIntent.Acknowledgement,
        CoreUtteranceIntent.Instruction => UtteranceIntent.Instruction,
        CoreUtteranceIntent.Scheduling => UtteranceIntent.Scheduling,
        CoreUtteranceIntent.Statement => UtteranceIntent.Statement,
        CoreUtteranceIntent.Filler => UtteranceIntent.Filler,
        _ => UtteranceIntent.Unknown,
    };

    /// <summary>
    /// Map the WinUI app's <see cref="UtteranceIntent"/> to a core
    /// <see cref="CoreUtteranceIntent"/>. Total: every app variant has a core target.
    /// </summary>
    public static CoreUtteranceIntent ToCoreIntent(this UtteranceIntent intent) => intent switch
    {
        UtteranceIntent.Question => CoreUtteranceIntent.Question,
        UtteranceIntent.CheckIn => CoreUtteranceIntent.CheckIn,
        UtteranceIntent.Acknowledgement => CoreUtteranceIntent.Acknowledgement,
        UtteranceIntent.Instruction => CoreUtteranceIntent.Instruction,
        UtteranceIntent.Scheduling => CoreUtteranceIntent.Scheduling,
        UtteranceIntent.Statement => CoreUtteranceIntent.Statement,
        UtteranceIntent.Filler => CoreUtteranceIntent.Filler,
        _ => CoreUtteranceIntent.Unknown,
    };

    public static CoreGeminiModel ParseGeminiModel(string raw) => raw switch
    {
        "gemini-2.5-pro" => CoreGeminiModel.Gemini25Pro,
        "gemini-2.0-flash" => CoreGeminiModel.Gemini2Flash,
        "gemini-2.5-flash-lite" => CoreGeminiModel.Gemini25FlashLite,
        "gemini-3.0-flash" => CoreGeminiModel.Gemini3Flash,
        "gemini-3.0-pro" => CoreGeminiModel.Gemini3Pro,
        _ => CoreGeminiModel.Gemini25Flash,
    };

    /// <summary>Inverse of <see cref="ParseGeminiModel"/>: core model → model-id string.</summary>
    public static string ToModelId(this CoreGeminiModel model) => model switch
    {
        CoreGeminiModel.Gemini25Pro => "gemini-2.5-pro",
        CoreGeminiModel.Gemini2Flash => "gemini-2.0-flash",
        CoreGeminiModel.Gemini25FlashLite => "gemini-2.5-flash-lite",
        CoreGeminiModel.Gemini3Flash => "gemini-3.0-flash",
        CoreGeminiModel.Gemini3Pro => "gemini-3.0-pro",
        _ => "gemini-2.5-flash",
    };

    private static CoreMeetingType ParseMeetingType(string raw) => raw switch
    {
        "Business Meeting" => CoreMeetingType.BusinessMeeting,
        "Casual Conversation" => CoreMeetingType.Casual,
        "Presentation/Speech" => CoreMeetingType.Presentation,
        "Networking Event" => CoreMeetingType.Networking,
        "Sales / Client Meeting" or "Team Sync / Standup" or "1:1 Meeting" or
        "Brainstorming / Ideation" or "Project Planning" or "Training / Workshop" or
        "Customer Support / Success" => CoreMeetingType.BusinessMeeting,
        "General" => CoreMeetingType.Unknown,
        _ => CoreMeetingType.Interview,
    };

    private static CoreResponseTone ParseTone(string raw) => raw switch
    {
        "Formal" or "Formal & Professional" => CoreResponseTone.Formal,
        "Casual" or "Friendly & Casual" => CoreResponseTone.Casual,
        "Technical" or "Highly Technical" => CoreResponseTone.Technical,
        "Executive" or "Executive/Strategic" => CoreResponseTone.Executive,
        _ => CoreResponseTone.Balanced,
    };

    private static CoreResponseLength ParseResponseLength(string raw) => raw switch
    {
        "Detailed" or "Detailed & Thorough" => CoreResponseLength.Detailed,
        "Comprehensive" => CoreResponseLength.Comprehensive,
        _ => CoreResponseLength.Concise,
    };

    public static CoreQuestionCategory ParseQuestionCategory(string raw) => raw.ToLowerInvariant() switch
    {
        "behavioral" => CoreQuestionCategory.Behavioral,
        "technical" => CoreQuestionCategory.Technical,
        "situational" => CoreQuestionCategory.Situational,
        "competency" => CoreQuestionCategory.Competency,
        "role-play" or "roleplay" => CoreQuestionCategory.Roleplay,
        "small talk" or "small_talk" or "smalltalk" => CoreQuestionCategory.SmallTalk,
        "system design" or "system_design" or "systemdesign" => CoreQuestionCategory.SystemDesign,
        "case study" or "case_study" or "casestudy" => CoreQuestionCategory.CaseStudy,
        "culture fit" or "culture_fit" or "culturefit" => CoreQuestionCategory.CultureFit,
        _ => CoreQuestionCategory.Unknown,
    };

    public static CoreUtteranceIntent ParseUtteranceIntent(string raw) => raw.ToLowerInvariant() switch
    {
        "question" => CoreUtteranceIntent.Question,
        "checkin" or "check-in" or "check_in" => CoreUtteranceIntent.CheckIn,
        "acknowledgement" or "acknowledgment" => CoreUtteranceIntent.Acknowledgement,
        "instruction" => CoreUtteranceIntent.Instruction,
        "scheduling" => CoreUtteranceIntent.Scheduling,
        "statement" => CoreUtteranceIntent.Statement,
        "filler" or "quick reply" => CoreUtteranceIntent.Filler,
        _ => CoreUtteranceIntent.Unknown,
    };

    public static CoreQuestionCategory ToCoreCategory(this QuestionCategory category) => category switch
    {
        QuestionCategory.Behavioral => CoreQuestionCategory.Behavioral,
        QuestionCategory.Technical => CoreQuestionCategory.Technical,
        QuestionCategory.Situational => CoreQuestionCategory.Situational,
        QuestionCategory.Competency => CoreQuestionCategory.Competency,
        QuestionCategory.RolePlay => CoreQuestionCategory.Roleplay,
        QuestionCategory.SmallTalk => CoreQuestionCategory.SmallTalk,
        QuestionCategory.SystemDesign => CoreQuestionCategory.SystemDesign,
        QuestionCategory.CaseStudy => CoreQuestionCategory.CaseStudy,
        QuestionCategory.CultureFit => CoreQuestionCategory.CultureFit,
        _ => CoreQuestionCategory.Unknown,
    };

    public static QuestionCategory ToModelCategory(this CoreQuestionCategory category) => category switch
    {
        CoreQuestionCategory.Behavioral => QuestionCategory.Behavioral,
        CoreQuestionCategory.Technical => QuestionCategory.Technical,
        CoreQuestionCategory.Situational => QuestionCategory.Situational,
        CoreQuestionCategory.Competency => QuestionCategory.Competency,
        CoreQuestionCategory.Roleplay => QuestionCategory.RolePlay,
        CoreQuestionCategory.SmallTalk => QuestionCategory.SmallTalk,
        CoreQuestionCategory.SystemDesign => QuestionCategory.SystemDesign,
        CoreQuestionCategory.CaseStudy => QuestionCategory.CaseStudy,
        CoreQuestionCategory.CultureFit => QuestionCategory.CultureFit,
        _ => QuestionCategory.Unknown,
    };

    public static CoreUtteranceIntent ToCoreIntent(this UtteranceIntent intent) => intent switch
    {
        UtteranceIntent.Question => CoreUtteranceIntent.Question,
        UtteranceIntent.CheckIn => CoreUtteranceIntent.CheckIn,
        UtteranceIntent.Acknowledgement => CoreUtteranceIntent.Acknowledgement,
        UtteranceIntent.Instruction => CoreUtteranceIntent.Instruction,
        UtteranceIntent.Scheduling => CoreUtteranceIntent.Scheduling,
        UtteranceIntent.Statement => CoreUtteranceIntent.Statement,
        UtteranceIntent.Filler => CoreUtteranceIntent.Filler,
        _ => CoreUtteranceIntent.Unknown,
    };

    public static UtteranceIntent ToModelIntent(this CoreUtteranceIntent intent) => intent switch
    {
        CoreUtteranceIntent.Question => UtteranceIntent.Question,
        CoreUtteranceIntent.CheckIn => UtteranceIntent.CheckIn,
        CoreUtteranceIntent.Acknowledgement => UtteranceIntent.Acknowledgement,
        CoreUtteranceIntent.Instruction => UtteranceIntent.Instruction,
        CoreUtteranceIntent.Scheduling => UtteranceIntent.Scheduling,
        CoreUtteranceIntent.Statement => UtteranceIntent.Statement,
        CoreUtteranceIntent.Filler => UtteranceIntent.Filler,
        _ => UtteranceIntent.Unknown,
    };

    /// <summary>
    /// Convert the Windows envelope to the canonical core record. The core
    /// record is the superset of both platforms' historical shapes; the
    /// Windows-only turn metadata (speaker/duration/timestamp/category/intent)
    /// maps 1:1, and <c>isFinal</c> is the inverse of <c>IsPartial</c>.
    /// </summary>
    public static CoreTranscriptionEnvelope ToCoreEnvelope(this TranscriptionEnvelope envelope)
    {
        return new CoreTranscriptionEnvelope(
            text: envelope.Text,
            confidence: (float)envelope.Confidence,
            detectedLanguage: envelope.LanguageCode,
            engine: envelope.TranscriptionEngine,
            isFinal: !envelope.IsPartial,
            failureReason: null,
            speaker: envelope.Speaker.ToCoreSpeaker(),
            durationMs: envelope.DurationMs,
            timestampMs: new DateTimeOffset(envelope.Timestamp).ToUnixTimeMilliseconds(),
            turnIndex: envelope.TurnIndex,
            category: envelope.Category?.ToCoreCategory(),
            intent: envelope.Intent?.ToCoreIntent());
    }

    public static TranscriptionEnvelope ToModelEnvelope(this CoreTranscriptionEnvelope envelope)
    {
        return new TranscriptionEnvelope
        {
            Text = envelope.text,
            Confidence = envelope.confidence,
            LanguageCode = envelope.detectedLanguage,
            TranscriptionEngine = envelope.engine,
            IsPartial = !envelope.isFinal,
            Speaker = ToModelSpeaker(envelope.speaker),
            DurationMs = envelope.durationMs,
            TimestampUtcTicks = envelope.timestampMs > 0
                ? DateTimeOffset.FromUnixTimeMilliseconds(envelope.timestampMs).UtcTicks
                : DateTime.UtcNow.Ticks,
            TurnIndex = envelope.turnIndex,
            Category = envelope.category?.ToModelCategory(),
            Intent = envelope.intent?.ToModelIntent(),
        };
    }

    public static SpeakerLabel ToModelSpeaker(this CoreSpeakerLabel speaker) => speaker switch
    {
        CoreSpeakerLabel.Interviewer => SpeakerLabel.Interviewer,
        CoreSpeakerLabel.Candidate => SpeakerLabel.Candidate,
        _ => SpeakerLabel.Unknown,
    };
}
