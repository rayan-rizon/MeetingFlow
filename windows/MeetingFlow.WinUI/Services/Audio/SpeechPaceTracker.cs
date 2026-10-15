using System;
using System.Collections.Generic;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Estimates the candidate's speaking pace from matching text/audio spans.
/// Port of <c>SpeechPaceTracker</c> (macOS). Cumulative drafts are reduced to a
/// recent window; bounded batch drafts already describe a window and must not
/// be divided by the age of the whole segment.
/// </summary>
internal sealed class SpeechPaceTracker
{
    internal readonly record struct Snapshot(double WordsPerMinute, bool IsTooFast);

    private readonly record struct Sample(double Seconds, double Words);

    private List<Sample> _samples = [new Sample(0, 0)];
    private (DateTime Time, string Text)? _pendingFast;
    private DateTime? _lastUpdate;
    private double _wordsPerMinute;
    private bool _isTooFast;

    /// <summary>
    /// STT separates words with whitespace. Apostrophes and internal hyphens
    /// belong to the word; punctuation-only tokens are not spoken words.
    /// </summary>
    public static int WordCount(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return 0;
        int count = 0;
        foreach (string token in text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries))
        {
            foreach (char ch in token)
            {
                if (char.IsLetterOrDigit(ch)) { count++; break; }
            }
        }
        return count;
    }

    public void Reset()
    {
        _samples = [new Sample(0, 0)];
        ClearFeedback();
    }

    /// <summary>Resume within a provider turn without counting its earlier words again.</summary>
    public void Resume(double seconds)
    {
        double words = _samples[^1].Words;
        _samples = [new Sample(seconds, words)];
        ClearFeedback();
    }

    public void ClearFeedback()
    {
        _pendingFast = null;
        _lastUpdate = null;
        _wordsPerMinute = 0;
        _isTooFast = false;
    }

    public Snapshot RecordCumulative(string text, double seconds, DateTime now)
    {
        if (!double.IsFinite(seconds) || seconds <= 0)
        {
            ClearFeedback();
            return Current;
        }

        if (seconds < _samples[^1].Seconds) Reset();

        double words = WordCount(text);
        if (_samples[^1].Seconds == seconds) _samples.RemoveAt(_samples.Count - 1);
        _samples.Add(new Sample(seconds, words));

        double cutoff = Math.Max(0, seconds - AppConfig.MetronomePaceWindow);
        while (_samples.Count > 2 && _samples[1].Seconds <= cutoff) _samples.RemoveAt(0);

        Sample first = _samples[0];
        double baselineWords = first.Words;
        double baselineSeconds = Math.Max(first.Seconds, cutoff);
        if (first.Seconds < cutoff && _samples.Count > 1)
        {
            Sample next = _samples[1];
            double fraction = (cutoff - first.Seconds) / (next.Seconds - first.Seconds);
            baselineWords += (next.Words - first.Words) * fraction;
        }

        return Assess(Math.Max(0, words - baselineWords), seconds - baselineSeconds, text, now);
    }

    public Snapshot RecordWindow(string text, double seconds, DateTime now) =>
        Assess(WordCount(text), seconds, text, now);

    public Snapshot CurrentAt(DateTime now)
    {
        if (_lastUpdate is { } updated &&
            (now - updated).TotalSeconds > AppConfig.MetronomePaceFreshness)
        {
            ClearFeedback();
        }
        return Current;
    }

    private Snapshot Current => new(_wordsPerMinute, _isTooFast);

    private Snapshot Assess(double words, double seconds, string text, DateTime now)
    {
        CurrentAt(now);
        if (!double.IsFinite(seconds) || seconds < AppConfig.MetronomePaceMinimumSeconds ||
            words < AppConfig.MetronomePaceMinimumWords)
        {
            ClearFeedback();
            return Current;
        }

        double wpm = words / seconds * 60;
        _wordsPerMinute = wpm;
        _lastUpdate = now;

        if (_isTooFast)
        {
            // A small recovery margin prevents flickering around the threshold.
            _isTooFast = wpm > AppConfig.MetronomeMaxWPM - 10;
            _pendingFast = null;
        }
        else if (wpm > AppConfig.MetronomeMaxWPM)
        {
            if (_pendingFast is { } pending)
            {
                if (text != pending.Text &&
                    (now - pending.Time).TotalSeconds >= AppConfig.MetronomePaceConfirmationSeconds)
                {
                    _isTooFast = true;
                }
            }
            else
            {
                _pendingFast = (now, text);
            }
        }
        else
        {
            _pendingFast = null;
        }

        return Current;
    }
}
