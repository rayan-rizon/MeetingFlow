using MeetingFlow.Windows.Models;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Structured representation of a transcription turn with rich metadata.
/// Used to track transcriptions across the pipeline with consistent context.
/// Mirrors macOS TranscriptionEnvelope pattern.
/// </summary>
public record TranscriptionEnvelope
{
    /// <summary>
    /// The transcribed text content.
    /// </summary>
    public string Text { get; init; } = string.Empty;

    /// <summary>
    /// Confidence score from STT engine (0.0-1.0).
    /// </summary>
    public double Confidence { get; init; } = 1.0;

    /// <summary>
    /// Speaker label (candidate, interviewer, unknown).
    /// </summary>
    public SpeakerLabel Speaker { get; init; } = SpeakerLabel.Unknown;

    /// <summary>
    /// Detected language code (e.g., "en", "es", "fr").
    /// </summary>
    public string LanguageCode { get; init; } = "en";

    /// <summary>
    /// Duration of the audio segment in milliseconds.
    /// </summary>
    public int DurationMs { get; init; } = 0;

    /// <summary>
    /// Timestamp when this turn occurred (UTC ticks).
    /// </summary>
    public long TimestampUtcTicks { get; init; } = DateTime.UtcNow.Ticks;

    /// <summary>
    /// Question category if analyzed.
    /// </summary>
    public QuestionCategory? Category { get; init; }

    /// <summary>
    /// Utterance intent if analyzed.
    /// </summary>
    public UtteranceIntent? Intent { get; init; }

    /// <summary>
    /// Index of this turn in the conversation (0-based).
    /// </summary>
    public int TurnIndex { get; init; } = 0;

    /// <summary>
    /// Whether this is a partial transcription (not yet finalized).
    /// </summary>
    public bool IsPartial { get; init; } = false;

    /// <summary>
    /// STT engine used for transcription.
    /// </summary>
    public string TranscriptionEngine { get; init; } = "unknown";

    public TranscriptionEnvelope()
    {
    }

    public DateTime Timestamp => new(TimestampUtcTicks, DateTimeKind.Utc);
}
