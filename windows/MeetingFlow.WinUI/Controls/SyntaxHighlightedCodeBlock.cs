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

    public new static readonly DependencyProperty LanguageProperty =
        DependencyProperty.Register(nameof(Language), typeof(string), typeof(SyntaxHighlightedCodeBlock),
            new PropertyMetadata("", OnCodeChanged));

    public new string Language
    {
        get => (string)GetValue(LanguageProperty);
        set => SetValue(LanguageProperty, value);
    }

    public SyntaxHighlightedCodeBlock()
    {
        _rtb.FontFamily = new FontFamily("Cascadia Code, Consolas, Courier New");
        _rtb.FontSize = 12;
        _rtb.IsTextSelectionEnabled = true;
        Content = _rtb;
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
            var paragraph = new Paragraph { Margin = new Thickness(0, 1, 0, 1) };
            HighlightLine(paragraph, line);
            _rtb.Blocks.Add(paragraph);
        }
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
