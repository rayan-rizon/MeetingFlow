using System;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Character-by-character text reveal animation matching macOS TypewriterText.swift.
/// Uses DispatcherTimer for smooth character-by-character display.
/// </summary>
public sealed class TypewriterTextBlock : ContentControl
{
    private readonly TextBlock _tb = new();
    private DispatcherTimer? _timer;
    private string _fullText = "";
    private int _charIndex;

    public static readonly DependencyProperty SourceTextProperty =
        DependencyProperty.Register(nameof(SourceText), typeof(string), typeof(TypewriterTextBlock),
            new PropertyMetadata("", OnSourceTextChanged));

    public string SourceText
    {
        get => (string)GetValue(SourceTextProperty);
        set => SetValue(SourceTextProperty, value);
    }

    public static readonly DependencyProperty CharDelayMsProperty =
        DependencyProperty.Register(nameof(CharDelayMs), typeof(double), typeof(TypewriterTextBlock),
            new PropertyMetadata(15.0));

    public double CharDelayMs
    {
        get => (double)GetValue(CharDelayMsProperty);
        set => SetValue(CharDelayMsProperty, value);
    }

    public static readonly DependencyProperty ShowCursorProperty =
        DependencyProperty.Register(nameof(ShowCursor), typeof(bool), typeof(TypewriterTextBlock),
            new PropertyMetadata(true));

    public bool ShowCursor
    {
        get => (bool)GetValue(ShowCursorProperty);
        set => SetValue(ShowCursorProperty, value);
    }

    public event Action? AnimationComplete;

    public TypewriterTextBlock()
    {
        Content = _tb;
    }

    private static void OnSourceTextChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is TypewriterTextBlock block)
            block.StartAnimation((string)(e.NewValue ?? ""));
    }

    private void StartAnimation(string text)
    {
        _timer?.Stop();
        _fullText = text;
        _charIndex = 0;
        _tb.Text = ShowCursor ? "▌" : "";

        if (string.IsNullOrEmpty(text))
        {
            _tb.Text = "";
            return;
        }

        _timer = new DispatcherTimer
        {
            Interval = TimeSpan.FromMilliseconds(CharDelayMs)
        };
        _timer.Tick += OnTick;
        _timer.Start();
    }

    private void OnTick(object? sender, object e)
    {
        if (_charIndex >= _fullText.Length)
        {
            _timer?.Stop();
            _tb.Text = _fullText;
            AnimationComplete?.Invoke();
            return;
        }

        _charIndex++;
        var revealed = _fullText[.._charIndex];
        _tb.Text = ShowCursor ? revealed + "▌" : revealed;
    }
}
