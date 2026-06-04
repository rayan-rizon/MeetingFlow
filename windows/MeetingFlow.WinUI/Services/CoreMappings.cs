using System;
using MeetingFlow.WinUI.Models;
using CoreConversationTurn = uniffi.meeting_flow_core.ConversationTurn;
using CoreGeminiModel = uniffi.meeting_flow_core.GeminiModel;
using CoreMeetingType = uniffi.meeting_flow_core.MeetingType;
using CoreQuestionCategory = uniffi.meeting_flow_core.QuestionCategory;
using CoreResponseLength = uniffi.meeting_flow_core.ResponseLength;
using CoreResponseTone = uniffi.meeting_flow_core.ResponseTone;
using CoreSpeakerLabel = uniffi.meeting_flow_core.SpeakerLabel;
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
        SpeakerLabel.Interviewer => "speaker",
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
        _ => "General",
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
        "small talk" => CoreQuestionCategory.SmallTalk,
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
}
