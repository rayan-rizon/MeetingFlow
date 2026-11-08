using System;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Shapes;
using Windows.Foundation;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// A miniature of the real overlay answering a question, shown in setup. The question and the
/// answer arrive one after the other and the answer streams word by word. Like the real overlay it
/// is a dark window in both palettes. macOS parity: <c>OverlayPreview</c>.
/// </summary>
public sealed class OnboardingOverlayPreview : UserControl
{
    private readonly TextBlock _status = new() { Text = "Ready", FontSize = 11.5, FontWeight = Microsoft.UI.Text.FontWeights.Medium, Foreground = Brush(Color.FromArgb(128, 255, 255, 255)) };
    private readonly Ellipse _dot = new() { Width = 6, Height = 6, Fill = Brush(Color.FromArgb(64, 255, 255, 255)), VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock _shortcut = new() { FontFamily = new FontFamily("Cascadia Mono"), FontSize = 10.5, Foreground = Brush(Color.FromArgb(102, 255, 255, 255)) };
    private readonly StackPanel _question = new() { Spacing = 4, Opacity = 0 };
    private readonly TextBlock _questionText = new() { FontSize = 12, TextWrapping = TextWrapping.Wrap, Foreground = Brush(Color.FromArgb(158, 255, 255, 255)) };
    private readonly Grid _answer = new() { Opacity = 0 };
    private readonly TextBlock _answerText = new() { FontSize = 13, LineHeight = 20, TextWrapping = TextWrapping.Wrap, Foreground = Brush(Color.FromArgb(242, 255, 255, 255)) };
    private readonly Border _shell = new();
    private readonly Border _shortcutBox = new();
    private readonly Border _divider = new() { Height = 1 };
    private readonly TextBlock _heardLabel = new() { Text = "Heard", FontSize = 11, FontWeight = Microsoft.UI.Text.FontWeights.Medium };
    private readonly TextBlock _answerLabel = new() { Text = "Suggested answer", FontSize = 11, FontWeight = Microsoft.UI.Text.FontWeights.Medium };
    private readonly Border _rule = new() { Width = 2, HorizontalAlignment = HorizontalAlignment.Left };
    private bool _dark = true;
    private DispatcherTimer? _timer;
    private (string Question, string Answer) _sample;
    private string[] _words = Array.Empty<string>();
    private int _step;
    private bool _animate = true;

    public OnboardingOverlayPreview()
    {
        _shortcut.Text = "";
        var header = new Grid { Padding = new Thickness(16, 12, 16, 12), ColumnSpacing = 8 };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.Children.Add(_dot);
        Grid.SetColumn(_status, 1); header.Children.Add(_status);
        _shortcutBox.Child = _shortcut; _shortcutBox.BorderThickness = new Thickness(1); _shortcutBox.CornerRadius = new CornerRadius(5); _shortcutBox.Padding = new Thickness(6, 1, 6, 1);
        Grid.SetColumn(_shortcutBox, 2); header.Children.Add(_shortcutBox);

        _question.Children.Add(_heardLabel);
        _question.Children.Add(_questionText);

        var answerStack = new StackPanel { Spacing = 4, Margin = new Thickness(15, 0, 0, 0) };
        answerStack.Children.Add(_answerLabel);
        answerStack.Children.Add(_answerText);
        _answer.Children.Add(_rule);
        _answer.Children.Add(answerStack);

        var body = new StackPanel { Spacing = 14, Padding = new Thickness(18, 16, 18, 16), MinHeight = 150 };
        body.Children.Add(_question);
        body.Children.Add(_answer);

        var root = new StackPanel();
        root.Children.Add(header);
        root.Children.Add(_divider);
        root.Children.Add(body);

        _shell.Width = 420; _shell.CornerRadius = new CornerRadius(16); _shell.BorderThickness = new Thickness(1); _shell.Child = root;
        Content = _shell;
        ApplyTheme(dark: true);
        Unloaded += (_, _) => Stop();
    }

    /// <summary>
    /// The panel follows the palette like the real overlay: dark on Ember, light on Paper. Called when
    /// the window opens and whenever the theme changes.
    /// </summary>
    public void ApplyTheme(bool dark)
    {
        _dark = dark;
        Color Ink(byte alpha) => dark ? Color.FromArgb(alpha, 255, 255, 255) : Color.FromArgb(alpha, 0, 0, 0);
        _shell.Background = Brush(dark ? Color.FromArgb(255, 15, 15, 17) : Color.FromArgb(255, 255, 255, 255));
        _shell.BorderBrush = Brush(Ink(dark ? (byte)26 : (byte)38));
        _divider.Background = Brush(Ink(dark ? (byte)18 : (byte)20));
        _shortcutBox.BorderBrush = Brush(Ink(dark ? (byte)31 : (byte)38));
        _shortcut.Foreground = Brush(Ink(dark ? (byte)102 : (byte)115));
        _status.Foreground = Brush(Ink(dark ? (byte)128 : (byte)140));
        _heardLabel.Foreground = Brush(Ink(dark ? (byte)97 : (byte)115));
        _questionText.Foreground = Brush(Ink(dark ? (byte)158 : (byte)150));
        _answerText.Foreground = Brush(dark ? Color.FromArgb(242, 255, 255, 255) : Color.FromArgb(255, 17, 17, 19));
        _answerLabel.Foreground = Brush(dark ? Color.FromArgb(255, 255, 138, 77) : Color.FromArgb(255, 196, 60, 0));
        _rule.Background = Brush(Color.FromArgb(255, 255, 85, 0));
        _dot.Fill = Brush(_status.Text == "Listening" ? (dark ? Color.FromArgb(255, 61, 220, 151) : Color.FromArgb(255, 16, 185, 129)) : Ink(64));
    }

    /// <summary>The overlay's toggle shortcut, shown in its header.</summary>
    public string ShortcutLabel { set => _shortcut.Text = value; }

    /// <summary>Show a sample exchange. When <paramref name="animate"/> is false (Reduce Motion) the final frame appears at once.</summary>
    public void Play((string Question, string Answer) sample, bool animate)
    {
        Stop();
        _sample = sample;
        _animate = animate;
        _words = sample.Answer.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        _questionText.Text = sample.Question;
        if (!animate) { Finish(); return; }

        _status.Text = "Ready"; ApplyTheme(_dark);
        _question.Opacity = 0; _answer.Opacity = 0; _answerText.Text = "";
        _step = 0;
        // 250 ms to "Listening", 700 ms for the question, 700 ms for the answer, then 46 ms per word.
        _timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(46) };
        var ticks = 0;
        _timer.Tick += (_, _) =>
        {
            ticks++;
            if (ticks == 6) { _status.Text = "Listening"; ApplyTheme(_dark); }
            if (ticks == 15) Reveal(_question);
            if (ticks == 30) Reveal(_answer);
            if (ticks > 30)
            {
                _step++;
                _answerText.Text = string.Join(" ", _words, 0, Math.Min(_step, _words.Length));
                if (_step >= _words.Length) Stop();
            }
        };
        _timer.Start();
    }

    /// <summary>Stop any running sequence. Leaving the screen cancels it, so going back and forward cannot double it.</summary>
    public void Stop()
    {
        if (_timer is null) return;
        _timer.Stop();
        _timer = null;
    }

    private void Finish()
    {
        _status.Text = "Listening"; ApplyTheme(_dark);
        _question.Opacity = 1; _answer.Opacity = 1; _answerText.Text = _sample.Answer;
    }

    private void Reveal(UIElement element)
    {
        var shift = new CompositeTransform { TranslateY = 6 };
        element.RenderTransform = shift;
        var story = new Storyboard();
        story.Children.Add(Spline(element, "Opacity", 0, 1, 280));
        story.Children.Add(Spline(shift, "TranslateY", 6, 0, 280));
        story.Begin();
    }

    /// <summary>A keyframe animation on the strong ease-out curve cubic-bezier(.23, 1, .32, 1).</summary>
    internal static DoubleAnimationUsingKeyFrames Spline(DependencyObject target, string property, double from, double to, int milliseconds)
    {
        var animation = new DoubleAnimationUsingKeyFrames();
        animation.KeyFrames.Add(new DiscreteDoubleKeyFrame { KeyTime = TimeSpan.Zero, Value = from });
        animation.KeyFrames.Add(new SplineDoubleKeyFrame
        {
            KeyTime = TimeSpan.FromMilliseconds(milliseconds),
            Value = to,
            KeySpline = new KeySpline { ControlPoint1 = new Point(0.23, 1), ControlPoint2 = new Point(0.32, 1) },
        });
        Storyboard.SetTarget(animation, target);
        Storyboard.SetTargetProperty(animation, property);
        return animation;
    }

    private static SolidColorBrush Brush(Color color) => new(color);
}
