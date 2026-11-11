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
    /// <summary>
    /// The short opening line to emphasise ("Start with impact and containment."),
    /// so the gist reads in one glance (macOS FormattedResponseText.emphasizeLeadLine).
    /// Only once finished (more text follows it), at most 120 characters, not a
    /// bullet, and not already styled by the model. -1 when there is none.
    /// </summary>
    internal static int LeadLineIndex(string[] lines)
    {
        if (lines.Length < 2)
            return -1;
        var lead = lines[0].Trim();
        if (lead.Length == 0 || lead.Length > 120)
            return -1;
        if (IsLeadList(lead))
            return -1;
        if (lead.Contains('*') || lead.Contains('`'))
            return -1;
        return HasFollowingText(lines) ? 0 : -1;
    }

    /// <summary>The text a line renders, without its bullet marker.</summary>
    internal static string DisplayText(string rawLine, out bool isBullet)
    {
        var line = rawLine.TrimEnd();
        var trimmed = line.TrimStart();
        isBullet = IsDisplayBullet(trimmed);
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
        if (first < 0)
            return result;
        var leadText = DisplayText(lines[first], out var leadIsBullet);
        if (!leadIsBullet)
        {
            AddLeadKeyLine(lines, new AnswerLine(first, leadText), result);
        }

        // The first match that is not the lead: an answer that opens with
        // "One example is…" has its real example further on.
        var lead = result.Count > 0 ? result[0] : (KeyLine?)null;
        for (var index = 0; index < lines.Length; index++)
        {
            if (FindExampleKeyLine(new AnswerLine(index, lines[index]), lead) is { } example)
            {
                result.Add(example);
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
    private void AddHighlightedInlines(InlineCollection inlines, AnswerLine line, List<KeyLine> keyLines)
    {
        var text = line.Text;
        var lead = keyLines.FirstOrDefault(key => !key.IsExample);
        var hasLead = keyLines.Any(key => !key.IsExample);
        if (!hasLead)
        {
            AddFormattedInlines(inlines, text);
            return;
        }

        var isLeadHere = ContainsLead(line, lead);
        if (!isLeadHere)
        {
            AddSecondary(inlines, text);
            return;
        }

        AddLeadAndSurroundingText(inlines, text, lead);
    }

    private void AddSecondary(InlineCollection inlines, string text)
    {
        // TextPrimary at 86%, not TextSecondary: on a translucent overlay over a busy
        // call window the body must still read in one glance (macOS highlightKeyLines).
        var span = new Span();
        if (Application.Current.Resources.TryGetValue("TextPrimary", out var value) && value is SolidColorBrush brush)
            span.Foreground = new SolidColorBrush(brush.Color)
            {
                Opacity = 0.86
            };
        AddFormattedInlines(span.Inlines, text);
        inlines.Add(span);
    }

    private static bool IsLeadList(string lead) => IsDisplayBullet(lead) || lead.StartsWith("* ");
    private static void AddLeadKeyLine(string[] lines, AnswerLine line, List<KeyLine> result)
    {
        var first = line.Index;
        var leadText = line.Text;
        var start = leadText.Length - leadText.TrimStart().Length;
        var end = SentenceEnd.Match(leadText, start) is { Success: true } stop ? stop.Index + stop.Length : leadText.Length;
        var rest = leadText[end..] + string.Join(" ", lines[(first + 1)..]);
        if (end - start <= 220 && rest.Trim().Length >= 40)
            result.Add(new KeyLine(first, start, end - start, false));
    }

    private static KeyLine? FindExampleKeyLine(AnswerLine line, KeyLine? lead)
    {
        var index = line.Index;
        var text = DisplayText(line.Text, out _);
        foreach (Match match in ExampleSentence.Matches(text))
        {
            var group = match.Groups[1];
            if (group.Length > 320)
                continue;
            var overlapsLead = OverlapsLead(lead, new KeyLine(index, group.Index, group.Length, true));
            if (overlapsLead)
                continue;
            return new KeyLine(index, group.Index, group.Length, true);
        }

        return null;
    }

    private static bool HasFollowingText(string[] lines)
    {
        for (var i = 1; i < lines.Length; i++)
            if (!string.IsNullOrWhiteSpace(lines[i]))
                return true;
        return false;
    }

    private static bool OverlapsLead(KeyLine? lead, KeyLine example) => lead is { } l && l.Line == example.Line && example.Start < l.Start + l.Length && l.Start < example.Start + example.Length;
    private readonly record struct AnswerLine(int Index, string Text);

    private void AddLeadAndSurroundingText(InlineCollection inlines, string text, KeyLine lead)
    {
        if (lead.Start > 0)
            AddSecondary(inlines, text[..lead.Start]);
        AddFormattedInlines(inlines, text.Substring(lead.Start, lead.Length));
        if (lead.Start + lead.Length < text.Length)
            AddSecondary(inlines, text[(lead.Start + lead.Length)..]);
    }

    private static bool ContainsLead(AnswerLine line, KeyLine lead) =>
        lead.Line == line.Index && lead.Start >= 0 && lead.Start + lead.Length <= line.Text.Length;
}
