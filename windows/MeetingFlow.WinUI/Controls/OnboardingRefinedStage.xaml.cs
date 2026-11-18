using System;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// The right-hand pane of the account step, as on macOS (<c>RefinedOverlayStage</c>): the bar and an answer panel over
/// a quiet call window. It idles on "Listening", shows the question, types the answer word by word, then shows the
/// quick-edit chips and starts over. Reduce Motion shows the finished frame.
/// </summary>
public sealed partial class OnboardingRefinedStage : UserControl
{
    private const string Question = "What's blocking the launch?";
    private const string Answer = "The launch is waiting on QA sign-off. Keep the release date and review any open issues on Thursday.";

    private readonly string[] _words = Answer.Split(' ');
    private readonly DispatcherTimer _timer = new() { Interval = TimeSpan.FromMilliseconds(55) };
    private int _tick;
    private int _seconds = 768;

    public OnboardingRefinedStage()
    {
        InitializeComponent();
        _timer.Tick += (_, _) => Step();
        Loaded += (_, _) => Play();
        Unloaded += (_, _) => _timer.Stop();
    }

    public void Play()
    {
        _timer.Stop();
        if (Services.AnimationHelper.ReducedMotion) { ShowFinal(); return; }
        Reset();
        _timer.Start();
    }

    private void Reset()
    {
        _tick = 0; _seconds = 768; UpdateClock();
        MomentRow.Opacity = 0; MomentShift.Y = 6;
        ChipRow.Opacity = 0; ChipShift.Y = 5;
        QuestionText.Text = Question;
        AnswerText.Text = string.Empty;
    }

    private void ShowFinal()
    {
        QuestionText.Text = Question; AnswerText.Text = Answer;
        MomentRow.Opacity = 1; MomentShift.Y = 0; ChipRow.Opacity = 1; ChipShift.Y = 0;
        _seconds = 768; UpdateClock();
    }

    private void UpdateClock() => ClockText.Text = $"{_seconds / 60:00}:{_seconds % 60:00}";

    // Timeline in 55 ms ticks: 900 ms idle, the question, 700 ms, 55 ms per word, chips, 4.5 s hold, repeat.
    private void Step()
    {
        _tick++;
        RecDot.Opacity = (_tick / 15) % 2 == 0 ? 1 : 0.35;     // the dot breathes (~0.8 s each way)
        const int momentAt = 16, wordsFrom = momentAt + 13;
        int wordsEnd = wordsFrom + _words.Length;
        if (_tick == momentAt) { MomentRow.Opacity = 1; MomentShift.Y = 0; _seconds++; UpdateClock(); }
        if (_tick >= wordsFrom && _tick <= wordsEnd)
        {
            int count = Math.Min(_words.Length, _tick - wordsFrom + 1);
            AnswerText.Text = string.Join(' ', _words, 0, count);
            if (count % 4 == 0) { _seconds++; UpdateClock(); }
        }
        if (_tick == wordsEnd + 1) { ChipRow.Opacity = 1; ChipShift.Y = 0; }
        if (_tick > wordsEnd + 82) { Reset(); }
    }
}
