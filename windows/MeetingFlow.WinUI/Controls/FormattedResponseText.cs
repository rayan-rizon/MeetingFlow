using System;
using System.Collections.Generic;
using System.Text.RegularExpressions;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Renders AI response text with basic markdown formatting (bold, italic, bullets, code).
/// Matches macOS FormattedResponseText.swift functionality.
/// </summary>
public sealed class FormattedResponseText : ContentControl
{
    private readonly RichTextBlock _rtb = new();
    public static readonly DependencyProperty MarkdownTextProperty =
        DependencyProperty.Register(nameof(MarkdownText), typeof(string), typeof(FormattedResponseText),
            new PropertyMetadata("", OnTextChanged));

    public string MarkdownText
    {
        get => (string)GetValue(MarkdownTextProperty);
        set => SetValue(MarkdownTextProperty, value);
    }

    public static readonly DependencyProperty ResponseFontSizeProperty =
        DependencyProperty.Register(nameof(ResponseFontSize), typeof(double), typeof(FormattedResponseText),
            new PropertyMetadata(14.0, OnTextChanged));

    public double ResponseFontSize
    {
        get => (double)GetValue(ResponseFontSizeProperty);
        set => SetValue(ResponseFontSizeProperty, value);
    }

    private static void OnTextChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is FormattedResponseText block) block.RenderMarkdown();
    }

    public FormattedResponseText()
    {
        _rtb.IsTextSelectionEnabled = true;
        _rtb.TextWrapping = TextWrapping.Wrap;
        Content = _rtb;
    }

    private void RenderMarkdown()
    {
        _rtb.Blocks.Clear();
        var text = MarkdownText;
        if (string.IsNullOrEmpty(text)) return;

        var lines = text.Split('\n');
        foreach (var rawLine in lines)
        {
            var line = rawLine.TrimEnd();

            if (string.IsNullOrWhiteSpace(line))
            {
                // Empty line → spacing paragraph
                var spacer = new Paragraph { Margin = new Thickness(0, 4, 0, 4) };
                spacer.Inlines.Add(new Run { Text = " " });
                _rtb.Blocks.Add(spacer);
                continue;
            }

            var paragraph = new Paragraph
            {
                FontSize = ResponseFontSize,
                LineHeight = ResponseFontSize * 1.7
            };

            // Bullet detection
            if (line.TrimStart().StartsWith("- ") || line.TrimStart().StartsWith("• ") ||
                Regex.IsMatch(line.TrimStart(), @"^\d+\.\s"))
            {
                var bulletText = Regex.Replace(line.TrimStart(), @"^[-•]\s|^\d+\.\s", "");
                paragraph.Margin = new Thickness(12, 2, 0, 2);
                paragraph.Inlines.Add(new Run { Text = "•  " });
                AddFormattedInlines(paragraph, bulletText);
            }
            else
            {
                AddFormattedInlines(paragraph, line);
            }

            _rtb.Blocks.Add(paragraph);
        }
    }

    private void AddFormattedInlines(Paragraph paragraph, string text)
    {
        // Parse bold (**text**), italic (*text*), and inline code (`text`)
        var pattern = @"(\*\*(.+?)\*\*)|(\*(.+?)\*)|(`(.+?)`)";
        int lastIndex = 0;

        foreach (Match match in Regex.Matches(text, pattern))
        {
            // Add text before the match
            if (match.Index > lastIndex)
            {
                paragraph.Inlines.Add(new Run { Text = text[lastIndex..match.Index] });
            }

            if (match.Groups[2].Success)
            {
                // Bold
                paragraph.Inlines.Add(new Run
                {
                    Text = match.Groups[2].Value,
                    FontWeight = FontWeights.Bold
                });
            }
            else if (match.Groups[4].Success)
            {
                // Italic
                paragraph.Inlines.Add(new Run
                {
                    Text = match.Groups[4].Value,
                    FontStyle = Windows.UI.Text.FontStyle.Italic
                });
            }
            else if (match.Groups[6].Success)
            {
                // Inline code
                paragraph.Inlines.Add(new Run
                {
                    Text = match.Groups[6].Value,
                    FontFamily = new FontFamily("Cascadia Code, Consolas"),
                    Foreground = new SolidColorBrush(Microsoft.UI.Colors.LightSkyBlue)
                });
            }

            lastIndex = match.Index + match.Length;
        }

        // Add remaining text
        if (lastIndex < text.Length)
        {
            paragraph.Inlines.Add(new Run { Text = text[lastIndex..] });
        }
    }
}
