using System;
using System.Collections.Generic;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;

namespace MeetingFlow.Windows.Controls;

/// <summary>
/// Regex-based syntax highlighter for code display, matching macOS SyntaxHighlightedCodeView.
/// Renders keywords, strings, numbers, and comments with distinct colors in a FlowDocument.
/// </summary>
public class SyntaxHighlightedCodeBlock : RichTextBox
{
    private static readonly Brush KeywordBrush  = new SolidColorBrush(Color.FromRgb(0x99, 0x80, 0xFF)); // purple
    private static readonly Brush StringBrush   = new SolidColorBrush(Color.FromRgb(0xCC, 0x99, 0x66)); // warm orange
    private static readonly Brush NumberBrush   = new SolidColorBrush(Color.FromRgb(0xB3, 0xD9, 0x80)); // green
    private static readonly Brush CommentBrush  = new SolidColorBrush(Color.FromRgb(0x80, 0x80, 0x80)); // gray
    private static readonly Brush DefaultBrush  = new SolidColorBrush(Color.FromRgb(0xD9, 0xD9, 0xD9)); // light gray

    public static readonly DependencyProperty CodeProperty =
        DependencyProperty.Register(nameof(Code), typeof(string), typeof(SyntaxHighlightedCodeBlock),
            new PropertyMetadata(string.Empty, OnCodeOrLanguageChanged));

    public static readonly DependencyProperty LanguageProperty =
        DependencyProperty.Register(nameof(Language), typeof(string), typeof(SyntaxHighlightedCodeBlock),
            new PropertyMetadata(string.Empty, OnCodeOrLanguageChanged));

    public string Code
    {
        get => (string)GetValue(CodeProperty);
        set => SetValue(CodeProperty, value);
    }

    public string Language
    {
        get => (string)GetValue(LanguageProperty);
        set => SetValue(LanguageProperty, value);
    }

    public SyntaxHighlightedCodeBlock()
    {
        IsReadOnly = true;
        BorderThickness = new Thickness(0);
        Background = Brushes.Transparent;
        Padding = new Thickness(0);
        IsDocumentEnabled = false;
        VerticalScrollBarVisibility = ScrollBarVisibility.Disabled;
        HorizontalScrollBarVisibility = ScrollBarVisibility.Auto;
        FontFamily = new FontFamily("Cascadia Code, Consolas, Courier New");
        FontSize = 12;
        Foreground = DefaultBrush;
    }

    private static void OnCodeOrLanguageChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is SyntaxHighlightedCodeBlock ctrl)
            ctrl.Render();
    }

    private void Render()
    {
        var doc = new FlowDocument
        {
            FontFamily = FontFamily,
            FontSize = FontSize,
            Foreground = DefaultBrush,
            PagePadding = new Thickness(0),
            LineHeight = FontSize * 1.5
        };

        var code = Code;
        if (string.IsNullOrEmpty(code))
        {
            Document = doc;
            return;
        }

        // Cap at 5000 chars for performance
        if (code.Length > 5000)
            code = code[..5000] + "\n// ... (truncated)";

        var keywords = GetKeywords(Language?.ToLowerInvariant() ?? "");
        var spans = BuildHighlightSpans(code, keywords);

        var para = new Paragraph { Margin = new Thickness(0) };
        int lastEnd = 0;

        foreach (var span in spans)
        {
            // Add unhighlighted text before this span
            if (span.Start > lastEnd)
            {
                para.Inlines.Add(new Run(code[lastEnd..span.Start]) { Foreground = DefaultBrush });
            }

            para.Inlines.Add(new Run(code[span.Start..span.End]) { Foreground = span.SpanBrush });
            lastEnd = span.End;
        }

        // Remaining text
        if (lastEnd < code.Length)
        {
            para.Inlines.Add(new Run(code[lastEnd..]) { Foreground = DefaultBrush });
        }

        doc.Blocks.Add(para);
        Document = doc;
    }

    private static List<HighlightSpan> BuildHighlightSpans(string code, HashSet<string> keywords)
    {
        var spans = new List<HighlightSpan>();

        // 1. Comments (// and #) — line-level
        foreach (Match m in Regex.Matches(code, @"(?://|#).*$", RegexOptions.Multiline))
            spans.Add(new HighlightSpan(m.Index, m.Index + m.Length, CommentBrush, 3));

        // 2. Strings ("..." and '...')
        foreach (Match m in Regex.Matches(code, @"""[^""]*""|'[^']*'"))
            spans.Add(new HighlightSpan(m.Index, m.Index + m.Length, StringBrush, 2));

        // 3. Numbers
        foreach (Match m in Regex.Matches(code, @"\b\d+\.?\d*\b"))
            spans.Add(new HighlightSpan(m.Index, m.Index + m.Length, NumberBrush, 1));

        // 4. Keywords
        foreach (var kw in keywords)
        {
            foreach (Match m in Regex.Matches(code, $@"\b{Regex.Escape(kw)}\b"))
                spans.Add(new HighlightSpan(m.Index, m.Index + m.Length, KeywordBrush, 0));
        }

        // Sort by position, then by priority (higher wins)
        spans.Sort((a, b) => a.Start != b.Start ? a.Start.CompareTo(b.Start) : b.Priority.CompareTo(a.Priority));

        // Remove overlaps — higher priority spans win
        var result = new List<HighlightSpan>();
        int coveredUntil = 0;

        foreach (var span in spans)
        {
            if (span.Start >= coveredUntil)
            {
                result.Add(span);
                coveredUntil = span.End;
            }
        }

        return result;
    }

    private static HashSet<string> GetKeywords(string lang)
    {
        var keywords = lang switch
        {
            "python" => new[]
            {
                "def", "class", "return", "if", "elif", "else", "for", "while",
                "import", "from", "as", "in", "not", "and", "or", "is", "None",
                "True", "False", "try", "except", "finally", "with", "lambda",
                "yield", "pass", "break", "continue", "raise", "self"
            },
            "javascript" or "typescript" or "js" or "ts" => new[]
            {
                "function", "const", "let", "var", "return", "if", "else", "for",
                "while", "switch", "case", "break", "class", "new", "this", "async",
                "await", "import", "export", "default", "null", "undefined", "true",
                "false", "try", "catch", "finally", "throw", "typeof", "instanceof"
            },
            "java" or "c++" or "cpp" or "c#" or "csharp" => new[]
            {
                "public", "private", "protected", "static", "class", "void", "int",
                "String", "boolean", "return", "if", "else", "for", "while", "new",
                "this", "null", "true", "false", "try", "catch", "throw", "final",
                "abstract", "interface", "extends", "implements", "import", "package"
            },
            "swift" => new[]
            {
                "func", "class", "struct", "enum", "var", "let", "return", "if",
                "else", "for", "while", "switch", "case", "guard", "self", "nil",
                "true", "false", "import", "public", "private", "async", "await",
                "throw", "throws", "try", "catch", "protocol", "extension", "where"
            },
            "sql" => new[]
            {
                "SELECT", "FROM", "WHERE", "INSERT", "UPDATE", "DELETE", "CREATE",
                "TABLE", "ALTER", "DROP", "JOIN", "LEFT", "RIGHT", "INNER", "ON",
                "AND", "OR", "NOT", "NULL", "ORDER", "BY", "GROUP", "HAVING",
                "LIMIT", "AS", "IN", "BETWEEN", "LIKE", "SET", "VALUES", "INTO"
            },
            _ => new[]
            {
                "function", "def", "class", "return", "if", "else", "for", "while",
                "import", "var", "let", "const", "true", "false", "null", "nil", "None"
            }
        };

        return new HashSet<string>(keywords, StringComparer.Ordinal);
    }

    private readonly record struct HighlightSpan(int Start, int End, Brush SpanBrush, int Priority);
}
