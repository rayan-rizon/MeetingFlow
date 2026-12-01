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
public sealed partial class FormattedResponseText : ContentControl
{
    private readonly RichTextBlock _rtb = new();
    public static readonly DependencyProperty MarkdownTextProperty = DependencyProperty.Register(nameof(MarkdownText), typeof(string), typeof(FormattedResponseText), new PropertyMetadata("", OnTextChanged));
    public string MarkdownText { get => (string)GetValue(MarkdownTextProperty); set => SetValue(MarkdownTextProperty, value); }

    public static readonly DependencyProperty ResponseFontSizeProperty = DependencyProperty.Register(nameof(ResponseFontSize), typeof(double), typeof(FormattedResponseText), new PropertyMetadata(14.0, OnTextChanged));
    public double ResponseFontSize { get => (double)GetValue(ResponseFontSizeProperty); set => SetValue(ResponseFontSizeProperty, value); }

    /// <summary>
    /// Tint the line to say first and the example in a finished answer (macOS
    /// highlightKeyLines). Off for streaming text, so tints never jump.
    /// </summary>
    public static readonly DependencyProperty HighlightsKeyLinesProperty = DependencyProperty.Register(nameof(HighlightsKeyLines), typeof(bool), typeof(FormattedResponseText), new PropertyMetadata(false, OnTextChanged));
    public bool HighlightsKeyLines { get => (bool)GetValue(HighlightsKeyLinesProperty); set => SetValue(HighlightsKeyLinesProperty, value); }

    /// <summary>Refined layout: the line to say first sits in a soft white box (macOS highlightKeyLines, white 14% background,
    /// white text). Needs HighlightsKeyLines.</summary>
    public static readonly DependencyProperty SoftBoxLeadProperty = DependencyProperty.Register(nameof(SoftBoxLead), typeof(bool), typeof(FormattedResponseText), new PropertyMetadata(false, OnTextChanged));
    public bool SoftBoxLead { get => (bool)GetValue(SoftBoxLeadProperty); set => SetValue(SoftBoxLeadProperty, value); }

    private static void OnTextChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is FormattedResponseText block)
            block.RenderMarkdown();
    }

    private readonly ContentPresenter _diagramHost = new()
    {
        Margin = new Thickness(0, 10, 0, 0)
    };
    public FormattedResponseText()
    {
        _rtb.FontFamily = new FontFamily("Segoe UI Variable Text");
        _rtb.FontWeight = FontWeights.Normal;
        _rtb.IsTextSelectionEnabled = true;
        _rtb.TextWrapping = TextWrapping.Wrap;
        // Bound, not inherited: the inherited colour fell back to the theme's near-black whenever the
        // text rendered before the window's theme resolved, leaving dark text on the dark glass.
        _rtb.SetBinding(RichTextBlock.ForegroundProperty, new Microsoft.UI.Xaml.Data.Binding { Source = this, Path = new PropertyPath(nameof(Foreground)) });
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
        if (string.IsNullOrEmpty(text))
        {
            UpdateReveal();
            return;
        }
        text = PrepareDiagram(text);
        // A bullet run on after a sentence ("...servers. - Each request...") goes on its own line.
        text = Regex.Replace(text, @"(?<=[.!?:])[ \t]+[-*•][ \t]+(?=[A-Z])", "\n- ");
        var lines = text.Split('\n');
        var leadIndex = LeadLineIndex(lines);
        List<KeyLine> keyLines = HighlightsKeyLines ? KeyLines(lines) : new();
        for (var index = 0; index < lines.Length; index++)
        {
            RenderLine(lines[index].TrimEnd(), index, leadIndex, keyLines);
        }

        ApplyCueWash();
        if (SoftBoxLead && HighlightsKeyLines) ApplyLeadBox(keyLines);
        UpdateReveal();
    }

    internal const byte LeadBoxAlpha = 0x24; // 0.14

    /// <summary>The soft box behind the lead sentence. Like the cue wash, a failure only costs the box.</summary>
    private void ApplyLeadBox(List<KeyLine> keyLines)
    {
        try
        {
            var lead = keyLines.FirstOrDefault(k => !k.IsExample && k.Length > 0);
            if (lead.Length <= 0) return;
            var offset = 0;
            var block = 0;
            foreach (var b in _rtb.Blocks)
            {
                if (block == lead.Line) break;
                offset += (b is Paragraph p ? PlainLength(p.Inlines) : 0) + 1;
                block++;
            }
            if (block != lead.Line || _rtb.Blocks[block] is not Paragraph target) return;
            // A bullet line starts with its own "•  " run, which the key-line start does not count.
            var prefix = target.Inlines.Count > 0 && target.Inlines[0] is Run first && first.Text == "•  " ? first.Text.Length : 0;
            var isLight = ActualTheme == ElementTheme.Light;
            var box = new TextHighlighter
            {
                Background = new SolidColorBrush(isLight
                    ? Windows.UI.Color.FromArgb(18, 0x00, 0x00, 0x00)
                    : Windows.UI.Color.FromArgb(LeadBoxAlpha, 0xFF, 0xFF, 0xFF)),
                Foreground = Foreground is SolidColorBrush fgBrush
                    ? new SolidColorBrush(fgBrush.Color)
                    : new SolidColorBrush(isLight ? Windows.UI.Color.FromArgb(255, 0x1F, 0x1C, 0x1A) : Microsoft.UI.Colors.White),
            };
            box.Ranges.Add(new TextRange { StartIndex = offset + prefix + lead.Start, Length = lead.Length });
            _rtb.TextHighlighters.Add(box);
        }
        catch (Exception)
        {
        // Pointers and offsets need laid-out text; keep the plain lead line.
        }
    }

    private static int PlainLength(InlineCollection inlines)
    {
        var length = 0;
        foreach (var inline in inlines)
        {
            switch (inline)
            {
                case Run run: length += run.Text.Length; break;
                case Span span: length += PlainLength(span.Inlines); break;
                default: length++; break;
            }
        }
        return length;
    }

    /// <summary>
    /// One TextHighlighter behind every cue. Run has no background, so the wash is
    /// positioned by each cue's own TextPointers once its runs are inside the block.
    /// A failure only costs the wash: the guillemets still mark the cue.
    /// </summary>
    private void ApplyCueWash()
    {
        if (_cueRuns.Count == 0)
            return;
        try
        {
            var wash = new TextHighlighter
            {
                Background = new SolidColorBrush(Windows.UI.Color.FromArgb(CueWashAlpha, 0xFF, 0x55, 0x00)),
                // The highlighter paints the words too, in its own default (a dark tone). macOS keeps them at the
                // full answer colour (Color.primary), so the cue reads above 10:1 on its wash.
                Foreground = Foreground is SolidColorBrush answer ? new SolidColorBrush(answer.Color) : new SolidColorBrush(Microsoft.UI.Colors.White),
            };
            foreach (var(open, close)in _cueRuns)
            {
                AddCueWashRange(wash, open, close);
            }

            if (wash.Ranges.Count > 0)
                _rtb.TextHighlighters.Add(wash);
        }
        catch (Exception)
        {
        // Pointers are unavailable until the text is laid out; keep the plain cue.
        }
    }

    /// <summary>
    /// Where a run starts in the block text a <see cref = "TextHighlighter"/> indexes: plain characters, one for
    /// each paragraph break and line break. <c>TextPointer.Offset</c> also counts the element boundaries, which
    /// pushed every wash further right of its cue.
    /// </summary>
    private int PlainOffset(Run target)
    {
        var position = 0;
        foreach (var block in _rtb.Blocks)
        {
            if (block is Paragraph paragraph && WalkPlain(paragraph.Inlines, target, ref position))
                return position;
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
                case Run run when ReferenceEquals(run, target):
                    return true;
                case Run run:
                    position += run.Text.Length;
                    break;
                case Span span when WalkPlain(span.Inlines, target, ref position):
                    return true;
                case Span:
                    break;
                default:
                    position++;
                    break; // LineBreak, InlineUIContainer
            }
        }

        return false;
    }

    /// <summary>How much larger the bold opening line reads than the body.</summary>
    internal const double LeadLineBoost = 2;
    // Five points of leading on the regular body font (Mac StreamingResponseView, 7 before the reading-density pass: 15 px reads at 23, not 25).
    internal static double AnswerLineHeight(double fontSize) => Math.Ceiling(fontSize * 1.2 + 5);
    /// <summary>A stretch of one line to tint: the lead sentence or the first example.</summary>
    internal readonly record struct KeyLine(int Line, int Start, int Length, bool IsExample);
    private static readonly Regex SentenceEnd = new(@"[.!?][»”’""')\]]*(?=\s|$)", RegexOptions.Compiled);
    private static readonly Regex ExampleSentence = new(@"(?:^|(?<=[.!?][»”’""')\]]?\s))((?:for example|for instance|one example|as an example|a good example|to give an example)\b[^\n]*?[.!?][»”’""')\]]*)(?=\s|$)", RegexOptions.Compiled | RegexOptions.IgnoreCase);
    private static readonly Regex FillInCue = new("«[^»\\n]+»", RegexOptions.Compiled);
    private string PrepareDiagram(string text)
    {
        // A design answer ends with a Mermaid block: the prose is shown as text
        // and the block as a drawn diagram (or a placeholder while it streams).
        if (text.Contains("```"))
        {
            var split = MeetingFlowCoreMethods.SplitAnswerDiagram(text);
            text = split.prose;
            if (split.diagram is { } diagram)
                _diagramHost.Content = AnswerDiagramView.Create(diagram, Math.Max(ResponseFontSize - 2, 10));
            else if (split.drawing)
                _diagramHost.Content = new TextBlock
                {
                    Text = "Drawing diagram…",
                    FontSize = Math.Max(ResponseFontSize - 2, 10),
                    Opacity = 0.6
                };
        }

        return text;
    }

    private void RenderLine(string line, int index, int leadIndex, List<KeyLine> keyLines)
    {
        if (string.IsNullOrWhiteSpace(line))
        {
            // Empty line → spacing paragraph
            var spacer = new Paragraph
            {
                Margin = new Thickness(0, 4, 0, 4)
            };
            spacer.Inlines.Add(new Run { Text = " " });
            _rtb.Blocks.Add(spacer);
            return;
        }

        var paragraph = new Paragraph
        {
            FontSize = ResponseFontSize,
            LineHeight = AnswerLineHeight(ResponseFontSize)
        };
        // Bullet detection
        if (IsDisplayBullet(line.TrimStart()))
        {
            var bulletText = Regex.Replace(line.TrimStart(), @"^[-•]\s|^\d+\.\s", "");
            paragraph.Margin = new Thickness(12, 2, 0, 2);
            paragraph.Inlines.Add(new Run { Text = "•  " });
            AddHighlightedInlines(paragraph.Inlines, new AnswerLine(index, bulletText), keyLines);
        }
        else
        {
            ApplyLeadLineStyle(paragraph, line, index, leadIndex);
            AddHighlightedInlines(paragraph.Inlines, new AnswerLine(index, line), keyLines);
        }

        _rtb.Blocks.Add(paragraph);
    }

    private void ApplyLeadLineStyle(Paragraph paragraph, string line, int index, int leadIndex)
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
    }

    private static bool IsDisplayBullet(string trimmed) => trimmed.StartsWith("- ") || trimmed.StartsWith("• ") || Regex.IsMatch(trimmed, @"^\d+\.\s");
    private void AddCueWashRange(TextHighlighter wash, Run open, Run close)
    {
        var start = PlainOffset(open);
        var end = PlainOffset(close);
        if (start < 0 || end < 0)
            return;
        var length = end + close.Text.Length - start;
        if (length > 0)
            wash.Ranges.Add(new TextRange { StartIndex = start, Length = length });
    }
}
