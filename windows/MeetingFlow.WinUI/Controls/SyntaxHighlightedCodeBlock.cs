using System;
using System.Linq;
using System.Text.RegularExpressions;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Regex-based syntax highlighting for code blocks.
/// Matches macOS SyntaxHighlightedCodeView.
/// </summary>
public sealed class SyntaxHighlightedCodeBlock : ContentControl
{
    private readonly RichTextBlock _rtb = new();
    public static readonly DependencyProperty CodeTextProperty =
        DependencyProperty.Register(nameof(CodeText), typeof(string), typeof(SyntaxHighlightedCodeBlock),
            new PropertyMetadata("", OnCodeChanged));

    public string CodeText
    {
        get => (string)GetValue(CodeTextProperty);
        set => SetValue(CodeTextProperty, value);
    }

    /// <summary>Off where the language is already named beside the code (the solution tab): macOS showsLanguageTag.</summary>
    public static readonly DependencyProperty ShowsLanguageTagProperty =
        DependencyProperty.Register(nameof(ShowsLanguageTag), typeof(bool), typeof(SyntaxHighlightedCodeBlock),
            new PropertyMetadata(true, OnCodeChanged));
    public bool ShowsLanguageTag { get => (bool)GetValue(ShowsLanguageTagProperty); set => SetValue(ShowsLanguageTagProperty, value); }

    public new static readonly DependencyProperty LanguageProperty =
        DependencyProperty.Register(nameof(Language), typeof(string), typeof(SyntaxHighlightedCodeBlock),
            new PropertyMetadata("", OnCodeChanged));

    public new string Language
    {
        get => (string)GetValue(LanguageProperty);
        set => SetValue(LanguageProperty, value);
    }

    private const double LineHeightPx = 18;
    private readonly TextBlock _lineNumbers = new();
    private readonly TextBlock _languageLabel = new();
    private readonly Border _gutterRule = new();
    private readonly Border _languageChip = new();

    public SyntaxHighlightedCodeBlock()
    {
        var mono = new FontFamily("Cascadia Code, Consolas, Courier New");
        _rtb.FontFamily = mono;
        _rtb.FontSize = 12;
        _rtb.IsTextSelectionEnabled = true;
        _rtb.LineHeight = LineHeightPx;
        _rtb.LineStackingStrategy = LineStackingStrategy.BlockLineHeight;

        // Line numbers (macOS parity), so "line 4" can be said and found. Same
        // font and fixed line height as the code, so the two columns stay level.
        _lineNumbers.FontFamily = mono;
        _lineNumbers.FontSize = 12;
        _lineNumbers.LineHeight = LineHeightPx;
        _lineNumbers.LineStackingStrategy = LineStackingStrategy.BlockLineHeight;
        _lineNumbers.TextAlignment = TextAlignment.Right;
        _lineNumbers.Foreground = new SolidColorBrush(Color.FromArgb(255, 128, 128, 128));
        _lineNumbers.Margin = new Thickness(0, 0, 8, 0);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAccessibilityView(_lineNumbers, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);

        _gutterRule.Width = 1;
        _gutterRule.Background = new SolidColorBrush(Color.FromArgb(20, 255, 255, 255));
        _gutterRule.Margin = new Thickness(0, 0, 10, 0);

        _languageLabel.FontSize = 9;
        _languageLabel.FontWeight = Microsoft.UI.Text.FontWeights.Bold;
        _languageLabel.CharacterSpacing = 60;
        _languageLabel.Foreground = new SolidColorBrush(Color.FromArgb(255, 153, 153, 153));
        _languageChip.Child = _languageLabel;
        _languageChip.Padding = new Thickness(6, 2, 6, 2);
        _languageChip.CornerRadius = new CornerRadius(8);
        _languageChip.Background = new SolidColorBrush(Color.FromArgb(20, 255, 255, 255));
        _languageChip.HorizontalAlignment = HorizontalAlignment.Right;
        _languageChip.VerticalAlignment = VerticalAlignment.Top;
        _languageChip.Visibility = Visibility.Collapsed;

        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetColumn(_gutterRule, 1);
        Grid.SetColumn(_rtb, 2);
        Grid.SetColumn(_languageChip, 2);
        grid.Children.Add(_lineNumbers);
        grid.Children.Add(_gutterRule);
        grid.Children.Add(_rtb);
        grid.Children.Add(_languageChip);
        Content = grid;
    }

    private static void OnCodeChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is SyntaxHighlightedCodeBlock block) block.Render();
    }

    private static readonly Color KeywordColor = Color.FromArgb(255, 198, 120, 221);    // Purple
    private static readonly Color StringColor = Color.FromArgb(255, 152, 195, 121);     // Green
    private static readonly Color CommentColor = Color.FromArgb(255, 92, 99, 112);      // Gray
    private static readonly Color NumberColor = Color.FromArgb(255, 209, 154, 102);     // Orange
    private static readonly Color TypeColor = Color.FromArgb(255, 97, 175, 239);        // Blue
    private static readonly Color DefaultColor = Color.FromArgb(255, 171, 178, 191);    // Light gray

    private void Render()
    {
        _rtb.Blocks.Clear();
        var code = CodeText ?? "";
        if (string.IsNullOrEmpty(code)) return;

        var lines = code.Split('\n');
        foreach (var line in lines)
        {
            var paragraph = new Paragraph { Margin = new Thickness(0) };
            HighlightLine(paragraph, line);
            _rtb.Blocks.Add(paragraph);
        }

        var multiLine = lines.Length > 1;
        _lineNumbers.Text = multiLine ? string.Join("\n", Enumerable.Range(1, lines.Length)) : string.Empty;
        _lineNumbers.Visibility = multiLine ? Visibility.Visible : Visibility.Collapsed;
        _gutterRule.Visibility = _lineNumbers.Visibility;

        var language = (Language ?? string.Empty).Trim();
        var showLanguage = ShowsLanguageTag && language.Length > 0 && !language.Equals("unknown", StringComparison.OrdinalIgnoreCase)
            && !language.Equals("text", StringComparison.OrdinalIgnoreCase);
        _languageLabel.Text = showLanguage ? language.ToUpperInvariant() : string.Empty;
        _languageChip.Visibility = showLanguage ? Visibility.Visible : Visibility.Collapsed;
    }

    private static void HighlightLine(Paragraph paragraph, string line)
    {
        if (string.IsNullOrEmpty(line))
        {
            paragraph.Inlines.Add(new Run { Text = " " });
            return;
        }

        // Comments
        if (line.TrimStart().StartsWith("//") || line.TrimStart().StartsWith("#"))
        {
            paragraph.Inlines.Add(MakeRun(line, CommentColor));
            return;
        }

        // Pattern: keywords | strings | numbers | types | identifiers
        var pattern = @"(""[^""]*""|'[^']*')" +  // strings
                      @"|(\b\d+\.?\d*\b)" +       // numbers
                      @"|(\b(?:class|func|var|let|if|else|for|while|return|import|from|def|self|this|new|public|private|static|void|int|string|bool|async|await|try|catch|finally|throw|const|enum|struct|interface|override|abstract|sealed|using|namespace)\b)" + // keywords
                      @"|(\b(?:String|Int|Double|Float|Bool|Array|List|Dictionary|Task|Action|Func|IEnumerable|object|dynamic)\b)"; // types

        int lastIdx = 0;
        foreach (Match m in Regex.Matches(line, pattern))
        {
            if (m.Index > lastIdx)
                paragraph.Inlines.Add(MakeRun(line[lastIdx..m.Index], DefaultColor));

            if (m.Groups[1].Success) // string
                paragraph.Inlines.Add(MakeRun(m.Value, StringColor));
            else if (m.Groups[2].Success) // number
                paragraph.Inlines.Add(MakeRun(m.Value, NumberColor));
            else if (m.Groups[3].Success) // keyword
                paragraph.Inlines.Add(MakeRun(m.Value, KeywordColor));
            else if (m.Groups[4].Success) // type
                paragraph.Inlines.Add(MakeRun(m.Value, TypeColor));
            else
                paragraph.Inlines.Add(MakeRun(m.Value, DefaultColor));

            lastIdx = m.Index + m.Length;
        }

        if (lastIdx < line.Length)
            paragraph.Inlines.Add(MakeRun(line[lastIdx..], DefaultColor));
    }

    private static Run MakeRun(string text, Color color) => new()
    {
        Text = text,
        Foreground = new SolidColorBrush(color)
    };
}
