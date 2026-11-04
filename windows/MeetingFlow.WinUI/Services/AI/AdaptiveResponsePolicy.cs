using System;
using MeetingFlow.WinUI.Models;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;
using CorePolicy = uniffi.meeting_flow_core.AdaptiveResponsePolicy;
using CoreResponseBand = uniffi.meeting_flow_core.ResponseBand;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Response length band controlling token budgets and formatting.
/// Mirrors the shared core's <c>ResponseBand</c>.
/// </summary>
public enum AdaptiveResponseBand
{
    Micro = 0,
    Short = 1,
    Standard = 2,
    Expanded = 3
}

/// <summary>
/// Resolves response length, token budgets, and formatting hints from
/// utterance intent, question category, meeting type, and user preferences.
/// Thin façade over the shared Rust core (adaptive_response_policy.rs) —
/// the decision tree lives there and is identical on macOS.
/// </summary>
public sealed class AdaptiveResponsePolicy
{
    internal CorePolicy Core { get; }
    public string UtteranceIntent { get; }
    public AdaptiveResponseBand Band { get; }
    public int MinSentences { get; }
    public int MaxSentences { get; }
    public int MinWords { get; }
    public int MaxWords { get; }
    public int MaxOutputTokens { get; }
    public bool PrefersBullets { get; }
    public bool AllowsMultipleParagraphs { get; }
    public bool ShouldLeadWithDirectAnswer { get; }
    public string SpeakabilityHint { get; }
    public double TopP { get; }
    public int TopK { get; }
    public bool IsBrief { get; }
    public int AlternativeMaxOutputTokens { get; }
    public string CacheVariantKey { get; }

    private AdaptiveResponsePolicy(string utteranceIntent, CorePolicy core)
    {
        Core = core;
        UtteranceIntent = utteranceIntent;
        Band = ToAdaptiveBand(core.band);
        MinSentences = (int)core.minSentences;
        MaxSentences = (int)core.maxSentences;
        MinWords = (int)core.minWords;
        MaxWords = (int)core.maxWords;
        MaxOutputTokens = (int)core.maxOutputTokens;
        PrefersBullets = core.prefersBullets;
        AllowsMultipleParagraphs = core.allowsMultipleParagraphs;
        ShouldLeadWithDirectAnswer = core.shouldLeadWithDirectAnswer;
        SpeakabilityHint = core.speakabilityHint;
        TopP = core.topP;
        TopK = (int)core.topK;
        IsBrief = core.isBrief;
        AlternativeMaxOutputTokens = (int)core.alternativeMaxOutputTokens;
        CacheVariantKey = core.cacheVariantKey;
    }

    // ── Public helpers (shared-core parity) ─────────────────────────────

    public static bool IsRolePlay(string text) =>
        CoreMethods.IsRolePlay(text);

    public static bool IsReflectiveFollowUp(string text) =>
        CoreMethods.IsReflectiveFollowUp(text);

    /// <summary>
    /// Resolve the adaptive response policy for a given turn and profile.
    /// </summary>
    public static AdaptiveResponsePolicy Resolve(string text, string intent, string category, UserProfileModel profile) =>
        Resolve(new ConversationTurn { Text = text, UtteranceIntent = intent, Category = category,
            DetectedLanguage = profile.InterviewLanguage }, profile);

    public static AdaptiveResponsePolicy Resolve(ConversationTurn request, UserProfileModel profile)
    {
        string answerLanguage = CoreMethods.EffectiveAnswerLanguage(new(request.DetectedLanguage,
            profile.InterviewLanguage, SpokenText.FollowsQuestion(WhisperService.GetCurrentLanguageCode())));
        var coreProfile = profile.ToCoreProfile() with { interviewLanguage = answerLanguage };
        // Keep the spoken language in the cache identity, as macOS does.
        // Output-language settings affect the budget, not the captured question.
        var turn = ConversationContextManager.ToCoreTurn(request);
        return new AdaptiveResponsePolicy(request.UtteranceIntent,
            CoreMethods.ResolveAdaptivePolicy(turn, coreProfile, answerLanguage));
    }

    private static AdaptiveResponseBand ToAdaptiveBand(CoreResponseBand band) => band switch
    {
        CoreResponseBand.Micro => AdaptiveResponseBand.Micro,
        CoreResponseBand.Short => AdaptiveResponseBand.Short,
        CoreResponseBand.Standard => AdaptiveResponseBand.Standard,
        CoreResponseBand.Expanded => AdaptiveResponseBand.Expanded,
        _ => AdaptiveResponseBand.Standard,
    };
}
