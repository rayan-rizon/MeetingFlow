using System;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// TextBlock that highlights search matches with a yellow background.
/// Matches macOS search highlighting in TranscriptPanelView.
/// </summary>
public sealed class HighlightTextBlock : RichTextBlock
{
    public static readonly DependencyProperty SourceTextProperty =
        DependencyProperty.Register(nameof(SourceText), typeof(string), typeof(HighlightTextBlock),
            new PropertyMetadata("", OnPropertyUpdated));

    public string SourceText
    {
        get => (string)GetValue(SourceTextProperty);
        set => SetValue(SourceTextProperty, value);
    }

    public static readonly DependencyProperty HighlightTermProperty =
        DependencyProperty.Register(nameof(HighlightTerm), typeof(string), typeof(HighlightTextBlock),
            new PropertyMetadata("", OnPropertyUpdated));

    public string HighlightTerm
    {
        get => (string)GetValue(HighlightTermProperty);
        set => SetValue(HighlightTermProperty, value);
    }

    private static void OnPropertyUpdated(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is HighlightTextBlock block) block.Render();
    }

    private void Render()
    {
        Blocks.Clear();
        var text = SourceText ?? "";
        var term = HighlightTerm ?? "";
        var paragraph = new Paragraph();

        if (string.IsNullOrEmpty(term) || string.IsNullOrEmpty(text))
        {
            paragraph.Inlines.Add(new Run { Text = text });
            Blocks.Add(paragraph);
            return;
        }

        int index = 0;
        while (index < text.Length)
        {
            var matchPos = text.IndexOf(term, index, StringComparison.OrdinalIgnoreCase);
            if (matchPos < 0)
            {
                paragraph.Inlines.Add(new Run { Text = text[index..] });
                break;
            }

            if (matchPos > index)
                paragraph.Inlines.Add(new Run { Text = text[index..matchPos] });

            // Highlighted run
            var span = new Span();
            var highlightRun = new Run
            {
                Text = text.Substring(matchPos, term.Length)
            };
            span.Inlines.Add(highlightRun);

            // Use a TextHighlighter for yellow highlight
            var highlighter = new TextHighlighter
            {
                Background = new SolidColorBrush(Microsoft.UI.Colors.Yellow),
                Foreground = new SolidColorBrush(Microsoft.UI.Colors.Black)
            };
            highlighter.Ranges.Add(new TextRange
            {
                StartIndex = paragraph.Inlines.Count > 0 ? matchPos : 0,
                Length = term.Length
            });

            paragraph.Inlines.Add(highlightRun);
            index = matchPos + term.Length;
        }

        Blocks.Add(paragraph);
    }
}
