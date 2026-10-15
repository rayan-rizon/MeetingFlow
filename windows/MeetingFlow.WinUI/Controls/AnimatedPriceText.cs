using System;
using System.Collections.Generic;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Plan price with its own small "/mo" suffix. When the text changes, only the characters that
/// differ roll (old one up and out, new one up from below) while matching characters stay put —
/// the closest WinUI equivalent of SwiftUI's <c>.contentTransition(.numericText())</c> on the Mac.
/// </summary>
public sealed class AnimatedPriceText : ContentControl
{
    private readonly Grid _surface = new() { MinHeight = 32 };
    private readonly StackPanel _digits = new() { Orientation = Orientation.Horizontal };
    private readonly List<Grid> _cells = new();
    private string _shown = "";
    private readonly TextBlock _suffix = new() { Text = "/mo", FontSize = 10, Opacity = .65, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(3, 0, 0, 6) };

    public static readonly DependencyProperty TextProperty = DependencyProperty.Register(
        nameof(Text), typeof(string), typeof(AnimatedPriceText), new PropertyMetadata("", Changed));
    public string Text { get => (string)GetValue(TextProperty); set => SetValue(TextProperty, value); }

    public AnimatedPriceText()
    {
        _surface.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        _surface.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        _surface.Children.Add(_digits);
        Grid.SetColumn(_suffix, 1);
        _surface.Children.Add(_suffix);
        _suffix.SetBinding(TextBlock.ForegroundProperty, new Microsoft.UI.Xaml.Data.Binding { Source = this, Path = new PropertyPath("Foreground") });
        Content = _surface;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
    }

    private TextBlock MakeGlyph(char c)
    {
        var block = new TextBlock
        {
            Text = c.ToString(),
            FontSize = 21,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Segoe UI Variable Display"),
            IsTextScaleFactorEnabled = false,
        };
        block.SetBinding(TextBlock.ForegroundProperty, new Microsoft.UI.Xaml.Data.Binding { Source = this, Path = new PropertyPath("Foreground") });
        return block;
    }

    private static void Changed(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        var owner = (AnimatedPriceText)d;
        string next = ((string)e.NewValue).Replace(" / month", "");
        AutomationProperties.SetName(owner, (string)e.NewValue);
        owner._suffix.Visibility = next is "$0" or "$0.00" ? Visibility.Collapsed : Visibility.Visible;
        bool animate = owner.IsLoaded && !AnimationHelper.ReducedMotion && owner._shown.Length > 0;
        owner.Apply(next, animate);
    }

    private void Apply(string next, bool animate)
    {
        // Align from the right so "$9.99" → "$12.49" keeps the cents in place.
        int offset = next.Length - _shown.Length;
        var newCells = new List<Grid>(next.Length);

        for (int i = 0; i < next.Length; i++)
        {
            int oldIndex = i - offset;
            Grid? cell = oldIndex >= 0 && oldIndex < _cells.Count ? _cells[oldIndex] : null;
            char oldChar = oldIndex >= 0 && oldIndex < _shown.Length ? _shown[oldIndex] : '\0';

            if (cell is null)
            {
                cell = new Grid();
                var glyph = MakeGlyph(next[i]);
                cell.Children.Add(glyph);
                if (animate) AnimationHelper.RollIn(glyph, 8);
            }
            else if (oldChar != next[i])
            {
                var previous = cell.Children.Count > 0 ? cell.Children[^1] : null;
                var glyph = MakeGlyph(next[i]);
                cell.Children.Add(glyph);
                if (animate && previous is not null)
                {
                    AnimationHelper.RollOut(previous, -8, () => cell.Children.Remove(previous));
                    AnimationHelper.RollIn(glyph, 8);
                }
                else if (previous is not null)
                {
                    cell.Children.Remove(previous);
                }
            }
            newCells.Add(cell);
        }

        _digits.Children.Clear();
        foreach (var cell in newCells) _digits.Children.Add(cell);
        _cells.Clear();
        _cells.AddRange(newCells);
        _shown = next;
    }
}
