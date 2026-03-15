using System;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;

namespace MeetingFlow.Windows.Controls;

/// <summary>
/// Markdown-aware response renderer matching macOS FormattedResponseText.swift.
/// Parses bold, italic, bullet points, and inline code into a FlowDocument.
/// </summary>
public partial class FormattedResponseText : RichTextBox
{
    public static readonly DependencyProperty MarkdownTextProperty =
        DependencyProperty.Register(
            nameof(MarkdownText),
            typeof(string),
            typeof(FormattedResponseText),
            new PropertyMetadata(string.Empty, OnMarkdownTextChanged));

    public string MarkdownText
    {
        get => (string)GetValue(MarkdownTextProperty);
        set => SetValue(MarkdownTextProperty, value);
    }

    public static readonly DependencyProperty ResponseFontSizeProperty =
        DependencyProperty.Register(
            nameof(ResponseFontSize),
            typeof(double),
            typeof(FormattedResponseText),
            new PropertyMetadata(13.0, OnMarkdownTextChanged));

    public double ResponseFontSize
    {
        get => (double)GetValue(ResponseFontSizeProperty);
        set => SetValue(ResponseFontSizeProperty, value);
    }

    public FormattedResponseText()
    {
        IsReadOnly = true;
        BorderThickness = new Thickness(0);
        Background = Brushes.Transparent;
        Padding = new Thickness(0);
        IsDocumentEnabled = true;
    }

    private static void OnMarkdownTextChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is FormattedResponseText ctrl)
            ctrl.RenderMarkdown();
    }

    private void RenderMarkdown()
    {
        var doc = new FlowDocument
        {
            FontSize = ResponseFontSize,
            FontWeight = FontWeights.Medium,
            LineHeight = ResponseFontSize * 1.6,
            PagePadding = new Thickness(0)
        };

        if (string.IsNullOrEmpty(MarkdownText))
        {
            Document = doc;
            return;
        }

        var lines = MarkdownText.Split('\n');
        Paragraph? currentPara = null;

        foreach (var rawLine in lines)
        {
            var line = rawLine.TrimEnd();

            // Bullet points: • or - or *
            if (line.TrimStart().StartsWith("• ") || line.TrimStart().StartsWith("- ") || line.TrimStart().StartsWith("* "))
            {
                var content = line.TrimStart()[2..];
                var para = new Paragraph { Margin = new Thickness(12, 2, 0, 2) };
                para.Inlines.Add(new Run("  •  ") { Foreground = FindBrush("AccentBrush") });
                AddFormattedInlines(para.Inlines, content);
                doc.Blocks.Add(para);
                currentPara = null;
                continue;
            }

            // Empty line = paragraph break
            if (string.IsNullOrWhiteSpace(line))
            {
                currentPara = null;
                continue;
            }

            // Regular line
            if (currentPara == null)
            {
                currentPara = new Paragraph { Margin = new Thickness(0, 2, 0, 2) };
                doc.Blocks.Add(currentPara);
            }
            else
            {
                currentPara.Inlines.Add(new LineBreak());
            }
            AddFormattedInlines(currentPara.Inlines, line);
        }

        Document = doc;
    }

    private void AddFormattedInlines(InlineCollection inlines, string text)
    {
        // Process **bold**, *italic*, and `code` patterns
        var pattern = BoldItalicCodeRegex();
        int lastIndex = 0;

        foreach (Match match in pattern.Matches(text))
        {
            // Add text before match
            if (match.Index > lastIndex)
                inlines.Add(new Run(text[lastIndex..match.Index]));

            if (match.Groups[1].Success) // **bold**
            {
                inlines.Add(new Bold(new Run(match.Groups[1].Value)));
            }
            else if (match.Groups[2].Success) // *italic*
            {
                inlines.Add(new Italic(new Run(match.Groups[2].Value)));
            }
            else if (match.Groups[3].Success) // `code`
            {
                var codeRun = new Run(match.Groups[3].Value)
                {
                    FontFamily = new FontFamily("Cascadia Code, Consolas, Courier New"),
                    FontSize = ResponseFontSize - 1,
                    Background = FindBrush("GlassBackgroundBrush"),
                    Foreground = FindBrush("AccentBrush")
                };
                inlines.Add(codeRun);
            }

            lastIndex = match.Index + match.Length;
        }

        // Remaining text
        if (lastIndex < text.Length)
            inlines.Add(new Run(text[lastIndex..]));
    }

    private Brush FindBrush(string key)
    {
        try { return (Brush)FindResource(key); }
        catch { return Brushes.White; }
    }

    [GeneratedRegex(@"\*\*(.+?)\*\*|\*(.+?)\*|`(.+?)`")]
    private static partial Regex BoldItalicCodeRegex();
}
