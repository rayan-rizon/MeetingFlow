using System;
using System.Collections.Generic;
using MeetingFlow.Windows.Models;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Comprehensive response analysis coordinator combining:
/// - Question classification (10 categories)
/// - Utterance intent analysis (8 intents)
/// - Language detection and adaptation
/// - Speaker context and conversation history
/// 
/// Port of ResponseAnalyzer logic from macOS to provide unified analysis for response generation.
/// </summary>
public sealed class ResponseAnalyzer
{
    private static readonly Lazy<ResponseAnalyzer> _instance =
        new(() => new ResponseAnalyzer());

    public static ResponseAnalyzer Shared => _instance.Value;

    private readonly List<TranscriptionEnvelope> _recentTurns = [];
    private const int MaxRecentTurns = 10;

    private ResponseAnalyzer()
    {
    }

    /// <summary>
    /// Analyze a new transcription and provide comprehensive analysis for response generation.
    /// </summary>
    public AnalysisResult Analyze(
        string question,
        string? previousContext = null)
    {
        if (string.IsNullOrWhiteSpace(question))
        {
            return new AnalysisResult
            {
                OriginalText = question ?? "",
                IsValid = false,
                Confidence = 0f
            };
        }

        // Use adapter to get enriched envelope
        var envelope = STTServiceAdapter.Shared.EnrichTranscription(
            question,
            confidence: 0.8f,
            speakerLabel: "candidate",
            isFinal: true);

        // Track for history
        TrackTurn(envelope);

        return new AnalysisResult
        {
            OriginalText = question,
            NormalizedText = question.Trim(),
            IsValid = true,
            Confidence = (float)envelope.Confidence,
            DetectedLanguage = envelope.LanguageCode,
            Category = envelope.Category ?? QuestionCategory.Unknown,
            Intent = envelope.Intent ?? UtteranceIntent.Unknown,
            Speaker = envelope.Speaker,
            TurnIndex = envelope.TurnIndex,
            HasFollowUpPotential = DetermineFollowUpPotential(envelope),
            IsRolePlayScenario = envelope.Category == QuestionCategory.RolePlay,
            RequiresLiveAI = ShouldUseLiveAI(envelope),
            SuggestedTemperature = SelectTemperatureForAnalysis(envelope),
            TokenEstimate = EstimateTokenCount(question),
            ContextRelevance = CalculateContextRelevance(question, previousContext),
            SpeakerLanguageShift = DetectLanguageShift(envelope)
        };
    }

    /// <summary>
    /// Get analysis for a turn from history (if cached).
    /// </summary>
    public AnalysisResult? GetAnalysis(int turnIndex)
    {
        var turn = _recentTurns.Find(t => t.TurnIndex == turnIndex);
        if (turn == null) return null;

        return new AnalysisResult
        {
            OriginalText = turn.Text,
            NormalizedText = turn.Text.Trim(),
            IsValid = true,
            Confidence = (float)turn.Confidence,
            DetectedLanguage = turn.LanguageCode,
            Category = turn.Category ?? QuestionCategory.Unknown,
            Intent = turn.Intent ?? UtteranceIntent.Unknown,
            Speaker = turn.Speaker,
            TurnIndex = turn.TurnIndex
        };
    }

    /// <summary>
    /// Clear analysis history (e.g., at end of session).
    /// </summary>
    public void ClearHistory()
    {
        _recentTurns.Clear();
    }

    private void TrackTurn(TranscriptionEnvelope envelope)
    {
        _recentTurns.Add(envelope);
        if (_recentTurns.Count > MaxRecentTurns)
        {
            _recentTurns.RemoveAt(0);
        }
    }

    private bool DetermineFollowUpPotential(TranscriptionEnvelope envelope)
    {
        // Categories that naturally invite follow-ups
        return envelope.Category switch
        {
            QuestionCategory.Behavioral => true,
            QuestionCategory.Technical => true,
            QuestionCategory.Situational => true,
            QuestionCategory.CaseStudy => true,
            QuestionCategory.SystemDesign => true,
            QuestionCategory.SmallTalk => false,
            _ => false
        };
    }

    private bool ShouldUseLiveAI(TranscriptionEnvelope envelope)
    {
        // Determine if caching is suitable or if we need live AI response
        return envelope.Intent switch
        {
            UtteranceIntent.Question => true,
            UtteranceIntent.Statement => false,
            UtteranceIntent.Filler => false,
            UtteranceIntent.Acknowledgement => false,
            _ => true
        };
    }

    private double SelectTemperatureForAnalysis(TranscriptionEnvelope envelope)
    {
        // Adjust temperature based on question type
        return envelope.Category switch
        {
            QuestionCategory.Technical => 0.3, // Lower for technical precision
            QuestionCategory.SystemDesign => 0.35,
            QuestionCategory.CaseStudy => 0.4,
            QuestionCategory.Behavioral => 0.45,
            QuestionCategory.RolePlay => 0.6, // Higher for creative role plays
            QuestionCategory.SmallTalk => 0.5,
            _ => AppConfig.GenerationTemperature
        };
    }

    private int EstimateTokenCount(string text)
    {
        // Rough estimate: ~4 characters per token
        return (text.Length / 4) + 1;
    }

    private double CalculateContextRelevance(string question, string? context)
    {
        if (string.IsNullOrWhiteSpace(context))
            return 0.0;

        // Simple keyword overlap scoring
        var questionWords = question.ToLowerInvariant().Split(new[] { ' ', '.', ',', '?', '!' }, StringSplitOptions.RemoveEmptyEntries);
        var contextWords = context.ToLowerInvariant().Split(new[] { ' ', '.', ',', '?', '!' }, StringSplitOptions.RemoveEmptyEntries);

        int matches = 0;
        foreach (var qWord in questionWords)
        {
            if (Array.Exists(contextWords, w => w == qWord))
                matches++;
        }

        return (double)matches / questionWords.Length;
    }

    private bool DetectLanguageShift(TranscriptionEnvelope envelope)
    {
        // Check if language changed from previous turn
        if (_recentTurns.Count < 2)
            return false;

        var previous = _recentTurns[_recentTurns.Count - 2];
        return previous.LanguageCode != envelope.LanguageCode;
    }
}

/// <summary>
/// Comprehensive analysis result for a user utterance.
/// </summary>
public sealed class AnalysisResult
{
    public string OriginalText { get; init; } = "";
    public string NormalizedText { get; init; } = "";
    public bool IsValid { get; init; }
    public float Confidence { get; init; }
    public string DetectedLanguage { get; init; } = "en";

    // Classification results
    public QuestionCategory Category { get; init; } = QuestionCategory.Unknown;
    public UtteranceIntent Intent { get; init; } = UtteranceIntent.Unknown;
    public SpeakerLabel Speaker { get; init; } = SpeakerLabel.Unknown;
    public int TurnIndex { get; init; }

    // Strategic signals
    public bool HasFollowUpPotential { get; init; }
    public bool IsRolePlayScenario { get; init; }
    public bool RequiresLiveAI { get; init; }
    public double SuggestedTemperature { get; init; } = AppConfig.GenerationTemperature;
    public int TokenEstimate { get; init; }
    public double ContextRelevance { get; init; }
    public bool SpeakerLanguageShift { get; init; }
}
