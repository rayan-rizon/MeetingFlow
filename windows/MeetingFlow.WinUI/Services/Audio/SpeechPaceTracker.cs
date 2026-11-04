using System;
using uniffi.meeting_flow_core;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Estimates the candidate's speaking pace from matching text/audio spans.
/// Cumulative drafts are reduced to a recent window; bounded batch drafts already
/// describe a window and must not be divided by the age of the whole segment.
///
/// The rules are the shared core's (<c>speech_pace.rs</c>), the same meter macOS
/// uses; this class adapts the clock.
/// </summary>
internal sealed class SpeechPaceTracker
{
    internal readonly record struct Snapshot(double WordsPerMinute, bool IsTooFast);

    /// <summary>Above this many words a minute the pace is too fast.</summary>
    public static double MaxWordsPerMinute { get; } = MeetingFlowCoreMethods.SpeechPaceMaxWordsPerMinute();

    private readonly SpeechPaceMeter _meter = new();

    /// <summary>
    /// STT separates words with whitespace. Apostrophes and internal hyphens
    /// belong to the word; punctuation-only tokens are not spoken words.
    /// </summary>
    public static int WordCount(string? text) =>
        string.IsNullOrEmpty(text) ? 0 : (int)MeetingFlowCoreMethods.SpeechPaceWordCount(text);

    public void Reset() => _meter.Reset();

    /// <summary>Resume within a provider turn without counting its earlier words again.</summary>
    public void Resume(double seconds) => _meter.Resume(seconds);

    public void ClearFeedback() => _meter.ClearFeedback();

    public Snapshot RecordCumulative(string text, double seconds, DateTime now) =>
        From(_meter.RecordCumulative(text, seconds, Seconds(now)));

    public Snapshot RecordWindow(string text, double seconds, DateTime now) =>
        From(_meter.RecordWindow(text, seconds, Seconds(now)));

    public Snapshot CurrentAt(DateTime now) => From(_meter.Current(Seconds(now)));

    private static Snapshot From(SpeechPaceSnapshot core) => new(core.wordsPerMinute, core.isTooFast);

    private static double Seconds(DateTime time) => time.Ticks / (double)TimeSpan.TicksPerSecond;
}
