using System;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace MeetingFlow.Windows.Services;

// ── Result types ─────────────────────────────────────────────

public enum CodeProblemType
{
    Algorithm,
    DataStructure,
    SystemDesign,
    Database,
    Frontend,
    General,
    Unknown
}

public sealed class CodeAnalysisResult
{
    public bool ContainsCode { get; init; }
    public string Language { get; init; } = string.Empty;
    public CodeProblemType ProblemType { get; init; } = CodeProblemType.Unknown;
    public string ProblemStatement { get; init; } = string.Empty;
    public string ExtractedCode { get; init; } = string.Empty;
    public string Constraints { get; init; } = string.Empty;
    public string ScreenContext { get; init; } = string.Empty;
}

public sealed class CodeSolution
{
    public string Code { get; init; } = string.Empty;
    public string Language { get; init; } = string.Empty;
    public string Approach { get; init; } = string.Empty;
    public string TimeComplexity { get; init; } = string.Empty;
    public string SpaceComplexity { get; init; } = string.Empty;
    public string Explanation { get; init; } = string.Empty;
}

// ── Service ───────────────────────────────────────────────────

/// <summary>
/// Analyzes screen screenshots via Gemini Vision and generates code solutions.
/// Windows equivalent of CodeAnalysisService.swift (macOS).
/// Routes requests through the Supabase ai-proxy edge function.
/// </summary>
public sealed class CodeAnalysisService
{
    // ── Singleton ─────────────────────────────────────────────
    public static readonly CodeAnalysisService Shared = new();
    private CodeAnalysisService() { }

    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(45) };
    private const string ProxyUrl = "https://rapewbvtyyscdjrmpqxc.supabase.co/functions/v1/ai-proxy";
    private const string VisionModel = "gemini-2.5-flash";
    private const string SolutionModel = "gemini-2.5-flash";

    // ── Analysis ──────────────────────────────────────────────

    /// <summary>
    /// Sends a base64-encoded JPEG to Gemini Vision and returns structured analysis.
    /// </summary>
    public async Task<CodeAnalysisResult> AnalyzeScreenshotAsync(string imageBase64, CancellationToken ct = default)
    {
        const string prompt = """
            Analyze this screenshot and respond in exactly this format (no other text):

            CONTAINS_CODE: yes/no
            LANGUAGE: <language or "none">
            PROBLEM_TYPE: algorithm/data_structure/system_design/database/frontend/general/none
            PROBLEM_STATEMENT: <concise statement or "none">
            EXTRACTED_CODE: <code block or "none">
            CONSTRAINTS: <constraints or "none">
            SCREEN_CONTEXT: <1-2 sentence summary of what is visible on screen>
            """;

        try
        {
            var raw = await CallVisionAsync(prompt, imageBase64, VisionModel, temperature: 0.1, maxTokens: 1024, ct);
            return ParseAnalysisResponse(raw);
        }
        catch (Exception ex)
        {
            AppLogger.AI.Error($"CodeAnalysisService: analysis failed: {ex.Message}");
            return new CodeAnalysisResult { ScreenContext = "Analysis failed." };
        }
    }

    /// <summary>
    /// Generates an optimal solution for the extracted coding problem.
    /// </summary>
    public async Task<CodeSolution?> GenerateSolutionAsync(CodeAnalysisResult analysis, CancellationToken ct = default)
    {
        if (!analysis.ContainsCode || string.IsNullOrWhiteSpace(analysis.ProblemStatement))
        {
            return null;
        }

        var prompt = $"""
            You are an expert competitive programmer. Solve this coding problem optimally.

            Problem: {analysis.ProblemStatement}
            Language: {(string.IsNullOrEmpty(analysis.Language) ? "Python" : analysis.Language)}
            {(string.IsNullOrEmpty(analysis.ExtractedCode) || analysis.ExtractedCode == "none" ? "" : $"Existing code:\n{analysis.ExtractedCode}")}
            {(string.IsNullOrEmpty(analysis.Constraints) || analysis.Constraints == "none" ? "" : $"Constraints: {analysis.Constraints}")}

            Respond in exactly this format:
            APPROACH: <brief strategy description>
            TIME_COMPLEXITY: <e.g. O(n log n)>
            SPACE_COMPLEXITY: <e.g. O(n)>
            CODE:
            <solution code here>
            EXPLANATION: <1-2 sentence explanation of the key insight>
            """;

        const string system = "You are an expert software engineer and competitive programmer. Provide clean, optimal, production-ready code with clear complexity analysis.";

        try
        {
            var raw = await CallGenerateAsync(prompt, system, SolutionModel, temperature: 0.2, maxTokens: 2048, ct);
            return ParseSolutionResponse(raw, analysis.Language);
        }
        catch (Exception ex)
        {
            AppLogger.AI.Error($"CodeAnalysisService: solution generation failed: {ex.Message}");
            return null;
        }
    }

    // ── HTTP Helpers ──────────────────────────────────────────

    private static async Task<string> CallVisionAsync(string prompt, string imageBase64, string model, double temperature, int maxTokens, CancellationToken ct)
    {
        var token = await SupabaseService.Shared.GetAccessTokenAsync(forceRefresh: false);
        var request = new HttpRequestMessage(HttpMethod.Post, ProxyUrl);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Headers.Add("x-request-type", "gemini_vision");
        request.Headers.Add("x-model", model);

        var body = new
        {
            prompt,
            image_base64 = imageBase64,
            image_mime_type = "image/jpeg",
            temperature,
            max_output_tokens = maxTokens
        };
        request.Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json");

        using var response = await Http.SendAsync(request, ct);
        response.EnsureSuccessStatusCode();

        var json = JsonSerializer.Deserialize<JsonElement>(await response.Content.ReadAsStringAsync(ct));
        return ExtractText(json);
    }

    private static async Task<string> CallGenerateAsync(string prompt, string system, string model, double temperature, int maxTokens, CancellationToken ct)
    {
        var token = await SupabaseService.Shared.GetAccessTokenAsync(forceRefresh: false);
        var request = new HttpRequestMessage(HttpMethod.Post, ProxyUrl);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Headers.Add("x-request-type", "gemini_generate");
        request.Headers.Add("x-model", model);

        var body = new
        {
            prompt,
            system_instruction = system,
            temperature,
            max_output_tokens = maxTokens
        };
        request.Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json");

        using var response = await Http.SendAsync(request, ct);
        response.EnsureSuccessStatusCode();

        var json = JsonSerializer.Deserialize<JsonElement>(await response.Content.ReadAsStringAsync(ct));
        return ExtractText(json);
    }

    private static string ExtractText(JsonElement json)
    {
        if (json.TryGetProperty("candidates", out var candidates) &&
            candidates.GetArrayLength() > 0 &&
            candidates[0].TryGetProperty("content", out var content) &&
            content.TryGetProperty("parts", out var parts) &&
            parts.GetArrayLength() > 0 &&
            parts[0].TryGetProperty("text", out var text))
        {
            return text.GetString() ?? string.Empty;
        }

        return string.Empty;
    }

    // ── Parsers ───────────────────────────────────────────────

    private static CodeAnalysisResult ParseAnalysisResponse(string raw)
    {
        string Get(string key)
        {
            var pattern = $@"^{Regex.Escape(key)}:\s*(.+)$";
            var match = Regex.Match(raw, pattern, RegexOptions.Multiline | RegexOptions.IgnoreCase);
            return match.Success ? match.Groups[1].Value.Trim() : string.Empty;
        }

        var containsCode = Get("CONTAINS_CODE").StartsWith("yes", StringComparison.OrdinalIgnoreCase);
        var language = Get("LANGUAGE");
        var problemTypeStr = Get("PROBLEM_TYPE");
        var problemStatement = Get("PROBLEM_STATEMENT");
        var extractedCode = Get("EXTRACTED_CODE");
        var constraints = Get("CONSTRAINTS");
        var screenContext = Get("SCREEN_CONTEXT");

        // Multi-line EXTRACTED_CODE: everything after "EXTRACTED_CODE: " until next ALL_CAPS field
        var codeMatch = Regex.Match(raw, @"EXTRACTED_CODE:\s*\n?([\s\S]*?)(?=\n[A-Z_]+:|$)", RegexOptions.IgnoreCase);
        if (codeMatch.Success)
        {
            var candidate = codeMatch.Groups[1].Value.Trim();
            if (candidate.Length > extractedCode.Length)
            {
                extractedCode = candidate;
            }
        }

        return new CodeAnalysisResult
        {
            ContainsCode = containsCode,
            Language = language == "none" ? string.Empty : language,
            ProblemType = ParseProblemType(problemTypeStr),
            ProblemStatement = problemStatement == "none" ? string.Empty : problemStatement,
            ExtractedCode = extractedCode == "none" ? string.Empty : extractedCode,
            Constraints = constraints == "none" ? string.Empty : constraints,
            ScreenContext = screenContext
        };
    }

    private static CodeSolution ParseSolutionResponse(string raw, string language)
    {
        string Get(string key)
        {
            var pattern = $@"^{Regex.Escape(key)}:\s*(.+)$";
            var match = Regex.Match(raw, pattern, RegexOptions.Multiline | RegexOptions.IgnoreCase);
            return match.Success ? match.Groups[1].Value.Trim() : string.Empty;
        }

        var approach = Get("APPROACH");
        var timeComplexity = Get("TIME_COMPLEXITY");
        var spaceComplexity = Get("SPACE_COMPLEXITY");
        var explanation = Get("EXPLANATION");

        // Extract code block between CODE: and EXPLANATION:
        var codeMatch = Regex.Match(raw, @"CODE:\s*\n([\s\S]*?)(?=\n?EXPLANATION:|$)", RegexOptions.IgnoreCase);
        var code = codeMatch.Success ? codeMatch.Groups[1].Value.Trim() : string.Empty;

        // Strip markdown fences if present
        code = Regex.Replace(code, @"^```\w*\n?", string.Empty, RegexOptions.Multiline).TrimStart('`').Trim();

        return new CodeSolution
        {
            Code = code,
            Language = language,
            Approach = approach,
            TimeComplexity = timeComplexity,
            SpaceComplexity = spaceComplexity,
            Explanation = explanation
        };
    }

    private static CodeProblemType ParseProblemType(string raw)
        => raw.ToLowerInvariant() switch
        {
            "algorithm"       => CodeProblemType.Algorithm,
            "data_structure"  => CodeProblemType.DataStructure,
            "system_design"   => CodeProblemType.SystemDesign,
            "database"        => CodeProblemType.Database,
            "frontend"        => CodeProblemType.Frontend,
            "general"         => CodeProblemType.General,
            _                 => CodeProblemType.Unknown
        };
}
