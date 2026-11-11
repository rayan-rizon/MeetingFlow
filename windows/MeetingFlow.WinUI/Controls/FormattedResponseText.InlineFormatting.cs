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

public sealed partial class FormattedResponseText
{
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

            AddFormattedMatch(inlines, match);
            lastIndex = match.Index + match.Length;
        }

        // Add remaining text
        if (lastIndex < text.Length)
        {
            AddPlainRuns(inlines, text[lastIndex..]);
        }
    }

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
            var open = new Run
            {
                Text = cue.Value[..1],
                Foreground = frame,
                FontWeight = FontWeights.SemiBold
            };
            var close = new Run
            {
                Text = cue.Value[^1..],
                Foreground = frame,
                FontWeight = FontWeights.SemiBold
            };
            inlines.Add(open);
            inlines.Add(new Run { Text = cue.Value[1..^1], FontWeight = FontWeights.Normal });
            inlines.Add(close);
            _cueRuns.Add((open, close));
            last = cue.Index + cue.Length;
        }

        if (last < text.Length)
            inlines.Add(new Run { Text = text[last..] });
    }

    private void AddFormattedMatch(InlineCollection inlines, Match match)
    {
        if (match.Groups[2].Success && match.Groups[2].Value.Contains('«'))
        {
            // A marked assumption inside bold keeps its mark highlight (macOS runs the
            // cue pass over the whole line); the words stay at body weight like any cue.
            var span = new Span
            {
                FontWeight = FontWeights.SemiBold
            };
            AddPlainRuns(span.Inlines, match.Groups[2].Value);
            inlines.Add(span);
        }
        else if (match.Groups[4].Success && match.Groups[4].Value.Contains('«'))
        {
            var span = new Span
            {
                FontStyle = Windows.UI.Text.FontStyle.Italic
            };
            AddPlainRuns(span.Inlines, match.Groups[4].Value);
            inlines.Add(span);
        }
        else if (match.Groups[2].Success)
        {
            // Bold
            inlines.Add(new Run { Text = match.Groups[2].Value, // Semibold, not bold: emphasis that still reads as body text.
            FontWeight = FontWeights.SemiBold });
        }
        else if (match.Groups[4].Success)
        {
            // Italic
            inlines.Add(new Run { Text = match.Groups[4].Value, FontStyle = Windows.UI.Text.FontStyle.Italic });
        }
        else if (match.Groups[6].Success)
        {
            // Inline code
            inlines.Add(new Run { Text = match.Groups[6].Value, FontFamily = new FontFamily("Cascadia Code, Consolas"), Foreground = new SolidColorBrush(Microsoft.UI.Colors.LightSkyBlue) });
        }
    }
}
