using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Linq;
using System.Runtime.CompilerServices;

namespace MeetingFlow.WinUI.Services;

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

    // The lexicons, rolling window, and scoring live in the shared Rust core
    // (speech_confidence.rs); this class only publishes the returned snapshot.
    private readonly uniffi.meeting_flow_core.SpeechConfidenceCoach _coach = new();

    public void Analyze(string segment, double? durationSeconds = null)
    {
        if (string.IsNullOrWhiteSpace(segment)) return;
        Apply(_coach.Analyze(segment, durationSeconds ?? 0));
    }

    public void Reset()
    {
        Apply(_coach.Reset());
    }

    private void Apply(uniffi.meeting_flow_core.ConfidenceSnapshot snapshot)
    {
        ConfidenceLevel = snapshot.confidenceLevel;
        FillerWordsPerMinute = snapshot.fillerWordsPerMinute;
        HedgingPhraseCount = snapshot.hedgingPhraseCount;
        HasEnoughData = snapshot.hasEnoughData;
        ConfidenceScore = ToScore(snapshot.score);
        ActionableTip = ToTip(snapshot.actionableTip);
    }

    private static ConfidenceScoreEnum ToScore(uniffi.meeting_flow_core.ConfidenceScore score) => score switch
    {
        uniffi.meeting_flow_core.ConfidenceScore.Excellent => ConfidenceScoreEnum.Excellent,
        uniffi.meeting_flow_core.ConfidenceScore.Confident => ConfidenceScoreEnum.Confident,
        _ => ConfidenceScoreEnum.NeedsImprovement
    };

    private static CoachTip? ToTip(uniffi.meeting_flow_core.CoachTip? tip) => tip switch
    {
        uniffi.meeting_flow_core.CoachTip.FillerWords => CoachTip.FillerWords,
        uniffi.meeting_flow_core.CoachTip.Hedging => CoachTip.Hedging,
        uniffi.meeting_flow_core.CoachTip.TooFast => CoachTip.TooFast,
        uniffi.meeting_flow_core.CoachTip.TooSlow => CoachTip.TooSlow,
        _ => null
    };

    public event PropertyChangedEventHandler? PropertyChanged;

    private void OnPropertyChanged([CallerMemberName] string? propertyName = null)
    {
        EventBus.DispatchUI(() => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName)));
    }

    private bool SetField<T>(ref T field, T value, [CallerMemberName] string? propertyName = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return false;
        field = value;
        OnPropertyChanged(propertyName);
        return true;
    }
}
