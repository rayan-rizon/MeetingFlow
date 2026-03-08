using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Linq;
using System.Runtime.CompilerServices;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Real-time speech quality coach that analyses completed transcript segments for:
/// • Filler word density
/// • Hedging language
/// • Speaking pace
/// </summary>
public sealed class SpeechConfidenceAnalyzer : INotifyPropertyChanged
{
    public static readonly SpeechConfidenceAnalyzer Shared = new();

    private SpeechConfidenceAnalyzer() { }

    public enum ConfidenceScoreEnum
    {
        Excellent,
        Confident,
        NeedsImprovement
    }

    public enum CoachTip
    {
        FillerWords,
        Hedging,
        TooFast,
        TooSlow
    }

    private double _confidenceLevel = 1.0;
    private double _fillerWordsPerMinute = 0.0;
    private int _hedgingPhraseCount = 0;
    private ConfidenceScoreEnum _confidenceScore = ConfidenceScoreEnum.Excellent;
    private bool _hasEnoughData = false;
    private CoachTip? _actionableTip = null;

    public double ConfidenceLevel 
    { 
        get => _confidenceLevel; 
        private set => SetField(ref _confidenceLevel, value); 
    }

    public double ConfidenceScoreValue
    {
        get => _confidenceLevel;
    }
    
    public double FillerWordsPerMinute 
    { 
        get => _fillerWordsPerMinute; 
        private set => SetField(ref _fillerWordsPerMinute, value); 
    }
    
    public int HedgingPhraseCount 
    { 
        get => _hedgingPhraseCount; 
        private set => SetField(ref _hedgingPhraseCount, value); 
    }

    public bool HasEnoughData
    {
        get => _hasEnoughData;
        private set => SetField(ref _hasEnoughData, value);
    }

    public CoachTip? ActionableTip
    {
        get => _actionableTip;
        private set
        {
            if (SetField(ref _actionableTip, value))
            {
                OnPropertyChanged(nameof(ScoreText));
                OnPropertyChanged(nameof(ScoreIcon));
            }
        }
    }
    
    public ConfidenceScoreEnum ConfidenceScore 
    { 
        get => _confidenceScore; 
        private set
        {
            if (SetField(ref _confidenceScore, value))
            {
                OnPropertyChanged(nameof(ScoreText));
                OnPropertyChanged(nameof(ScoreIcon));
            }
        }
    }
    
    public string ScoreText
    {
        get
        {
            if (ActionableTip.HasValue)
            {
                return ActionableTip.Value switch
                {
                    CoachTip.FillerWords => "Fewer Filler Words",
                    CoachTip.Hedging => "Speak Confidently",
                    CoachTip.TooFast => "Slow Down",
                    CoachTip.TooSlow => "Speak Faster",
                    _ => string.Empty
                };
            }

            return ConfidenceScore switch
            {
                ConfidenceScoreEnum.Excellent => "Excellent",
                ConfidenceScoreEnum.Confident => "Confident",
                ConfidenceScoreEnum.NeedsImprovement => "Needs Improvement",
                _ => string.Empty
            };
        }
    }

    public string ScoreIcon
    {
        get
        {
            if (ActionableTip.HasValue)
            {
                return ActionableTip.Value switch
                {
                    CoachTip.FillerWords => "\uE8D3", // TextFormat (closest to dotted underline)
                    CoachTip.Hedging => "\uE8F2", // Warning outline
                    CoachTip.TooFast => "\uE81C", // FastForward
                    CoachTip.TooSlow => "\uE8D4", // Play/Pause 
                    _ => string.Empty
                };
            }

            return ConfidenceScore switch
            {
                ConfidenceScoreEnum.Excellent => "\uE735", // Star
                ConfidenceScoreEnum.Confident => "\uE73E", // Checkmark
                ConfidenceScoreEnum.NeedsImprovement => "\uE7BA", // Warning
                _ => string.Empty
            };
        }
    }

    private class Window
    {
        public double WordCount;
        public double FillerCount;
        public double HedgingCount;
        public double DurationSeconds;
    }

    private Window _rolling = new();

    private readonly HashSet<string> _fillerWords = new(StringComparer.OrdinalIgnoreCase)
    {
        "um", "uh", "umm", "uhh", "er", "hmm", "hm",
        "like", "basically", "literally", "actually", "honestly",
        "you know", "you know what i mean", "i mean", "kind of", "sort of"
    };

    private readonly List<string> _hedgingPhrases = new()
    {
        "i think maybe", "i'm not sure but", "might be", "could be",
        "possibly", "perhaps", "i guess", "i suppose", "it depends",
        "sort of", "kind of", "i believe", "i think", "i feel like",
        "not one hundred percent", "just", "a little bit"
    };

    private const double TooFastWPM = 180;
    private const double TooSlowWPM = 90;

    public void Analyze(string segment, double? durationSeconds = null)
    {
        if (string.IsNullOrWhiteSpace(segment)) return;

        var lower = segment.ToLowerInvariant();
        var tokens = lower.Split(new[] { ' ', '\r', '\n', '\t' }, StringSplitOptions.RemoveEmptyEntries);
        
        int wordCount = tokens.Length;
        if (wordCount == 0) return;

        int fillerCount = 0;
        foreach (var token in tokens)
        {
            var cleaned = new string(token.Where(c => !char.IsPunctuation(c)).ToArray());
            if (_fillerWords.Contains(cleaned)) fillerCount++;
        }

        foreach (var phrase in _fillerWords.Where(f => f.Contains(" ")))
        {
            int index = 0;
            while ((index = lower.IndexOf(phrase, index, StringComparison.Ordinal)) != -1)
            {
                fillerCount++;
                index += phrase.Length;
            }
        }

        int hedgingCount = 0;
        foreach (var phrase in _hedgingPhrases)
        {
            if (lower.Contains(phrase)) hedgingCount++;
        }

        var estDuration = durationSeconds ?? Math.Max(wordCount / 2.5, 1.0);
        var wpm = (double)wordCount / estDuration * 60.0;

        double decay = 0.65;
        _rolling.WordCount = (_rolling.WordCount * decay) + wordCount;
        _rolling.FillerCount = (_rolling.FillerCount * decay) + fillerCount;
        _rolling.HedgingCount = (_rolling.HedgingCount * decay) + hedgingCount;
        _rolling.DurationSeconds = (_rolling.DurationSeconds * decay) + Math.Max(estDuration, 1.0);

        double totalWords = Math.Max(_rolling.WordCount, 1.0);
        double fillerRatio = _rolling.FillerCount / totalWords;
        double hedgingRatio = _rolling.HedgingCount / totalWords;

        double estimatedMinutes = _rolling.DurationSeconds / 60.0;
        FillerWordsPerMinute = _rolling.FillerCount / Math.Max(estimatedMinutes, 0.1);
        HedgingPhraseCount = (int)_rolling.HedgingCount;

        double score = 1.0;
        score -= Math.Min(fillerRatio * 4.0, 0.40);
        score -= Math.Min(hedgingRatio * 3.0, 0.25);
        if (totalWords >= 20.0)
        {
            if (wpm > TooFastWPM) score -= Math.Min((wpm - TooFastWPM) / 100, 0.20);
            if (wpm < TooSlowWPM) score -= Math.Min((TooSlowWPM - wpm) / 100, 0.20);
        }
        score = Math.Max(score, 0.0);
        
        ConfidenceLevel = score;
        HasEnoughData = totalWords >= 15.0;

        if (score >= 0.85)
            ConfidenceScore = ConfidenceScoreEnum.Excellent;
        else if (score >= 0.65)
            ConfidenceScore = ConfidenceScoreEnum.Confident;
        else
            ConfidenceScore = ConfidenceScoreEnum.NeedsImprovement;

        ActionableTip = ComputeActionableTip(fillerRatio, hedgingRatio, wpm, totalWords);
    }

    private CoachTip? ComputeActionableTip(double fillerRatio, double hedgingRatio, double wpm, double totalWords)
    {
        if (totalWords < 12.0) return null;

        var candidates = new List<(CoachTip tip, double score)>();

        if (fillerRatio > 0.06) candidates.Add((CoachTip.FillerWords, fillerRatio * 4));
        if (hedgingRatio > 0.05) candidates.Add((CoachTip.Hedging, hedgingRatio * 3));
        
        if (totalWords >= 20.0)
        {
            if (wpm > TooFastWPM) candidates.Add((CoachTip.TooFast, (wpm - TooFastWPM) / 50));
            if (wpm < TooSlowWPM && wpm > 20) candidates.Add((CoachTip.TooSlow, (TooSlowWPM - wpm) / 50));
        }

        if (candidates.Count == 0) return null;
        
        candidates.Sort((a, b) => b.score.CompareTo(a.score));
        return candidates[0].tip;
    }

    public void Reset()
    {
        _rolling = new Window();
        ConfidenceLevel = 1.0;
        FillerWordsPerMinute = 0.0;
        HedgingPhraseCount = 0;
        ConfidenceScore = ConfidenceScoreEnum.Excellent;
        HasEnoughData = false;
        ActionableTip = null;
    }

    public event PropertyChangedEventHandler? PropertyChanged;

    private void OnPropertyChanged([CallerMemberName] string? propertyName = null)
    {
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName));
    }

    private bool SetField<T>(ref T field, T value, [CallerMemberName] string? propertyName = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return false;
        field = value;
        OnPropertyChanged(propertyName);
        return true;
    }
}
