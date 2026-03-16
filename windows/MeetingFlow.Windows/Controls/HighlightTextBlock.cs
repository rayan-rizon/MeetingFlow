using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;

namespace MeetingFlow.Windows.Controls;

/// <summary>
/// TextBlock that highlights occurrences of a search term with a yellow background.
/// Matches macOS transcript search highlighting behavior.
/// </summary>
public class HighlightTextBlock : TextBlock
{
    private static readonly Brush HighlightBrush = new SolidColorBrush(Color.FromArgb(0x99, 0xFF, 0xE0, 0x40));

    public static readonly DependencyProperty FullTextProperty =
        DependencyProperty.Register(nameof(FullText), typeof(string), typeof(HighlightTextBlock),
            new PropertyMetadata(string.Empty, OnTextOrTermChanged));

    public static readonly DependencyProperty HighlightTermProperty =
        DependencyProperty.Register(nameof(HighlightTerm), typeof(string), typeof(HighlightTextBlock),
            new PropertyMetadata(string.Empty, OnTextOrTermChanged));

    public string FullText
    {
        get => (string)GetValue(FullTextProperty);
        set => SetValue(FullTextProperty, value);
    }

    public string HighlightTerm
    {
        get => (string)GetValue(HighlightTermProperty);
        set => SetValue(HighlightTermProperty, value);
    }

    private static void OnTextOrTermChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is HighlightTextBlock ctrl)
            ctrl.UpdateInlines();
    }

    private void UpdateInlines()
    {
        Inlines.Clear();
        var text = FullText ?? string.Empty;

        if (string.IsNullOrEmpty(text))
            return;

        if (string.IsNullOrWhiteSpace(HighlightTerm))
        {
            Inlines.Add(new Run(text));
            return;
        }

        int pos = 0;
        var term = HighlightTerm;
        while (pos < text.Length)
        {
            int idx = text.IndexOf(term, pos, StringComparison.OrdinalIgnoreCase);
            if (idx < 0)
            {
                Inlines.Add(new Run(text[pos..]));
                break;
            }

            if (idx > pos)
                Inlines.Add(new Run(text[pos..idx]));

            Inlines.Add(new Run(text[idx..(idx + term.Length)]) { Background = HighlightBrush });
            pos = idx + term.Length;
        }
    }
}
