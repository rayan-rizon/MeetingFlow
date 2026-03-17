using System;
using System.Threading.Tasks;
using MeetingFlow.Windows.Models;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Unified adapter for STT output that automatically enriches transcriptions with metadata.
/// Hooks LanguageDetectionService and other analysis into the pipeline.
/// 
/// This bridges WhisperService/OpenAITranscriptionService output into enriched TranscriptionEnvelope objects.
/// </summary>
public sealed class STTServiceAdapter
{
    private static readonly Lazy<STTServiceAdapter> _instance =
        new(() => new STTServiceAdapter());

    public static STTServiceAdapter Shared => _instance.Value;

    private int _turnIndex = 0;

    /// <summary>
    /// Occur when a transcription is fully processed and enriched.
    /// </summary>
    public event EventHandler<EnrichedTranscriptionEventArgs>? OnEnrichedTranscription;

    private STTServiceAdapter()
    {
    }

    /// <summary>
    /// Process raw STT output and return enriched TranscriptionEnvelope with language, category, intent.
    /// </summary>
    public TranscriptionEnvelope EnrichTranscription(
        string text,
        float confidence,
        string speakerLabel,
        bool isFinal,
        string transcriptionEngine = "unknown")
    {
        if (string.IsNullOrWhiteSpace(text))
        {
            return new TranscriptionEnvelope
            {
                Text = text ?? "",
                Confidence = confidence,
                Speaker = ParseSpeakerLabel(speakerLabel),
                TranscriptionEngine = transcriptionEngine,
                IsPartial = !isFinal,
                TurnIndex = _turnIndex,
                LanguageCode = "en",
                TimestampUtcTicks = DateTime.UtcNow.Ticks
            };
        }

        // Detect language
        var detectedLanguage = LanguageDetectionService.Shared.DetectLanguage(text);

        // If final, analyze for category and intent
        TurnIntentAnalysis? analysis = null;
        if (isFinal)
        {
            analysis = QuestionClassifier.Shared.Analyze(text);
        }

        var envelope = new TranscriptionEnvelope
        {
            Text = text,
            Confidence = confidence,
            Speaker = ParseSpeakerLabel(speakerLabel),
            LanguageCode = detectedLanguage,
            DurationMs = 0, // Would be filled by caller
            TimestampUtcTicks = DateTime.UtcNow.Ticks,
            Category = analysis?.Category,
            Intent = analysis?.Intent,
            TurnIndex = _turnIndex,
            IsPartial = !isFinal,
            TranscriptionEngine = transcriptionEngine
        };

        if (isFinal)
        {
            _turnIndex++;
        }

        OnEnrichedTranscription?.Invoke(this, new EnrichedTranscriptionEventArgs(envelope));

        return envelope;
    }

    /// <summary>
    /// Reset turn counter (call at start of new session).
    /// </summary>
    public void ResetSession()
    {
        _turnIndex = 0;
    }

    private SpeakerLabel ParseSpeakerLabel(string label) => label?.ToLowerInvariant() switch
    {
        "candidate" => SpeakerLabel.Candidate,
        "interviewer" or "speaker" => SpeakerLabel.Interviewer,
        "ai" => SpeakerLabel.Ai,
        _ => SpeakerLabel.Unknown
    };
}

/// <summary>
/// Event args for enriched transcription callbacks.
/// </summary>
public sealed class EnrichedTranscriptionEventArgs : EventArgs
{
    public TranscriptionEnvelope Envelope { get; }

    public EnrichedTranscriptionEventArgs(TranscriptionEnvelope envelope)
    {
        Envelope = envelope;
    }
}
