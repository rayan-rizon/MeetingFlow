using System;
using System.Collections.Generic;
using System.Text;
using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Minimal PDF generator for session reports.
/// Mirrors macOS MeetingReportService.exportToPDF() — no third-party dependencies.
/// Produces a single-column text PDF using standard Type1 fonts.
/// </summary>
internal static class ReportPdfBuilder
{
    // US Letter: 612 x 792 pt
    private const float PageWidth   = 612f;
    private const float PageHeight  = 792f;
    private const float Margin      = 50f;

    public static byte[] Build(MeetingReportModel report)
    {
        // ── collect page content streams ─────────────────────────────────
        var pages = new List<string>();
        var ctx = new PageContext();

        void DrawText(string text, float fontSize, bool bold = false, string colorRgb = "0 0 0")
        {
            if (string.IsNullOrEmpty(text)) return;

            // Approximate char width (Type1 average ~0.55 em for Helvetica)
            float charWidth = fontSize * 0.55f;
            float maxWidth  = PageWidth - Margin * 2;
            int   charsPerLine = Math.Max(10, (int)(maxWidth / charWidth));

            // Soft-wrap
            var wrapped = SoftWrap(text, charsPerLine);

            foreach (var line in wrapped)
            {
                float lineHeight = fontSize + 4f;
                if (ctx.Y - lineHeight < Margin)
                {
                    pages.Add(ctx.Flush());
                    ctx.Reset();
                }

                string font = bold ? "F2" : "F1";
                ctx.AppendLine(
                    $"BT /{font} {fontSize} Tf {colorRgb} rg " +
                    $"{Margin} {ctx.Y - fontSize} Td ({EscapePdf(line)}) Tj ET");
                ctx.Y -= lineHeight;
            }
        }

        void DrawSectionHeader(string title, string colorRgb = "0.2 0.4 0.8")
        {
            ctx.Y -= 8f;
            DrawText(title, 12, bold: true, colorRgb: colorRgb);
            ctx.Y -= 2f;
        }

        void DrawDivider()
        {
            ctx.Y -= 4f;
            ctx.AppendLine($"{Margin} {ctx.Y} m {PageWidth - Margin} {ctx.Y} l 0.8 G 0.5 w S");
            ctx.Y -= 8f;
        }

        // ── Page 1 ────────────────────────────────────────────────────────
        ctx.Reset();

        // Title
        DrawText("Meeting Flow — Session Report", 20, bold: true);
        ctx.Y -= 6f;

        // Date + Profile
        var dateStr = report.Date.ToString("MMMM d, yyyy HH:mm");
        DrawText(dateStr, 11, colorRgb: "0.4 0.4 0.4");
        DrawText($"Profile: {report.ProfileName}", 11, colorRgb: "0.4 0.4 0.4");
        ctx.Y -= 4f;

        DrawDivider();

        // Stats
        DrawSectionHeader("SESSION STATISTICS");
        DrawText($"Duration: {report.FormattedDuration}", 11);
        DrawText($"Interviewer Questions: {report.InterviewerQuestions}", 11);
        DrawText($"Your Responses: {report.CandidateResponses}", 11);
        if (report.AvgCandidateWordCount > 0)
            DrawText($"Avg Words per Answer: ~{report.AvgCandidateWordCount}", 11);
        DrawText($"AI Assists: {report.AiResponsesGenerated}", 11);
        if (report.AvgConfidence > 0)
            DrawText($"Avg Confidence: {(int)(report.AvgConfidence * 100)}%", 11);
        if (report.AvgResponseLatencyMs > 0)
            DrawText($"Avg Response Time: {report.AvgResponseLatencyMs}ms", 11);
        ctx.Y -= 10f;

        // Category Breakdown
        if (report.CategoryBreakdown.Count > 0)
        {
            DrawSectionHeader("QUESTION BREAKDOWN");
            foreach (var (displayName, _, count) in report.SortedCategories)
                DrawText($"  {displayName}: {count}", 11);
            ctx.Y -= 10f;
        }

        if (report.Captures.Count > 0)
        {
            DrawSectionHeader("SCREEN CAPTURES");
            foreach (var capture in report.Captures)
            {
                DrawText(capture.CapturedAt.ToLocalTime().ToString("HH:mm:ss"), 10, bold: true);
                DrawText(capture.ScreenContext, 11);
                DrawText(capture.ProblemText, 11);
                DrawText(capture.SolutionApproach ?? "", 11);
                DrawText(capture.SolutionCode ?? "", 10);
                ctx.Y -= 8f;
            }
        }

        // AI Insights
        if (!string.IsNullOrWhiteSpace(report.AiInsights))
        {
            DrawSectionHeader("AI INSIGHTS", colorRgb: "0.5 0.2 0.8");
            foreach (var line in report.AiInsights.Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
                DrawText(line, 11);
            ctx.Y -= 10f;
        }

        // Performance
        DrawSectionHeader("PERFORMANCE");
        DrawText($"Total Input Tokens:  {report.TotalInputTokens}", 10, colorRgb: "0.3 0.3 0.3");
        DrawText($"Total Output Tokens: {report.TotalOutputTokens}", 10, colorRgb: "0.3 0.3 0.3");
        DrawText($"Estimated Cost:      {report.FormattedCost}", 10, colorRgb: "0.3 0.3 0.3");
        ctx.Y -= 20f;

        // Footer
        DrawText($"Generated by Meeting Flow • {DateTime.Now:yyyy-MM-dd HH:mm}", 8, colorRgb: "0.6 0.6 0.6");

        pages.Add(ctx.Flush());

        // ── Build PDF byte stream ─────────────────────────────────────────
        return BuildPdfBytes(pages);
    }

    // ── PDF byte stream serializer ────────────────────────────────────────

    private static byte[] BuildPdfBytes(List<string> pageContents)
    {
        var sb = new StringBuilder();
        var offsets = new List<int>();

        void Append(string s) { sb.Append(s); }

        Append("%PDF-1.4\n");
        // Binary comment so viewers treat it as binary
        Append("%\xE2\xE3\xCF\xD3\n");

        int obj = 1;

        int catalogRef = obj++;  // 1
        int pagesRef   = obj++;  // 2
        var pageRefs   = new int[pageContents.Count];
        var contentRefs = new int[pageContents.Count];
        for (int i = 0; i < pageContents.Count; i++)
        {
            pageRefs[i]    = obj++;
            contentRefs[i] = obj++;
        }
        int font1Ref = obj++;
        int font2Ref = obj++;

        // Helper: record offset and emit object
        void EmitObject(int id, string body)
        {
            while (offsets.Count < id)
                offsets.Add(0);
            offsets[id - 1] = sb.Length;
            Append($"{id} 0 obj\n{body}\nendobj\n");
        }

        // Catalog
        EmitObject(catalogRef, $"<< /Type /Catalog /Pages {pagesRef} 0 R >>");

        // Pages
        var kidsArr = string.Join(" ", Array.ConvertAll(pageRefs, r => $"{r} 0 R"));
        EmitObject(pagesRef, $"<< /Type /Pages /Kids [{kidsArr}] /Count {pageContents.Count} >>");

        // Page + Content pairs
        for (int i = 0; i < pageContents.Count; i++)
        {
            var encoded = Encoding.Latin1.GetBytes(pageContents[i]);
            EmitObject(pageRefs[i],
                $"<< /Type /Page /Parent {pagesRef} 0 R " +
                $"/MediaBox [0 0 {PageWidth} {PageHeight}] " +
                $"/Contents {contentRefs[i]} 0 R " +
                $"/Resources << /Font << /F1 {font1Ref} 0 R /F2 {font2Ref} 0 R >> >> >>");

            EmitObject(contentRefs[i],
                $"<< /Length {encoded.Length} >>\nstream\n{pageContents[i]}\nendstream");
        }

        // Fonts (standard Type1)
        EmitObject(font1Ref, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>");
        EmitObject(font2Ref, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>");

        // xref
        int xrefOffset = sb.Length;
        int totalObjects = offsets.Count + 1; // +1 for free entry
        Append($"xref\n0 {totalObjects}\n");
        Append("0000000000 65535 f \n");
        foreach (var off in offsets)
            Append($"{off:D10} 00000 n \n");

        Append($"trailer\n<< /Size {totalObjects} /Root {catalogRef} 0 R >>\n");
        Append($"startxref\n{xrefOffset}\n%%EOF\n");

        return Encoding.Latin1.GetBytes(sb.ToString());
    }

    // ── Helpers ───────────────────────────────────────────────────────────

    private static IEnumerable<string> SoftWrap(string text, int maxChars)
    {
        if (text.Length <= maxChars)
        {
            yield return text;
            yield break;
        }

        var words = text.Split(' ');
        var line = new StringBuilder();
        foreach (var word in words)
        {
            if (line.Length + word.Length + 1 > maxChars && line.Length > 0)
            {
                yield return line.ToString();
                line.Clear();
            }
            if (line.Length > 0) line.Append(' ');
            line.Append(word);
        }
        if (line.Length > 0)
            yield return line.ToString();
    }

    private static string EscapePdf(string text)
    {
        return text
            .Replace("\\", "\\\\")
            .Replace("(", "\\(")
            .Replace(")", "\\)")
            .Replace("\r", "")
            .Replace("\n", " ");
    }

    // ── Page context (current Y, content buffer) ──────────────────────────

    private sealed class PageContext
    {
        private readonly StringBuilder _buf = new();
        public float Y { get; set; } = PageHeight - Margin;

        public void Reset()
        {
            _buf.Clear();
            Y = PageHeight - Margin;
        }

        public void AppendLine(string s) => _buf.AppendLine(s);

        public string Flush() => _buf.ToString();
    }
}
