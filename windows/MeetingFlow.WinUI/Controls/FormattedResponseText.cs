using System;
using System.Collections.Generic;
using System.Linq;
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
        _rtb.FontFamily = new FontFamily("Segoe UI Variable Text");
        _rtb.FontWeight = FontWeights.Normal;
        _rtb.IsTextSelectionEnabled = true;
        _rtb.TextWrapping = TextWrapping.Wrap;
        // Bound, not inherited: the inherited colour fell back to the theme's near-black whenever the
        // text rendered before the window's theme resolved, leaving dark text on the dark glass.
        _rtb.SetBinding(RichTextBlock.ForegroundProperty,
            new Microsoft.UI.Xaml.Data.Binding { Source = this, Path = new PropertyPath(nameof(Foreground)) });
        var stack = new StackPanel();
        stack.Children.Add(_rtb);
        stack.Children.Add(_diagramHost);
        Content = stack;
    }

    /// <summary>The first and last run of every fill-in cue in the current render.</summary>
    private readonly List<(Run Open, Run Close)> _cueRuns = new();

    /// <summary>
    /// Strength of the warm wash behind a fill-in cue (macOS cueWashOpacity). At 8% it
    /// measured 1.09:1 against the overlay, which is no highlight at all.
    /// </summary>
    internal const byte CueWashAlpha = 0x4D; // 0.30

    private void RenderMarkdown()
    {
        _rtb.Blocks.Clear();
        _rtb.TextHighlighters.Clear();
        _cueRuns.Clear();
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
                LineHeight = AnswerLineHeight(ResponseFontSize)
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
                if (index == leadIndex)
                {
                    paragraph.FontWeight = FontWeights.SemiBold;
                    // The line to say first is the largest text on the panel (macOS
                    // enlargeLeadLine); a line holding a fill-in cue stays body size.
                    if (!line.Contains('«'))
                    {
                        paragraph.FontSize = ResponseFontSize + LeadLineBoost;
                        paragraph.LineHeight = AnswerLineHeight(ResponseFontSize + LeadLineBoost);
                    }
                }
                AddHighlightedInlines(paragraph.Inlines, line, keyLines, index);
            }

            _rtb.Blocks.Add(paragraph);
        }
        ApplyCueWash();
    }

    /// <summary>
    /// One TextHighlighter behind every cue. Run has no background, so the wash is
    /// positioned by each cue's own TextPointers once its runs are inside the block.
    /// A failure only costs the wash: the guillemets still mark the cue.
    /// </summary>
    private void ApplyCueWash()
    {
        if (_cueRuns.Count == 0) return;
        try
        {
            var wash = new TextHighlighter
            {
                Background = new SolidColorBrush(Windows.UI.Color.FromArgb(CueWashAlpha, 0xFF, 0x55, 0x00)),
                // The highlighter paints the words too, in its own default (a dark tone). macOS keeps them at the
                // full answer colour (Color.primary), so the cue reads above 10:1 on its wash.
                Foreground = Foreground is SolidColorBrush answer ? new SolidColorBrush(answer.Color) : new SolidColorBrush(Microsoft.UI.Colors.White),
            };
            foreach (var (open, close) in _cueRuns)
            {
                var start = PlainOffset(open);
                var end = PlainOffset(close);
                if (start < 0 || end < 0) continue;
                var length = end + close.Text.Length - start;
                if (length > 0) wash.Ranges.Add(new TextRange { StartIndex = start, Length = length });
            }
            if (wash.Ranges.Count > 0) _rtb.TextHighlighters.Add(wash);
        }
        catch (Exception)
        {
            // Pointers are unavailable until the text is laid out; keep the plain cue.
        }
    }

    /// <summary>
    /// Where a run starts in the block text a <see cref="TextHighlighter"/> indexes: plain characters, one for
    /// each paragraph break and line break. <c>TextPointer.Offset</c> also counts the element boundaries, which
    /// pushed every wash further right of its cue.
    /// </summary>
    private int PlainOffset(Run target)
    {
        var position = 0;
        foreach (var block in _rtb.Blocks)
        {
            if (block is Paragraph paragraph && WalkPlain(paragraph.Inlines, target, ref position)) return position;
            position++;
        }
        return -1;
    }

    private static bool WalkPlain(InlineCollection inlines, Run target, ref int position)
    {
        foreach (var inline in inlines)
        {
            switch (inline)
            {
                case Run run when ReferenceEquals(run, target): return true;
                case Run run: position += run.Text.Length; break;
                case Span span when WalkPlain(span.Inlines, target, ref position): return true;
                case Span: break;
                default: position++; break; // LineBreak, InlineUIContainer
            }
        }
        return false;
    }

    /// <summary>How much larger the bold opening line reads than the body.</summary>
    internal const double LeadLineBoost = 2;

    // Mac StreamingResponseView adds seven points of leading to the regular body font.
    internal static double AnswerLineHeight(double fontSize) => Math.Ceiling(fontSize * 1.2 + 7);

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

    private static readonly Regex SentenceEnd = new(@"[.!?][»”’""')\]]*(?=\s|$)", RegexOptions.Compiled);
    private static readonly Regex ExampleSentence = new(
        @"(?:^|(?<=[.!?][»”’""')\]]?\s))((?:for example|for instance|one example|as an example|a good example|to give an example)\b[^\n]*?[.!?][»”’""')\]]*)(?=\s|$)",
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
            var end = SentenceEnd.Match(leadText, start) is { Success: true } stop ? stop.Index + stop.Length : leadText.Length;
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
    /// macOS highlightKeyLines: the line to say first keeps full brightness and the
    /// rest steps back one level (TextSecondary). No tint and no weight: blue and green
    /// read as three colours with the cues, and a semibold sentence looked heavy.
    /// </summary>
    private void AddHighlightedInlines(InlineCollection inlines, string text, List<KeyLine> keyLines, int lineIndex)
    {
        var lead = keyLines.FirstOrDefault(key => !key.IsExample);
        var hasLead = keyLines.Any(key => !key.IsExample);
        if (!hasLead)
        {
            AddFormattedInlines(inlines, text);
            return;
        }
        var isLeadHere = lead.Line == lineIndex && lead.Start >= 0 && lead.Start + lead.Length <= text.Length;
        if (!isLeadHere)
        {
            AddSecondary(inlines, text);
            return;
        }
        if (lead.Start > 0) AddSecondary(inlines, text[..lead.Start]);
        AddFormattedInlines(inlines, text.Substring(lead.Start, lead.Length));
        if (lead.Start + lead.Length < text.Length) AddSecondary(inlines, text[(lead.Start + lead.Length)..]);
    }

    private void AddSecondary(InlineCollection inlines, string text)
    {
        // TextPrimary at 86%, not TextSecondary: on a translucent overlay over a busy
        // call window the body must still read in one glance (macOS highlightKeyLines).
        var span = new Span();
        if (Application.Current.Resources.TryGetValue("TextPrimary", out var value) && value is SolidColorBrush brush)
            span.Foreground = new SolidColorBrush(brush.Color) { Opacity = 0.86 };
        AddFormattedInlines(span.Inlines, text);
        inlines.Add(span);
    }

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

            if (match.Groups[2].Success && match.Groups[2].Value.Contains('«'))
            {
                // A marked assumption inside bold keeps its mark highlight (macOS runs the
                // cue pass over the whole line); the words stay at body weight like any cue.
                var span = new Span { FontWeight = FontWeights.SemiBold };
                AddPlainRuns(span.Inlines, match.Groups[2].Value);
                inlines.Add(span);
            }
            else if (match.Groups[4].Success && match.Groups[4].Value.Contains('«'))
            {
                var span = new Span { FontStyle = Windows.UI.Text.FontStyle.Italic };
                AddPlainRuns(span.Inlines, match.Groups[4].Value);
                inlines.Add(span);
            }
            else if (match.Groups[2].Success)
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
    /// answer in its place. A warm wash behind the cue (CueWashAlpha) with body-weight words (macOS
    /// highlightFillInCues): vivid orange words, and later an underline, pulled the eye off the words said.
    /// </summary>
    private void AddPlainRuns(InlineCollection inlines, string text)
    {
        int last = 0;
        foreach (Match cue in FillInCue.Matches(text))
        {
            if (cue.Index > last)
                inlines.Add(new Run { Text = text[last..cue.Index] });
            // The words keep the answer's colour: a sentence with three orange phrases read as
            // more colour than text. Only the guillemets carry the brand colour (macOS parity).
            // Full strength and semibold (macOS parity): at 70% the thin guillemets read as a
            // dull tan, dimmer than the words they mark.
            var frame = new SolidColorBrush(Windows.UI.Color.FromArgb(0xFF, 0xFF, 0x9D, 0x5C));
            var open = new Run { Text = cue.Value[..1], Foreground = frame, FontWeight = FontWeights.SemiBold };
            var close = new Run { Text = cue.Value[^1..], Foreground = frame, FontWeight = FontWeights.SemiBold };
            inlines.Add(open);
            inlines.Add(new Run { Text = cue.Value[1..^1], FontWeight = FontWeights.Normal });
            inlines.Add(close);
            _cueRuns.Add((open, close));
            last = cue.Index + cue.Length;
        }
        if (last < text.Length)
            inlines.Add(new Run { Text = text[last..] });
    }
}
