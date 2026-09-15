using System;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using MeetingFlow.WinUI.ViewModels;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Three-segment password strength meter, a port of the
/// <c>passwordStrengthBar</c> in macOS <c>UI/Auth/AuthFormCard.swift</c>.
///
/// macOS shows it only once the sign-up password field has something to score —
/// three empty segments under an untouched field read as noise, not feedback.
/// The caller controls visibility; this control only renders a
/// <see cref="Score"/> produced by <see cref="AuthViewModel.ScorePassword"/>.
/// </summary>
public sealed class PasswordStrengthBar : ContentControl
{
    private readonly Rectangle[] _segments = new Rectangle[3];
    private readonly TextBlock _label = new();

    public static readonly DependencyProperty ScoreProperty =
        DependencyProperty.Register(nameof(Score), typeof(int), typeof(PasswordStrengthBar),
            new PropertyMetadata(0, (d, _) => ((PasswordStrengthBar)d).Render()));

    public static readonly DependencyProperty PasswordLengthProperty =
        DependencyProperty.Register(nameof(PasswordLength), typeof(int), typeof(PasswordStrengthBar),
            new PropertyMetadata(0, (d, _) => ((PasswordStrengthBar)d).Render()));

    /// <summary>0-3, from <see cref="AuthViewModel.ScorePassword"/>.</summary>
    public int Score
    {
        get => (int)GetValue(ScoreProperty);
        set => SetValue(ScoreProperty, value);
    }

    /// <summary>Drives the "Too short" label below the 8-character minimum.</summary>
    public int PasswordLength
    {
        get => (int)GetValue(PasswordLengthProperty);
        set => SetValue(PasswordLengthProperty, value);
    }

    public PasswordStrengthBar()
    {
        IsTabStop = false;
        HorizontalAlignment = HorizontalAlignment.Stretch;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;

        // macOS: HStack(spacing: 8) { HStack(spacing: 3) { 3 capsules, h 2 }, label w 58 }
        var segmentRow = new Grid { ColumnSpacing = 3, VerticalAlignment = VerticalAlignment.Center };
        for (int i = 0; i < _segments.Length; i++)
        {
            segmentRow.ColumnDefinitions.Add(
                new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var bar = new Rectangle { Height = 2, RadiusX = 1, RadiusY = 1 };
            Grid.SetColumn(bar, i);
            segmentRow.Children.Add(bar);
            _segments[i] = bar;
        }

        _label.FontSize = 10;
        _label.FontWeight = Microsoft.UI.Text.FontWeights.Medium;
        _label.Width = 58;
        _label.TextAlignment = TextAlignment.Right;
        _label.VerticalAlignment = VerticalAlignment.Center;

        var root = new Grid { ColumnSpacing = 8 };
        root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        root.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(segmentRow, 0);
        Grid.SetColumn(_label, 1);
        root.Children.Add(segmentRow);
        root.Children.Add(_label);
        Content = root;

        ActualThemeChanged += (_, _) => Render();
        Loaded += (_, _) => Render();
        Render();
    }

    private void Render()
    {
        bool isLight = ActualTheme == ElementTheme.Light;
        int score = Math.Clamp(Score, 0, 3);

        Color tint = score <= 1
            ? StatusDanger(isLight)
            : score == 2 ? Brand : StatusSuccess(isLight);

        var tintBrush = new SolidColorBrush(tint);
        // macOS: Color.primary.opacity(0.12) for the unfilled track.
        var trackBrush = new SolidColorBrush(isLight
            ? Color.FromArgb((byte)Math.Round(0.12 * 255), 0x00, 0x00, 0x00)
            : Color.FromArgb((byte)Math.Round(0.12 * 255), 0xFF, 0xFF, 0xFF));

        for (int i = 0; i < _segments.Length; i++)
        {
            _segments[i].Fill = score >= i + 1 ? tintBrush : trackBrush;
        }

        _label.Text = AuthViewModel.DescribePasswordStrength(PasswordLength, score);
        _label.Foreground = tintBrush;
        AutomationProperties.SetName(this, $"Password strength: {_label.Text}");
    }

    private static readonly Color Brand = Color.FromArgb(0xFF, 0xFF, 0x55, 0x00);

    private static Color StatusDanger(bool isLight) => isLight
        ? Color.FromArgb(0xFF, 0xDC, 0x26, 0x26)
        : Color.FromArgb(0xFF, 0xF8, 0x71, 0x71);

    private static Color StatusSuccess(bool isLight) => isLight
        ? Color.FromArgb(0xFF, 0x05, 0x96, 0x69)
        : Color.FromArgb(0xFF, 0x34, 0xD3, 0x99);
}
