using System;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// RichTextBlock that highlights all search query matches in yellow.
/// Mirrors macOS <c>highlightAllMatches(in:query:)</c> in <c>TranscriptPanelView.swift</c>.
/// <para>
/// Bind <see cref="SourceText"/> to the transcript bubble text and
/// <see cref="SearchQuery"/> to the active search query.
/// When the query is empty the block renders as a plain RichTextBlock with no overhead.
/// </para>
/// </summary>
public sealed class HighlightTextBlock : ContentControl
{
    private readonly RichTextBlock _rtb = new();
    // ── Source text ───────────────────────────────────────────────────────

    public static readonly DependencyProperty SourceTextProperty =
        DependencyProperty.Register(nameof(SourceText), typeof(string), typeof(HighlightTextBlock),
            new PropertyMetadata(string.Empty, OnPropertyUpdated));

    public string SourceText
    {
        get => (string)GetValue(SourceTextProperty);
        set => SetValue(SourceTextProperty, value);
    }

    // ── Highlight term ────────────────────────────────────────────────────

    public static readonly DependencyProperty HighlightTermProperty =
        DependencyProperty.Register(nameof(HighlightTerm), typeof(string), typeof(HighlightTextBlock),
            new PropertyMetadata(string.Empty, OnPropertyUpdated));

    public string HighlightTerm
    {
        get => (string)GetValue(HighlightTermProperty);
        set => SetValue(HighlightTermProperty, value);
    }

    // ── SearchQuery — x:Bind convenience alias ────────────────────────────

    public static readonly DependencyProperty SearchQueryProperty =
        DependencyProperty.Register(nameof(SearchQuery), typeof(string), typeof(HighlightTextBlock),
            new PropertyMetadata(string.Empty, OnSearchQueryChanged));

    public string SearchQuery
    {
        get => (string)GetValue(SearchQueryProperty);
        set => SetValue(SearchQueryProperty, value);
    }

    private static void OnSearchQueryChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is HighlightTextBlock b)
            b.HighlightTerm = (string?)e.NewValue ?? string.Empty;
    }

    public HighlightTextBlock()
    {
        Content = _rtb;
    }

    // ── Change callback ───────────────────────────────────────────────────

    private static void OnPropertyUpdated(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is HighlightTextBlock b) b.Render();
    }

    // ── Render ────────────────────────────────────────────────────────────

    private void Render()
    {
        _rtb.Blocks.Clear();
        _rtb.TextHighlighters.Clear();

        var text = SourceText ?? string.Empty;
        var term = HighlightTerm ?? string.Empty;

        // Always place the whole text in a single Run for layout stability.
        var para = new Paragraph();
        para.Inlines.Add(new Run { Text = text });
        _rtb.Blocks.Add(para);

        if (string.IsNullOrEmpty(term) || string.IsNullOrEmpty(text))
            return;

        // WinUI's TextHighlighter takes absolute character positions within the flat text.
        // Build ONE highlighter with ALL match ranges so we avoid duplicates.
        var highlighter = new TextHighlighter
        {
            Background = new SolidColorBrush(Windows.UI.Color.FromArgb(220, 253, 224,  71)), // yellow-300
            Foreground  = new SolidColorBrush(Windows.UI.Color.FromArgb(255,  20,  20,  20))  // near-black
        };

        int start = 0;
        while (start < text.Length)
        {
            int pos = text.IndexOf(term, start, StringComparison.OrdinalIgnoreCase);
            if (pos < 0) break;
            highlighter.Ranges.Add(new TextRange { StartIndex = pos, Length = term.Length });
            start = pos + term.Length;
        }

        if (highlighter.Ranges.Count > 0)
            _rtb.TextHighlighters.Add(highlighter);
    }
}
