using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;

namespace MeetingFlow.Windows.Controls;

public class TypewriterTextBlock : TextBlock
{
    private DispatcherTimer? _timer;
    private string _fullText = string.Empty;
    private int _currentIndex = 0;

    public static readonly DependencyProperty AnimatedTextProperty =
        DependencyProperty.Register(
            nameof(AnimatedText),
            typeof(string),
            typeof(TypewriterTextBlock),
            new PropertyMetadata(string.Empty, OnAnimatedTextChanged));

    public string AnimatedText
    {
        get => (string)GetValue(AnimatedTextProperty);
        set => SetValue(AnimatedTextProperty, value);
    }

    public static readonly DependencyProperty TypingSpeedProperty =
        DependencyProperty.Register(
            nameof(TypingSpeed),
            typeof(int),
            typeof(TypewriterTextBlock),
            new PropertyMetadata(20)); // ms per character

    public int TypingSpeed
    {
        get => (int)GetValue(TypingSpeedProperty);
        set => SetValue(TypingSpeedProperty, value);
    }

    private static void OnAnimatedTextChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is TypewriterTextBlock tb)
        {
            tb.UpdateAnimation(e.NewValue as string ?? string.Empty);
        }
    }

    private void UpdateAnimation(string newText)
    {
        // If it's a completely new string (not appending)
        if (!newText.StartsWith(_fullText) || string.IsNullOrEmpty(_fullText))
        {
            _fullText = newText;
            _currentIndex = 0;
            Text = string.Empty;
        }
        else
        {
            // Just appending, keep current index
            _fullText = newText;
        }

        if (_timer == null)
        {
            _timer = new DispatcherTimer
            {
                Interval = TimeSpan.FromMilliseconds(TypingSpeed)
            };
            _timer.Tick += (s, e) => TypeNextCharacter();
        }

        if (!_timer.IsEnabled)
        {
            _timer.Start();
        }
    }

    private void TypeNextCharacter()
    {
        if (_currentIndex < _fullText.Length)
        {
            int charsToAdd = Math.Max(1, (_fullText.Length - _currentIndex) / 4); // Catch up if behind
            _currentIndex = Math.Min(_fullText.Length, _currentIndex + charsToAdd);
            Text = _fullText[.._currentIndex];
        }
        else
        {
            _timer?.Stop();
        }
    }
}
