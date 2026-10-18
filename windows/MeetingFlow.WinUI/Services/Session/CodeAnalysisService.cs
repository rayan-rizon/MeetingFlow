using System;
using System.Collections.Generic;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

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
    public string ScreenKind { get; init; } = string.Empty;
    public string Headline { get; init; } = string.Empty;
    public IReadOnlyList<string> KeyPoints { get; init; } = Array.Empty<string>();
    public string Ask { get; init; } = string.Empty;
    public string WatchOut { get; init; } = string.Empty;
    public bool WarrantsSolutionCall { get; init; }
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
    private const string ProxyUrl = SupabaseService.ProxyUrl;
    private const string VisionModel = AppConfig.PrimaryGeminiModel;
    private const string SolutionModel = AppConfig.PrimaryGeminiModel;

    // What the model read off each screen this session (macOS `readingCache`):
    // an unchanged window re-captured within the freshness window is answered
    // from here without a billed vision request.
    private readonly CaptureReadingCache<CodeAnalysisResult> _readingCache = new();

    /// <summary>
    /// Drops every cached reading of the user's screen. Separate from dismissing
    /// the panel, which should not make the next capture of the same window pay
    /// again; ending a meeting or memory pressure must leave nothing behind.
    /// </summary>
    public void ClearAnalysisCache() => _readingCache.RemoveAll();

    internal int CachedReadingCount => _readingCache.Count;

    // ── Analysis ──────────────────────────────────────────────

    /// <summary>
    /// Sends a base64-encoded JPEG to Gemini Vision and returns structured analysis.
    /// </summary>
    public Task<CodeAnalysisResult> AnalyzeScreenshotAsync(string imageBase64, CancellationToken ct = default) =>
        AnalyzeScreenshotAsync(imageBase64, signature: null, ct);

    /// <summary>
    /// <paramref name="signature"/> is the fingerprint made from the capture before
    /// encoding; when absent it is derived from the JPEG. A capture that cannot
    /// be fingerprinted skips the cache rather than risk a wrong hit.
    /// </summary>
    public async Task<CodeAnalysisResult> AnalyzeScreenshotAsync(
        string imageBase64,
        CaptureSignature? signature,
        CancellationToken ct = default)
    {
        signature ??= CaptureSignature.FromBase64Jpeg(imageBase64);
        if (signature is not null && _readingCache.Reading(signature) is { } cached)
        {
            AppLogger.AI.Info("Screen analysis served from session cache — no request made");
            return cached;
        }

        // The unified screen-insight contract is shared with macOS. It covers
        // code, documents, slides, data, diagnostics, and design surfaces; a
        // solution call is made only when the parsed result warrants it.
        var prompt = uniffi.meeting_flow_core.MeetingFlowCoreMethods.BuildScreenInsightPrompt();

        try
        {
            var raw = await CallVisionAsync(prompt, imageBase64, VisionModel, temperature: 0.1, maxTokens: 1024, ct);
            var result = ParseAnalysisResponse(raw);
            if (signature is not null) _readingCache.Store(result, signature);
            return result;
        }
        catch (Exception ex)
        {
            AppLogger.AI.Error($"CodeAnalysisService: analysis failed: {ex.Message}");
            throw;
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

        var prompt = uniffi.meeting_flow_core.MeetingFlowCoreMethods.BuildCodeSolutionPrompt(ToCoreResult(analysis));
        var system = uniffi.meeting_flow_core.MeetingFlowCoreMethods.BuildCodeSolutionSystemInstruction(
            ProfileManager.Shared.ActiveProfile.Role ?? string.Empty);

        try
        {
            // Plan-clamped like macOS `effectiveModel`, with one retry on the
            // other provider for a withdrawn model or provider failure.
            string model = SubscriptionService.Shared.EffectiveModel(SolutionModel);
            string raw;
            try
            {
                raw = await CallGenerateAsync(prompt, system, model, temperature: 0.2, maxTokens: 2048, ct);
            }
            catch (HttpRequestException ex) when (WindowsResponseManager.ShouldFallbackToConfiguredModel(ex, model)
                                                  && WindowsResponseManager.AlternateModelFor(model) is not null)
            {
                string alternate = WindowsResponseManager.AlternateModelFor(model)!;
                AppLogger.AI.Warning($"Solution request failed for {model}; retrying with {alternate}");
                raw = await CallGenerateAsync(prompt, system, alternate, temperature: 0.2, maxTokens: 2048, ct);
            }
            return ParseSolutionResponse(raw, analysis.Language);
        }
        catch (Exception ex)
        {
            AppLogger.AI.Error($"CodeAnalysisService: solution generation failed: {ex.Message}");
            throw;
        }
    }

    // ── HTTP Helpers ──────────────────────────────────────────

    /// <summary>
    /// A question about an area of the screen the user selected (macOS ResponseManager.askAboutImage):
    /// the same vision route as screen reading, with the meeting's system instruction.
    /// </summary>
    internal static Task<string> AskAboutImageAsync(string prompt, string systemInstruction, string imageBase64, CancellationToken ct)
    {
        var body = new
        {
            prompt,
            system_instruction = systemInstruction,
            image_base64 = imageBase64,
            image_mime_type = "image/jpeg",
            temperature = 0.3,
            max_output_tokens = 900
        };
        return SendProxyRequestAsync("openrouter_vision", VisionModel, JsonSerializer.Serialize(body), ct, requestedModel: false);
    }

    private static Task<string> CallVisionAsync(string prompt, string imageBase64, string model, double temperature, int maxTokens, CancellationToken ct)
    {
        var body = new
        {
            prompt,
            image_base64 = imageBase64,
            image_mime_type = "image/jpeg",
            temperature,
            max_output_tokens = maxTokens
        };
        return SendProxyRequestAsync("openrouter_vision", model, JsonSerializer.Serialize(body), ct, requestedModel: false);
    }

    private static Task<string> CallGenerateAsync(string prompt, string system, string model, double temperature, int maxTokens, CancellationToken ct)
    {
        var body = new
        {
            prompt,
            system_instruction = system,
            temperature,
            max_output_tokens = maxTokens
        };
        return SendProxyRequestAsync("openrouter_generate", model, JsonSerializer.Serialize(body), ct);
    }

    /// <summary>
    /// A short, non-streaming generation for small background jobs, such as the calendar's meeting-type
    /// label. Background priority yields to anything the user is waiting on.
    /// </summary>
    internal static Task<string> GenerateShortTextAsync(string prompt, string system, int maxTokens, CancellationToken ct)
    {
        var body = new { prompt, system_instruction = system, temperature = 0.0, max_output_tokens = maxTokens };
        return SendProxyRequestAsync("openrouter_generate", AppConfig.PrimaryGeminiModel, JsonSerializer.Serialize(body), ct, background: true);
    }

    private static async Task<string> SendProxyRequestAsync(
        string requestType,
        string model,
        string bodyJson,
        CancellationToken ct,
        bool requestedModel = true,
        bool background = false)
    {
        var token = await SupabaseService.Shared.GetAccessTokenAsync(forceRefresh: false);
        using var request = new HttpRequestMessage(HttpMethod.Post, ProxyUrl);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add(DeviceIdentity.HeaderName, DeviceIdentity.Identifier);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Headers.Add("x-request-type", requestType);
        request.Headers.Add("x-model", model);
        // macOS sends the requested model on generate calls (not vision) and the
        // active profile on both; without the profile the plan's saved-profile
        // limit is not enforced per profile.
        if (requestedModel) request.Headers.Add("x-requested-model", model);
        if (ProxyProfileIdentifier.Current() is { } profileId) request.Headers.Add("x-profile-id", profileId);
        if (background) request.Headers.Add("x-request-priority", "background");
        request.Content = new StringContent(bodyJson, Encoding.UTF8, "application/json");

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
        var core = uniffi.meeting_flow_core.MeetingFlowCoreMethods.ParseScreenInsightResponse(raw);
        var code = core.@code;
        return new CodeAnalysisResult
        {
            ContainsCode = code.containsCode,
            ScreenKind = core.@kind.ToString(),
            Headline = core.@headline,
            KeyPoints = core.@keyPoints,
            Ask = core.@ask,
            WatchOut = core.@watchOut,
            WarrantsSolutionCall = uniffi.meeting_flow_core.MeetingFlowCoreMethods.ScreenAnalysisWarrantsSolutionCall(core),
            Language = code.language,
            ProblemType = ToAppProblemType(code.problemType),
            ProblemStatement = code.problemStatement,
            ExtractedCode = code.extractedCode,
            Constraints = code.constraints,
            ScreenContext = string.IsNullOrWhiteSpace(core.@screenContext)
                ? core.@headline
                : core.@screenContext
        };
    }

    private static CodeSolution ParseSolutionResponse(string raw, string language)
    {
        var core = uniffi.meeting_flow_core.MeetingFlowCoreMethods.ParseCodeSolutionResponse(raw, language);
        return new CodeSolution
        {
            Code = core.code,
            Language = core.language,
            Approach = core.approach,
            TimeComplexity = core.timeComplexity,
            SpaceComplexity = core.spaceComplexity,
            Explanation = core.explanation
        };
    }

    private static uniffi.meeting_flow_core.CodeAnalysisResult ToCoreResult(CodeAnalysisResult analysis) =>
        new(
            containsCode: analysis.ContainsCode,
            screenContext: analysis.ScreenContext,
            problemStatement: analysis.ProblemStatement,
            extractedCode: analysis.ExtractedCode,
            language: analysis.Language,
            problemType: ToCoreProblemType(analysis.ProblemType),
            constraints: analysis.Constraints);

    // The core uses the macOS taxonomy (sql/debugging); the legacy WinUI enum
    // keeps Database/Frontend/Unknown for UI compatibility.
    private static CodeProblemType ToAppProblemType(uniffi.meeting_flow_core.CodeProblemType type) => type switch
    {
        uniffi.meeting_flow_core.CodeProblemType.Algorithm => CodeProblemType.Algorithm,
        uniffi.meeting_flow_core.CodeProblemType.DataStructure => CodeProblemType.DataStructure,
        uniffi.meeting_flow_core.CodeProblemType.SystemDesign => CodeProblemType.SystemDesign,
        uniffi.meeting_flow_core.CodeProblemType.Sql => CodeProblemType.Database,
        _ => CodeProblemType.General
    };

    private static uniffi.meeting_flow_core.CodeProblemType ToCoreProblemType(CodeProblemType type) => type switch
    {
        CodeProblemType.Algorithm => uniffi.meeting_flow_core.CodeProblemType.Algorithm,
        CodeProblemType.DataStructure => uniffi.meeting_flow_core.CodeProblemType.DataStructure,
        CodeProblemType.SystemDesign => uniffi.meeting_flow_core.CodeProblemType.SystemDesign,
        CodeProblemType.Database => uniffi.meeting_flow_core.CodeProblemType.Sql,
        _ => uniffi.meeting_flow_core.CodeProblemType.General
    };
}
