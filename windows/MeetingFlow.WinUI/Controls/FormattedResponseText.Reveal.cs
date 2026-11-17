using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;
using MeetingFlow.WinUI.Services;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Word arrival for streamed answers (macOS TextArrivalTracker + WordRevealRenderer): text that has just
/// arrived starts at 15 percent opacity and resolves to full over 350 ms on a cubic ease-out, so a streaming
/// answer settles in instead of snapping in token by token. Only for append-only growth: a rewrite, a
/// bulk load (history, a finished answer) or Reduce Motion shows the text at once.
/// </summary>
public sealed partial class FormattedResponseText
{
    public static readonly DependencyProperty RevealsArrivalsProperty = DependencyProperty.Register(
        nameof(RevealsArrivals), typeof(bool), typeof(FormattedResponseText), new PropertyMetadata(false));
    /// <summary>Fade newly arrived text in. On for the live streaming buffer only.</summary>
    public bool RevealsArrivals { get => (bool)GetValue(RevealsArrivalsProperty); set => SetValue(RevealsArrivalsProperty, value); }

    /// <summary>Text that arrives in one piece longer than this is a load, not a stream, and is not revealed.</summary>
    private const int BulkArrivalLimit = 160;

    private readonly record struct Arrival(int Start, int End, long AtMs);
    private sealed class Fading
    {
        public required Run Run;
        public required long AtMs;
        public required bool HadLocalForeground;
        public Brush? Original;
        public Color Base;
    }

    private static readonly Stopwatch RevealClock = Stopwatch.StartNew();
    private string _revealPlain = "";
    private readonly List<Arrival> _arrivals = new();
    private readonly List<Fading> _fading = new();
    private DispatcherTimer? _revealTimer;

    private void UpdateReveal()
    {
        _fading.Clear();
        if (!RevealsArrivals || AnimationHelper.ReducedMotion)
        {
            _revealPlain = "";
            _arrivals.Clear();
            _revealTimer?.Stop();
            return;
        }

        var plain = PlainText();
        var old = _revealPlain;
        _revealPlain = plain;
        var now = RevealClock.ElapsedMilliseconds;
        if (plain.Length > old.Length && plain.StartsWith(old, StringComparison.Ordinal))
        {
            if (old.Length == 0 && plain.Length > BulkArrivalLimit) _arrivals.Clear();
            else _arrivals.Add(new Arrival(old.Length, plain.Length, now));
        }
        else if (!string.Equals(plain, old, StringComparison.Ordinal))
        {
            _arrivals.Clear(); // a rewrite: nothing new to introduce
        }

        _arrivals.RemoveAll(a => now - a.AtMs >= OverlayMotionPolicy.WordRevealMs);
        if (_arrivals.Count == 0) { _revealTimer?.Stop(); return; }

        try
        {
            var position = 0;
            foreach (var block in _rtb.Blocks)
            {
                if (block is Paragraph paragraph) RevealWalk(paragraph.Inlines, ref position);
                position++;
            }
        }
        catch (Exception)
        {
            // Splitting runs is cosmetic: on any failure the text simply shows at full strength.
            RestoreAll();
            return;
        }

        PaintFading(now);
        if (_fading.Count == 0) return;
        if (_revealTimer is null)
        {
            _revealTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(16) };
            _revealTimer.Tick += (_, _) => PaintFading(RevealClock.ElapsedMilliseconds);
            Unloaded += (_, _) => _revealTimer?.Stop();
        }
        _revealTimer.Start();
    }

    /// <summary>The block text as the highlighters index it: runs, with one character per paragraph or line break.</summary>
    private string PlainText()
    {
        var text = new StringBuilder();
        foreach (var block in _rtb.Blocks)
        {
            if (block is Paragraph paragraph) AppendPlain(paragraph.Inlines, text);
            text.Append('\n');
        }
        return text.ToString();
    }

    private static void AppendPlain(InlineCollection inlines, StringBuilder text)
    {
        foreach (var inline in inlines)
        {
            switch (inline)
            {
                case Run run: text.Append(run.Text); break;
                case Span span: AppendPlain(span.Inlines, text); break;
                default: text.Append('\n'); break;
            }
        }
    }

    private void RevealWalk(InlineCollection inlines, ref int position)
    {
        for (var index = 0; index < inlines.Count; index++)
        {
            switch (inlines[index])
            {
                case Run run:
                    var start = position;
                    var end = start + run.Text.Length;
                    position = end;
                    index += SplitAndRegister(inlines, index, run, start, end);
                    break;
                case Span span:
                    RevealWalk(span.Inlines, ref position);
                    break;
                default:
                    position++;
                    break;
            }
        }
    }

    /// <summary>Cut a run at every arrival edge inside it and register the pieces that are still resolving. Returns how many runs were inserted after it.</summary>
    private int SplitAndRegister(InlineCollection inlines, int index, Run run, int start, int end)
    {
        if (end <= start || !_arrivals.Any(a => a.Start < end && a.End > start)) return 0;
        var cuts = new SortedSet<int> { start, end };
        foreach (var a in _arrivals)
        {
            if (a.Start > start && a.Start < end) cuts.Add(a.Start);
            if (a.End > start && a.End < end) cuts.Add(a.End);
        }

        var points = cuts.ToList();
        var text = run.Text;
        var pieces = new List<Run>();
        for (var i = 0; i + 1 < points.Count; i++)
        {
            var piece = i == 0 ? run : CloneRun(run);
            piece.Text = text.Substring(points[i] - start, points[i + 1] - points[i]);
            pieces.Add(piece);
        }
        for (var i = 1; i < pieces.Count; i++) inlines.Insert(index + i, pieces[i]);

        for (var i = 0; i < pieces.Count; i++)
        {
            var from = points[i];
            var to = points[i + 1];
            var arrival = _arrivals.Where(a => a.Start <= from && a.End >= to).OrderByDescending(a => a.AtMs).Cast<Arrival?>().FirstOrDefault();
            if (arrival is null) continue;
            var local = pieces[i].ReadLocalValue(TextElement.ForegroundProperty) != DependencyProperty.UnsetValue;
            var original = local ? pieces[i].Foreground : null;
            var baseBrush = (local ? original : _rtb.Foreground) as SolidColorBrush;
            _fading.Add(new Fading
            {
                Run = pieces[i],
                AtMs = arrival.Value.AtMs,
                HadLocalForeground = local,
                Original = original,
                Base = baseBrush?.Color ?? Microsoft.UI.Colors.White,
            });
        }
        return pieces.Count - 1;
    }

    private static Run CloneRun(Run source)
    {
        var clone = new Run
        {
            FontFamily = source.FontFamily,
            FontSize = source.FontSize,
            FontStyle = source.FontStyle,
            FontWeight = source.FontWeight,
            CharacterSpacing = source.CharacterSpacing,
            TextDecorations = source.TextDecorations,
        };
        if (source.ReadLocalValue(TextElement.ForegroundProperty) != DependencyProperty.UnsetValue)
            clone.Foreground = source.Foreground;
        return clone;
    }

    private void PaintFading(long now)
    {
        for (var i = _fading.Count - 1; i >= 0; i--)
        {
            var f = _fading[i];
            var elapsed = now - f.AtMs;
            if (elapsed >= OverlayMotionPolicy.WordRevealMs)
            {
                Restore(f);
                _fading.RemoveAt(i);
                continue;
            }
            var opacity = OverlayMotionPolicy.WordOpacity(elapsed);
            f.Run.Foreground = new SolidColorBrush(Color.FromArgb((byte)Math.Round(f.Base.A * opacity), f.Base.R, f.Base.G, f.Base.B));
        }
        if (_fading.Count == 0)
        {
            _revealTimer?.Stop();
            var cutoff = now;
            _arrivals.RemoveAll(a => cutoff - a.AtMs >= OverlayMotionPolicy.WordRevealMs);
        }
    }

    private static void Restore(Fading f)
    {
        if (f.HadLocalForeground) f.Run.Foreground = f.Original;
        else f.Run.ClearValue(TextElement.ForegroundProperty);
    }

    private void RestoreAll()
    {
        foreach (var f in _fading) Restore(f);
        _fading.Clear();
        _arrivals.Clear();
        _revealTimer?.Stop();
    }
}
