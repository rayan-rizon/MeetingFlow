using System;
using System.Collections.Generic;
using System.Text.RegularExpressions;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;
using uniffi.meeting_flow_core;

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

    /// <summary>
    /// Tint the line to say first and the example in a finished answer (macOS
    /// highlightKeyLines). Off for streaming text, so tints never jump.
    /// </summary>
    public static readonly DependencyProperty HighlightsKeyLinesProperty =
        DependencyProperty.Register(nameof(HighlightsKeyLines), typeof(bool), typeof(FormattedResponseText),
            new PropertyMetadata(false, OnTextChanged));

    public bool HighlightsKeyLines
    {
        get => (bool)GetValue(HighlightsKeyLinesProperty);
        set => SetValue(HighlightsKeyLinesProperty, value);
    }

    private static void OnTextChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is FormattedResponseText block) block.RenderMarkdown();
    }

    private readonly ContentPresenter _diagramHost = new() { Margin = new Thickness(0, 10, 0, 0) };

    public FormattedResponseText()
    {
        _rtb.IsTextSelectionEnabled = true;
        _rtb.TextWrapping = TextWrapping.Wrap;
        var stack = new StackPanel();
        stack.Children.Add(_rtb);
        stack.Children.Add(_diagramHost);
        Content = stack;
    }

    private void RenderMarkdown()
    {
        _rtb.Blocks.Clear();
        _diagramHost.Content = null;
        var text = MarkdownText;
        if (string.IsNullOrEmpty(text)) return;

        // A design answer ends with a Mermaid block: the prose is shown as text
        // and the block as a drawn diagram (or a placeholder while it streams).
        if (text.Contains("```"))
        {
            var split = MeetingFlowCoreMethods.SplitAnswerDiagram(text);
            text = split.prose;
            if (split.diagram is { } diagram)
                _diagramHost.Content = AnswerDiagramView.Create(diagram, Math.Max(ResponseFontSize - 2, 10));
            else if (split.drawing)
                _diagramHost.Content = new TextBlock { Text = "Drawing diagram…", FontSize = Math.Max(ResponseFontSize - 2, 10), Opacity = 0.6 };
        }

        // A bullet run on after a sentence ("...servers. - Each request...") goes on its own line.
        text = Regex.Replace(text, @"(?<=[.!?:])[ \t]+[-*•][ \t]+(?=[A-Z])", "\n- ");
        var lines = text.Split('\n');
        var leadIndex = LeadLineIndex(lines);
        List<KeyLine> keyLines = HighlightsKeyLines ? KeyLines(lines) : new();
        for (var index = 0; index < lines.Length; index++)
        {
            var line = lines[index].TrimEnd();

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
                AddHighlightedInlines(paragraph.Inlines, bulletText, keyLines, index);
            }
            else
            {
                if (index == leadIndex) paragraph.FontWeight = FontWeights.SemiBold;
                AddHighlightedInlines(paragraph.Inlines, line, keyLines, index);
            }

            _rtb.Blocks.Add(paragraph);
        }
    }

    /// <summary>
    /// The short opening line to emphasise ("Start with impact and containment."),
    /// so the gist reads in one glance (macOS FormattedResponseText.emphasizeLeadLine).
    /// Only once finished (more text follows it), at most 120 characters, not a
    /// bullet, and not already styled by the model. -1 when there is none.
    /// </summary>
    internal static int LeadLineIndex(string[] lines)
    {
        if (lines.Length < 2) return -1;
        var lead = lines[0].Trim();
        if (lead.Length == 0 || lead.Length > 120) return -1;
        if (lead.StartsWith("- ") || lead.StartsWith("• ") || lead.StartsWith("* ") || Regex.IsMatch(lead, @"^\d+\.\s")) return -1;
        if (lead.Contains('*') || lead.Contains('`')) return -1;
        for (var i = 1; i < lines.Length; i++)
            if (!string.IsNullOrWhiteSpace(lines[i])) return 0;
        return -1;
    }

    /// <summary>A stretch of one line to tint: the lead sentence or the first example.</summary>
    internal readonly record struct KeyLine(int Line, int Start, int Length, bool IsExample);

    private static readonly Regex SentenceEnd = new(@"[.!?](?=\s|$)", RegexOptions.Compiled);
    private static readonly Regex ExampleSentence = new(
        @"(?:^|(?<=[.!?]\s))((?:for example|for instance|one example|as an example|a good example|to give an example)\b[^\n]*?[.!?])(?=\s|$)",
        RegexOptions.Compiled | RegexOptions.IgnoreCase);

    /// <summary>The text a line renders, without its bullet marker.</summary>
    internal static string DisplayText(string rawLine, out bool isBullet)
    {
        var line = rawLine.TrimEnd();
        var trimmed = line.TrimStart();
        isBullet = trimmed.StartsWith("- ") || trimmed.StartsWith("• ") || Regex.IsMatch(trimmed, @"^\d+\.\s");
        return isBullet ? Regex.Replace(trimmed, @"^[-•]\s|^\d+\.\s", "") : line;
    }

    /// <summary>
    /// macOS FormattedResponseText.keyLineRanges: the opening sentence (what to say
    /// first) and the first example sentence. Nothing for a one-sentence answer.
    /// </summary>
    internal static List<KeyLine> KeyLines(string[] lines)
    {
        var result = new List<KeyLine>();
        var first = Array.FindIndex(lines, line => !string.IsNullOrWhiteSpace(line));
        if (first < 0) return result;
        var leadText = DisplayText(lines[first], out var leadIsBullet);
        if (!leadIsBullet)
        {
            var start = leadText.Length - leadText.TrimStart().Length;
            var end = SentenceEnd.Match(leadText, start) is { Success: true } stop ? stop.Index + 1 : leadText.Length;
            var rest = leadText[end..] + string.Join(" ", lines[(first + 1)..]);
            if (end - start <= 220 && rest.Trim().Length >= 40) result.Add(new KeyLine(first, start, end - start, false));
        }
        // The first match that is not the lead: an answer that opens with
        // "One example is…" has its real example further on.
        var lead = result.Count > 0 ? result[0] : (KeyLine?)null;
        for (var index = 0; index < lines.Length; index++)
        {
            var text = DisplayText(lines[index], out _);
            foreach (Match match in ExampleSentence.Matches(text))
            {
                var group = match.Groups[1];
                if (group.Length > 320) continue;
                var overlapsLead = lead is { } l && l.Line == index &&
                    group.Index < l.Start + l.Length && l.Start < group.Index + group.Length;
                if (overlapsLead) continue;
                result.Add(new KeyLine(index, group.Index, group.Length, true));
                return result;
            }
        }
        return result;
    }

    /// <summary>
    /// A Run has no background, so the tint is a coloured span — the same way the
    /// «your name» cues are marked on Windows.
    /// </summary>
    private void AddHighlightedInlines(InlineCollection inlines, string text, List<KeyLine> keyLines, int lineIndex)
    {
        var position = 0;
        foreach (var key in keyLines)
        {
            if (key.Line != lineIndex || key.Start < position || key.Start + key.Length > text.Length) continue;
            if (key.Start > position) AddFormattedInlines(inlines, text[position..key.Start]);
            // Soft tinted text at body weight (macOS KeyLineTone): bold made the line
            // harder to read and an underline read as a link.
            var span = new Span { Foreground = AccentBrush(key.IsExample ? "AccentGreen" : "AccentBlue") };
            AddFormattedInlines(span.Inlines, text.Substring(key.Start, key.Length));
            inlines.Add(span);
            position = key.Start + key.Length;
        }
        if (position < text.Length) AddFormattedInlines(inlines, text[position..]);
    }

    private static Brush AccentBrush(string key) =>
        Application.Current.Resources.TryGetValue(key, out var value) && value is Brush brush
            ? brush
            : new SolidColorBrush(key == "AccentGreen"
                ? Windows.UI.Color.FromArgb(0xFF, 0x62, 0xCF, 0x91)
                : Windows.UI.Color.FromArgb(0xFF, 0x7D, 0xD3, 0xFC));

    private void AddFormattedInlines(InlineCollection inlines, string text)
    {
        // Parse bold (**text**), italic (*text*), and inline code (`text`)
        var pattern = @"(\*\*(.+?)\*\*)|(\*(.+?)\*)|(`(.+?)`)";
        int lastIndex = 0;

        foreach (Match match in Regex.Matches(text, pattern))
        {
            // Add text before the match
            if (match.Index > lastIndex)
            {
                AddPlainRuns(inlines, text[lastIndex..match.Index]);
            }

            if (match.Groups[2].Success)
            {
                // Bold
                inlines.Add(new Run
                {
                    Text = match.Groups[2].Value,
                    // Semibold, not bold: emphasis that still reads as body text.
                    FontWeight = FontWeights.SemiBold
                });
            }
            else if (match.Groups[4].Success)
            {
                // Italic
                inlines.Add(new Run
                {
                    Text = match.Groups[4].Value,
                    FontStyle = Windows.UI.Text.FontStyle.Italic
                });
            }
            else if (match.Groups[6].Success)
            {
                // Inline code
                inlines.Add(new Run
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
            AddPlainRuns(inlines, text[lastIndex..]);
        }
    }

    private static readonly Regex FillInCue = new("«[^»\\n]+»", RegexOptions.Compiled);

    /// <summary>
    /// A «your name» cue marks a fact the app does not know: the speaker says the real
    /// answer in its place. Coloured so it cannot be read out by mistake (macOS parity:
    /// FormattedResponseText.highlightFillInCues). A Run has no background, so the
    /// orange foreground and semibold weight carry the highlight.
    /// </summary>
    private static void AddPlainRuns(InlineCollection inlines, string text)
    {
        int last = 0;
        foreach (Match cue in FillInCue.Matches(text))
        {
            if (cue.Index > last)
                inlines.Add(new Run { Text = text[last..cue.Index] });
            inlines.Add(new Run
            {
                Text = cue.Value,
                FontWeight = FontWeights.SemiBold,
                Foreground = Application.Current.Resources.TryGetValue("AccentOrange", out var orange) && orange is Brush brush
                    ? brush
                    : new SolidColorBrush(Windows.UI.Color.FromArgb(0xFF, 0xFF, 0x55, 0x00)),
            });
            last = cue.Index + cue.Length;
        }
        if (last < text.Length)
            inlines.Add(new Run { Text = text[last..] });
    }
}
