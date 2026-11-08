using System;
using System.Collections.Generic;
using System.Linq;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;
using CoreResponseBand = uniffi.meeting_flow_core.ResponseBand;
using CoreStreamHealth = uniffi.meeting_flow_core.StreamHealth;

namespace MeetingFlow.WinUI.Services;

// ── Stream health ─────────────────────────────────────────────────────────────

/// <summary>
/// Mid-stream health status for early degenerate output detection.
/// Port of StreamHealth (macOS).
/// </summary>
public enum StreamHealth
{
    Healthy,
    Warning,
    Degenerate
}

// ── Quality score ─────────────────────────────────────────────────────────────

/// <summary>
/// Lightweight quality score returned after validating a completed AI response.
/// Port of ResponseQualityScore (macOS). Matches all fields 1:1.
/// </summary>
public readonly struct ResponseQualityScore
{
    public float BaseConfidence          { get; init; }
    public float LengthAdherencePenalty  { get; init; }
    public float FillerPenalty           { get; init; }
    public float PlaceholderPenalty      { get; init; }
    public float QuestionEchoPenalty     { get; init; }
    public float SubstancePenalty        { get; init; }
    public float LanguageMismatchPenalty { get; init; }
    public float CoherencePenalty        { get; init; }
    public float TruncationPenalty       { get; init; }

    public float TotalPenalty =>
        LengthAdherencePenalty + FillerPenalty + PlaceholderPenalty +
        QuestionEchoPenalty + SubstancePenalty + LanguageMismatchPenalty +
        CoherencePenalty + TruncationPenalty;

    public float AdjustedConfidence => MathF.Max(0f, BaseConfidence - TotalPenalty);

    /// <summary>
    /// Whether the response quality is too low and should trigger regeneration or template fallback.
    /// Threshold 0.25 — macOS parity. Only truly degenerate output falls back.
    /// </summary>
    public bool RequiresReplacement => AdjustedConfidence < 0.25f || TruncationPenalty >= 0.35f;
}

// ── Validator ─────────────────────────────────────────────────────────────────

/// <summary>
/// Lightweight, synchronous post-generation quality validator.
/// Runs pure heuristics on completed response text — no API calls needed.
/// Full port of ResponseQualityValidator.swift (macOS). All checks match macOS exactly.
/// </summary>
public static partial class ResponseQualityValidator
{
    // ── Main validation ───────────────────────────────────────────────────

    /// <summary>Map the WinUI response band to the shared-core <see cref="CoreResponseBand"/>.</summary>
    private static CoreResponseBand ToCoreBand(AdaptiveResponseBand band) => band switch
    {
        AdaptiveResponseBand.Micro => CoreResponseBand.Micro,
        AdaptiveResponseBand.Short => CoreResponseBand.Short,
        AdaptiveResponseBand.Standard => CoreResponseBand.Standard,
        AdaptiveResponseBand.Expanded => CoreResponseBand.Expanded,
        _ => CoreResponseBand.Standard,
    };

    /// <summary>Detect every supported language, including switches between Latin scripts.</summary>
    private static string? DetectDominantLanguageForMismatch(string responseText, string? expectedLanguage)
    {
        if (string.IsNullOrEmpty(expectedLanguage) || expectedLanguage == "auto") return null;
        return SpokenText.DetectLanguage(responseText, expectedLanguage);
    }

    /// <summary>
    /// Validate a completed AI response and return an adjusted quality score.
    ///
    /// The pure heuristics are delegated to the shared Rust core
    /// (<c>ValidateResponseQuality</c>, byte-exact). Language detection stays
    /// shared offline detection and its result is handed to the
    /// core. Mirrors macOS e04d11f7.
    /// </summary>
    public static ResponseQualityScore Validate(
        string responseText,
        string question,
        AdaptiveResponsePolicy policy,
        string? expectedLanguage = null,
        float baseConfidence = 0.85f)
    {
        var trimmed = responseText.Trim();
        var detectedLanguage = DetectDominantLanguageForMismatch(trimmed, expectedLanguage);

        var score = CoreMethods.ValidateResponseQuality(
            trimmed,
            question,
            policy.MinWords,
            policy.MaxWords,
            ToCoreBand(policy.Band),
            policy.IsBrief,
            AdaptiveResponsePolicy.IsRolePlay(question),
            expectedLanguage,
            detectedLanguage,
            baseConfidence);

        return new ResponseQualityScore
        {
            BaseConfidence          = score.baseConfidence,
            LengthAdherencePenalty  = score.lengthAdherencePenalty,
            FillerPenalty           = score.fillerPenalty,
            PlaceholderPenalty      = score.placeholderPenalty,
            QuestionEchoPenalty     = score.questionEchoPenalty,
            SubstancePenalty        = score.substancePenalty,
            LanguageMismatchPenalty = score.languageMismatchPenalty,
            CoherencePenalty        = score.coherencePenalty,
            TruncationPenalty       = score.truncationPenalty,
        };
    }

    // ── Cut-off detection ─────────────────────────────────────────────────

    /// <summary>
    /// Public helper to reject incomplete outputs. Delegated to the shared Rust
    /// core (<c>QualityIsLikelyCutOff</c>, byte-exact). Mirrors macOS e04d11f7.
    /// </summary>
    public static bool IsLikelyCutOff(
        string responseText,
        int minimumWordsForSignal = 6,
        AdaptiveResponsePolicy? policy = null,
        bool isRolePlay = false)
    {
        return CoreMethods.QualityIsLikelyCutOff(
            responseText,
            minimumWordsForSignal,
            policy?.IsBrief ?? false,
            isRolePlay,
            policy is not null);
    }

    // ── Mid-stream health check ───────────────────────────────────────────

    /// <summary>Map the shared-core stream-health enum to the app's <see cref="StreamHealth"/>.</summary>
    private static StreamHealth FromCoreStreamHealth(CoreStreamHealth health) => health switch
    {
        CoreStreamHealth.Healthy => StreamHealth.Healthy,
        CoreStreamHealth.Warning => StreamHealth.Warning,
        CoreStreamHealth.Degenerate => StreamHealth.Degenerate,
        _ => StreamHealth.Healthy,
    };

    /// <summary>
    /// Lightweight checkpoint called during streaming to detect degenerate output
    /// early. Delegated to the shared Rust core (<c>QualityStreamCheckpoint</c>,
    /// byte-exact). The language pass uses the shared detector and its
    /// result is handed to the core. Mirrors macOS e04d11f7.
    /// </summary>
    public static StreamHealth StreamCheckpoint(string partialText, string question, string? expectedLanguage = null)
    {
        var sampleForLang = partialText.Length > 300 ? partialText[..300] : partialText;
        var detectedPartialLanguage = DetectDominantLanguageForMismatch(sampleForLang, expectedLanguage);

        return FromCoreStreamHealth(CoreMethods.QualityStreamCheckpoint(
            partialText,
            question,
            expectedLanguage,
            detectedPartialLanguage));
    }

    // ── Session coherence ─────────────────────────────────────────────────

    /// <summary>
    /// Check if a new response is too similar to recent previous responses in the
    /// session. Delegated to the shared Rust core (<c>QualityCheckSessionCoherence</c>,
    /// byte-exact). Mirrors macOS e04d11f7.
    /// </summary>
    public static float CheckSessionCoherence(string newResponse, IReadOnlyList<string> previousResponses)
    {
        return CoreMethods.QualityCheckSessionCoherence(newResponse, previousResponses.ToList());
    }

}
