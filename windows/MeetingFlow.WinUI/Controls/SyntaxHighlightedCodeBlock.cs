using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.RegularExpressions;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Stateful line-by-line syntax-highlighted code block with horizontal scroll,
/// inline diff markers (+), and typing-mode line spotlight.
/// Mirrors macOS SyntaxHighlightedCodeView + CodeLexer.
/// </summary>
public sealed class SyntaxHighlightedCodeBlock : ContentControl
{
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

    public bool ShowsLanguageTag
    {
        get => (bool)GetValue(ShowsLanguageTagProperty);
        set => SetValue(ShowsLanguageTagProperty, value);
    }

    public new static readonly DependencyProperty LanguageProperty =
        DependencyProperty.Register(nameof(Language), typeof(string), typeof(SyntaxHighlightedCodeBlock),
            new PropertyMetadata("", OnCodeChanged));

    public new string Language
    {
        get => (string)GetValue(LanguageProperty);
        set => SetValue(LanguageProperty, value);
    }

    public static readonly DependencyProperty ChangedLinesProperty =
        DependencyProperty.Register(nameof(ChangedLines), typeof(IReadOnlyList<int>), typeof(SyntaxHighlightedCodeBlock),
            new PropertyMetadata(null, OnCodeChanged));

    public IReadOnlyList<int>? ChangedLines
    {
        get => (IReadOnlyList<int>?)GetValue(ChangedLinesProperty);
        set => SetValue(ChangedLinesProperty, value);
    }

    /// <summary>1-based line currently highlighted in typing mode, or null/0 when off.</summary>
    public static readonly DependencyProperty CurrentLineProperty =
        DependencyProperty.Register(nameof(CurrentLine), typeof(int), typeof(SyntaxHighlightedCodeBlock),
            new PropertyMetadata(0, OnCodeChanged));

    public int CurrentLine
    {
        get => (int)GetValue(CurrentLineProperty);
        set => SetValue(CurrentLineProperty, value);
    }

    public static readonly DependencyProperty IsStreamingProperty =
        DependencyProperty.Register(nameof(IsStreaming), typeof(bool), typeof(SyntaxHighlightedCodeBlock),
            new PropertyMetadata(false, OnCodeChanged));

    public bool IsStreaming
    {
        get => (bool)GetValue(IsStreamingProperty);
        set => SetValue(IsStreamingProperty, value);
    }

    private const double LineHeightPx = 18;
    private static readonly FontFamily MonoFont = new("Cascadia Code, Consolas, Courier New");

    private readonly StackPanel _rowsPanel = new() { Spacing = 0 };
    private readonly ScrollViewer _horizontalScroll = new()
    {
        HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
        VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
        HorizontalScrollMode = ScrollMode.Auto,
        VerticalScrollMode = ScrollMode.Disabled,
    };
    private readonly TextBlock _languageLabel = new();
    private readonly Border _languageChip = new();

    public SyntaxHighlightedCodeBlock()
    {
        _horizontalScroll.Content = _rowsPanel;

        _languageLabel.FontSize = 9;
        _languageLabel.FontWeight = FontWeights.Bold;
        _languageLabel.CharacterSpacing = 60;
        _languageLabel.Foreground = new SolidColorBrush(Color.FromArgb(255, 153, 153, 153));
        _languageChip.Child = _languageLabel;
        _languageChip.Padding = new Thickness(6, 2, 6, 2);
        _languageChip.CornerRadius = new CornerRadius(8);
        _languageChip.Background = new SolidColorBrush(Color.FromArgb(20, 255, 255, 255));
        _languageChip.HorizontalAlignment = HorizontalAlignment.Right;
        _languageChip.VerticalAlignment = VerticalAlignment.Top;
        _languageChip.Visibility = Visibility.Collapsed;

        var root = new Grid();
        root.Children.Add(_horizontalScroll);
        root.Children.Add(_languageChip);
        Content = root;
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
    private static readonly Color CallColor = Color.FromArgb(255, 130, 170, 255);       // Soft indigo/blue
    private static readonly Color DefaultColor = Color.FromArgb(255, 212, 216, 224);    // Crisp light gray
    private static readonly Color LineNumColor = Color.FromArgb(255, 128, 128, 136);
    private static readonly Color DiffBg = Color.FromArgb(41, 52, 211, 153);
    private static readonly Color DiffFg = Color.FromArgb(255, 52, 211, 153);
    private static readonly Color TypingBg = Color.FromArgb(72, 125, 211, 252);

    private void Render()
    {
        _rowsPanel.Children.Clear();
        var code = (CodeText ?? "").Replace("\r\n", "\n");
        if (string.IsNullOrEmpty(code)) return;

        var lines = code.Split('\n');
        var changed = ChangedLines is { Count: > 0 } cl ? cl.ToHashSet() : null;
        int current = CurrentLine > 0 ? CurrentLine : 0;
        int digits = lines.Length.ToString().Length;
        double numWidth = Math.Max(16, digits * 7.5 + 4);
        bool showDiffCol = changed is not null;
        string lang = (Language ?? string.Empty).Trim().ToLowerInvariant();
        bool inBlockComment = false;

        for (int i = 0; i < lines.Length; i++)
        {
            int lineNumber = i + 1;
            bool isChanged = changed?.Contains(lineNumber) == true;
            bool isCurrent = current == lineNumber;
            bool isLast = i == lines.Length - 1;

            var row = new Grid { Padding = new Thickness(0, 1.5, 12, 1.5) };
            if (showDiffCol) row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(12) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(numWidth) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(10) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            if (isCurrent)
                row.Background = new SolidColorBrush(TypingBg);
            else if (isChanged)
                row.Background = new SolidColorBrush(DiffBg);

            if (current > 0 && !isCurrent && Math.Abs(lineNumber - current) > 2)
                row.Opacity = 0.55;

            int col = 0;
            if (showDiffCol)
            {
                var mark = new TextBlock
                {
                    Text = isChanged ? "+" : " ",
                    FontFamily = MonoFont,
                    FontSize = 12,
                    LineHeight = LineHeightPx,
                    Foreground = new SolidColorBrush(DiffFg),
                    HorizontalAlignment = HorizontalAlignment.Center,
                };
                Microsoft.UI.Xaml.Automation.AutomationProperties.SetAccessibilityView(mark, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
                Grid.SetColumn(mark, col++);
                row.Children.Add(mark);
            }

            var num = new TextBlock
            {
                Text = lineNumber.ToString(),
                FontFamily = MonoFont,
                FontSize = 11.5,
                LineHeight = LineHeightPx,
                TextAlignment = TextAlignment.Right,
                Foreground = new SolidColorBrush(isCurrent ? Color.FromArgb(255, 255, 255, 255) : LineNumColor),
                FontWeight = isCurrent ? FontWeights.SemiBold : FontWeights.Normal,
            };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAccessibilityView(num, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
            Grid.SetColumn(num, col++);
            row.Children.Add(num);

            col++; // 10px spacer between line number and code

            var codeBlock = new RichTextBlock
            {
                FontFamily = MonoFont,
                FontSize = 12,
                LineHeight = LineHeightPx,
                LineStackingStrategy = LineStackingStrategy.BlockLineHeight,
                IsTextSelectionEnabled = true,
                TextWrapping = TextWrapping.NoWrap,
                FontWeight = isCurrent ? FontWeights.SemiBold : FontWeights.Normal,
            };
            var paragraph = new Paragraph { Margin = new Thickness(0) };
            inBlockComment = HighlightLine(paragraph, lines[i], lang, inBlockComment, isLast && IsStreaming);
            codeBlock.Blocks.Add(paragraph);
            Grid.SetColumn(codeBlock, col);
            row.Children.Add(codeBlock);

            _rowsPanel.Children.Add(row);
        }

        var showLanguage = ShowsLanguageTag && lang.Length > 0 && lang != "unknown" && lang != "text";
        _languageLabel.Text = showLanguage ? lang.ToUpperInvariant() : string.Empty;
        _languageChip.Visibility = showLanguage ? Visibility.Visible : Visibility.Collapsed;
    }

    private static bool HighlightLine(Paragraph paragraph, string line, string lang, bool inBlockComment, bool appendCaret)
    {
        if (string.IsNullOrEmpty(line))
        {
            paragraph.Inlines.Add(new Run { Text = appendCaret ? "▍" : " ", Foreground = new SolidColorBrush(DefaultColor) });
            return inBlockComment;
        }

        int i = 0;
        while (i < line.Length)
        {
            if (inBlockComment)
            {
                int end = line.IndexOf("*/", i, StringComparison.Ordinal);
                if (end < 0)
                {
                    paragraph.Inlines.Add(MakeRun(line[i..], CommentColor));
                    i = line.Length;
                }
                else
                {
                    paragraph.Inlines.Add(MakeRun(line[i..(end + 2)], CommentColor));
                    i = end + 2;
                    inBlockComment = false;
                }
                continue;
            }

            if (line[i] == '/' && i + 1 < line.Length && line[i + 1] == '*')
            {
                inBlockComment = true;
                int end = line.IndexOf("*/", i + 2, StringComparison.Ordinal);
                if (end < 0)
                {
                    paragraph.Inlines.Add(MakeRun(line[i..], CommentColor));
                    i = line.Length;
                }
                else
                {
                    paragraph.Inlines.Add(MakeRun(line[i..(end + 2)], CommentColor));
                    i = end + 2;
                    inBlockComment = false;
                }
                continue;
            }

            if ((line[i] == '/' && i + 1 < line.Length && line[i + 1] == '/')
                || (line[i] == '#' && lang is "python" or "py" or "ruby" or "rb" or "bash" or "sh" or "yaml" or "")
                || (line[i] == '-' && i + 1 < line.Length && line[i + 1] == '-' && lang is "sql"))
            {
                paragraph.Inlines.Add(MakeRun(line[i..], CommentColor));
                break;
            }

            if (line[i] is '"' or '\'' or '`')
            {
                char quote = line[i];
                int j = i + 1;
                while (j < line.Length)
                {
                    if (line[j] == '\\' && j + 1 < line.Length) { j += 2; continue; }
                    if (line[j] == quote) { j++; break; }
                    j++;
                }
                paragraph.Inlines.Add(MakeRun(line[i..j], StringColor));
                i = j;
                continue;
            }

            if (char.IsDigit(line[i]))
            {
                int j = i + 1;
                while (j < line.Length && (char.IsLetterOrDigit(line[j]) || line[j] is '.' or '_')) j++;
                paragraph.Inlines.Add(MakeRun(line[i..j], NumberColor));
                i = j;
                continue;
            }

            if (char.IsLetter(line[i]) || line[i] is '_' or '@')
            {
                int j = i + 1;
                while (j < line.Length && (char.IsLetterOrDigit(line[j]) || line[j] == '_')) j++;
                var token = line[i..j];
                Color color = DefaultColor;
                if (IsKeyword(token, lang))
                    color = KeywordColor;
                else if (IsType(token) || (char.IsUpper(token[0]) && token.Any(char.IsLower)))
                    color = TypeColor;
                else if (j < line.Length && line[j] == '(')
                    color = CallColor;
                paragraph.Inlines.Add(MakeRun(token, color));
                i = j;
                continue;
            }

            int start = i;
            while (i < line.Length && !char.IsLetterOrDigit(line[i]) && line[i] is not ('"' or '\'' or '`' or '_' or '@' or '/' or '#' or '-'))
                i++;
            if (i == start) i++;
            paragraph.Inlines.Add(MakeRun(line[start..i], DefaultColor));
        }

        if (appendCaret)
            paragraph.Inlines.Add(MakeRun(" ▍", DefaultColor));

        return inBlockComment;
    }

    private static readonly HashSet<string> SharedKeywords = new(StringComparer.Ordinal)
    {
        "if", "else", "elif", "for", "while", "do", "switch", "case", "default", "break", "continue",
        "return", "throw", "try", "catch", "finally", "except", "raise", "with", "as", "import",
        "from", "export", "package", "using", "namespace", "class", "struct", "enum", "interface",
        "trait", "impl", "fn", "func", "function", "def", "lambda", "async", "await", "yield",
        "var", "let", "const", "val", "mut", "pub", "public", "private", "protected", "internal",
        "static", "final", "sealed", "abstract", "override", "virtual", "readonly", "new", "self",
        "this", "super", "true", "false", "null", "nil", "None", "True", "False", "void",
        "int", "long", "float", "double", "bool", "boolean", "char", "string", "byte", "in", "is",
        "not", "and", "or", "pass", "guard", "defer", "match", "where", "type", "typeof", "sizeof",
    };

    private static readonly HashSet<string> SqlKeywords = new(StringComparer.OrdinalIgnoreCase)
    {
        "SELECT", "FROM", "WHERE", "JOIN", "INNER", "LEFT", "RIGHT", "FULL", "OUTER", "ON",
        "GROUP", "BY", "HAVING", "ORDER", "ASC", "DESC", "LIMIT", "OFFSET", "INSERT", "INTO",
        "VALUES", "UPDATE", "SET", "DELETE", "CREATE", "TABLE", "ALTER", "DROP", "AS", "AND",
        "OR", "NOT", "IN", "IS", "NULL", "DISTINCT", "UNION", "ALL", "CASE", "WHEN", "THEN", "ELSE", "END", "WITH", "OVER", "PARTITION",
    };

    private static bool IsKeyword(string token, string lang) =>
        lang == "sql" ? SqlKeywords.Contains(token) : SharedKeywords.Contains(token);

    private static readonly HashSet<string> CommonTypes = new(StringComparer.Ordinal)
    {
        "String", "Int", "Int32", "Int64", "Double", "Float", "Bool", "Boolean", "Array", "List",
        "Dictionary", "Map", "Set", "HashMap", "HashSet", "Vec", "Option", "Result", "Task",
        "Promise", "Action", "Func", "IEnumerable", "IReadOnlyList", "object", "dynamic", "usize", "isize",
    };

    private static bool IsType(string token) => CommonTypes.Contains(token);

    private static Run MakeRun(string text, Color color) => new()
    {
        Text = text,
        Foreground = new SolidColorBrush(color)
    };
}
