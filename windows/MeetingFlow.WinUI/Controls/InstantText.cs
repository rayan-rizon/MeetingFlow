using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Windows.UI.Text;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// A <see cref="Control"/> that displays text with absolutely no transition animation —
/// the text swaps instantly on the UI thread, just like Apple's Dictation partial results.
/// <para>
/// Rationale: a standard <see cref="TextBlock"/> inside a storyboard or with ContentTransitions
/// causes a visible cross-fade "flash" on every 300 ms STT partial update.
/// This control bypasses all WinUI animation plumbing so the text simply appears.
/// </para>
/// <para>Mirrors macOS <c>InstantText</c> view used in <c>TranscriptPanelView.swift</c>.</para>
/// </summary>
public sealed class InstantText : ContentControl
{
    // ── Dependency Properties ─────────────────────────────────────────────

    public static readonly DependencyProperty TextProperty =
        DependencyProperty.Register(
            nameof(Text),
            typeof(string),
            typeof(InstantText),
            new PropertyMetadata(string.Empty, OnTextChanged));

    public static readonly DependencyProperty FontSizeOverrideProperty =
        DependencyProperty.Register(
            nameof(FontSizeOverride),
            typeof(double),
            typeof(InstantText),
            new PropertyMetadata(13.0, OnFontSizeOverrideChanged));

    public static readonly DependencyProperty TextWeightProperty =
        DependencyProperty.Register(
            nameof(TextWeight),
            typeof(FontWeight),
            typeof(InstantText),
            new PropertyMetadata(new FontWeight { Weight = 500 }, OnTextWeightChanged));

    public static readonly DependencyProperty MultilineAlignmentProperty =
        DependencyProperty.Register(
            nameof(MultilineAlignment),
            typeof(TextAlignment),
            typeof(InstantText),
            new PropertyMetadata(TextAlignment.Left, OnMultilineAlignmentChanged));

    // ── Template parts ────────────────────────────────────────────────────

    private TextBlock? _textBlock;

    // ── Constructor ───────────────────────────────────────────────────────

    public InstantText()
    {
        DefaultStyleKey = typeof(InstantText);
    }

    // ── Properties ────────────────────────────────────────────────────────

    public string Text
    {
        get => (string)GetValue(TextProperty);
        set => SetValue(TextProperty, value);
    }

    public double FontSizeOverride
    {
        get => (double)GetValue(FontSizeOverrideProperty);
        set => SetValue(FontSizeOverrideProperty, value);
    }

    public FontWeight TextWeight
    {
        get => (FontWeight)GetValue(TextWeightProperty);
        set => SetValue(TextWeightProperty, value);
    }

    public TextAlignment MultilineAlignment
    {
        get => (TextAlignment)GetValue(MultilineAlignmentProperty);
        set => SetValue(MultilineAlignmentProperty, value);
    }

    // ── Template ──────────────────────────────────────────────────────────

    protected override void OnApplyTemplate()
    {
        base.OnApplyTemplate();
        _textBlock = GetTemplateChild("PART_TextBlock") as TextBlock;
        if (_textBlock is null)
        {
            // Fallback: build the TextBlock ourselves if the generic template isn't loaded
            _textBlock = new TextBlock
            {
                TextWrapping = TextWrapping.Wrap,
                IsTextSelectionEnabled = false
            };
            // Replace content — works even without a ControlTemplate
            Content = _textBlock;
        }

        ApplyAllProperties();
    }

    private void ApplyAllProperties()
    {
        if (_textBlock is null) return;
        _textBlock.Text = Text ?? string.Empty;
        _textBlock.FontSize = FontSizeOverride;
        _textBlock.FontWeight = TextWeight;
        _textBlock.TextAlignment = MultilineAlignment;
    }

    // ── Change Callbacks ──────────────────────────────────────────────────

    private static void OnTextChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is InstantText self && self._textBlock is not null)
            self._textBlock.Text = (string?)e.NewValue ?? string.Empty;
    }

    private static void OnFontSizeOverrideChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is InstantText self && self._textBlock is not null && e.NewValue is double sz)
            self._textBlock.FontSize = sz;
    }

    private static void OnTextWeightChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is InstantText self && self._textBlock is not null && e.NewValue is FontWeight fw)
            self._textBlock.FontWeight = fw;
    }

    private static void OnMultilineAlignmentChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is InstantText self && self._textBlock is not null && e.NewValue is TextAlignment ta)
            self._textBlock.TextAlignment = ta;
    }
}
