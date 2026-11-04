using System;
using System.Collections.Generic;
using System.Linq;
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
    Unknown,
    Debugging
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
    public string Examples { get; init; } = string.Empty;
    public string Say { get; init; } = string.Empty;
    public string ScreenContext { get; init; } = string.Empty;
    /// <summary>The shared-core reading this came from, for follow-up prompts.</summary>
    internal uniffi.meeting_flow_core.ScreenAnalysis? Core { get; init; }
    public bool HasInsight => !string.IsNullOrWhiteSpace(Headline) || KeyPoints.Count > 0;
    /// <summary>A bug to fix rather than a fresh problem to solve.</summary>
    public bool IsDebugging => WarrantsSolutionCall &&
        (ProblemType == CodeProblemType.Debugging || string.Equals(ScreenKind, "Diagnostic", StringComparison.OrdinalIgnoreCase));
}

public sealed class CodeSolution
{
    public string Code { get; init; } = string.Empty;
    public string Language { get; init; } = string.Empty;
    public string Approach { get; init; } = string.Empty;
    public string TimeComplexity { get; init; } = string.Empty;
    public string SpaceComplexity { get; init; } = string.Empty;
    public string Explanation { get; init; } = string.Empty;
    public IReadOnlyList<string> EdgeCases { get; init; } = Array.Empty<string>();
    /// <summary>One line per on-screen example: the traced result and whether it matched.</summary>
    public IReadOnlyList<string> Checks { get; init; } = Array.Empty<string>();
    /// <summary>For a bug fix: what changed and why.</summary>
    public string Changes { get; init; } = string.Empty;
    public int PassingChecks { get; init; }
    /// <summary>What actually ran the examples ("Ran with Python 3.12.4"); empty when <see cref="Checks"/> are only the model's own hand trace.</summary>
    public string VerifiedBy { get; init; } = string.Empty;
    public bool WasRun => !string.IsNullOrEmpty(VerifiedBy);
    internal uniffi.meeting_flow_core.CodeSolution? Core { get; init; }
}

/// <summary>
/// The one place that decides whether a capture request may be sent
/// (macOS CaptureBilling). Grabbing pixels is free: only a request that
/// reaches the AI proxy is gated and counted, so stacking a second shot for
/// the same question is never refused by the capture cooldown.
/// </summary>
public static class CaptureBilling
{
    public enum Kind { Vision, Text }

    /// <summary>Why a request may not be sent, or null. Counts it when allowed.</summary>
    public static string? TryBegin(Kind kind)
    {
        var subscription = SubscriptionService.Shared;
        if (!subscription.CanUseVision) return "Screen capture is not included in this plan.";
        if (!subscription.CanStartBillableRequest) return subscription.IsFreePlan
            ? "You're out of credits. Choose a plan to keep going."
            : "You're out of credits. Add a Boost pack or upgrade to keep going.";
        bool allowed = kind == Kind.Vision ? subscription.TryBeginScreenCapture() : subscription.TryBeginCaptureTextRequest();
        if (!allowed)
            return kind == Kind.Vision
                ? "Screen capture is cooling down or its hourly limit was reached. Try again shortly."
                : "You've asked a lot this hour. Take a short break or upgrade.";
        return null;
    }
}

public sealed class CaptureRequestBlockedException(string message) : Exception(message);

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
    /// <summary>
    /// Code solutions follow the user's model pick. Screens are read by
    /// Claude Sonnet when it is the pick (Premium users choose it for exactly
    /// this), otherwise by <see cref="AppConfig.ScreenReaderModel"/> (macOS parity).
    /// </summary>
    private static string SolutionModel => SubscriptionService.Shared.EffectiveModel(AppPreferences.Shared.SelectedModel);
    private static string VisionModel => SolutionModel == AppConfig.ClaudeSonnetModel ? SolutionModel : AppConfig.ScreenReaderModel;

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
    public Task<CodeAnalysisResult> AnalyzeScreenshotAsync(
        string imageBase64,
        CaptureSignature? signature,
        CancellationToken ct = default) =>
        AnalyzeScreenshotAsync(imageBase64, signature, imageCount: 1, ct);

    /// <summary>
    /// Reads one capture, or <paramref name="imageCount"/> screenshots stacked on
    /// one numbered sheet, as one screen. Gated and metered here, after the cache
    /// check, so a cached reading is never charged or counted.
    /// </summary>
    public async Task<CodeAnalysisResult> AnalyzeScreenshotAsync(
        string imageBase64,
        CaptureSignature? signature,
        int imageCount,
        CancellationToken ct = default,
        Action? onRetry = null)
    {
        if (imageCount <= 1) signature ??= CaptureSignature.FromBase64Jpeg(imageBase64);
        else signature = null;
        if (signature is not null && _readingCache.Reading(signature) is { } cached)
        {
            AppLogger.AI.Info("Screen analysis served from session cache — no request made");
            return cached;
        }

        // The unified screen-insight contract is shared with macOS. It covers
        // code, documents, slides, data, diagnostics, and design surfaces; a
        // solution call is made only when the parsed result warrants it.
        var prompt = uniffi.meeting_flow_core.MeetingFlowCoreMethods.BuildScreenInsightPromptFor((uint)Math.Max(1, imageCount));
        if (CaptureBilling.TryBegin(CaptureBilling.Kind.Vision) is { } reason) throw new CaptureRequestBlockedException(reason);

        var metered = SubscriptionService.Shared.BeginMeteredAIRequest();
        try
        {
            // The proxy clamps output at 2,048; 1,024 cut long problems and their
            // starter code short. Billing settles on what the model wrote.
            var raw = await CallVisionAsync(prompt, imageBase64, VisionModel, temperature: 0.1, maxTokens: VisionMaxOutputTokens, ct);
            var result = ParseAnalysisResponse(raw);
            // A refusal or a prose reply parses to nothing. Ask once more, with a
            // prompt that says what was missed, before telling the user it failed.
            if (result.Core is { } first && uniffi.meeting_flow_core.MeetingFlowCoreMethods.ScreenReadNeedsRetry(first))
            {
                AppLogger.AI.Info("Screen analysis came back empty — retrying once");
                onRetry?.Invoke();
                ct.ThrowIfCancellationRequested();
                var retryPrompt = uniffi.meeting_flow_core.MeetingFlowCoreMethods.BuildScreenInsightRetryPrompt((uint)Math.Max(1, imageCount));
                var second = await CallVisionAsync(retryPrompt, imageBase64, VisionModel, temperature: 0.1, maxTokens: VisionMaxOutputTokens, ct);
                var retried = ParseAnalysisResponse(second);
                if (retried.HasInsight) result = retried;
            }
            if (signature is not null && result.HasInsight) _readingCache.Store(result, signature);
            return result;
        }
        catch (Exception ex)
        {
            AppLogger.AI.Error($"CodeAnalysisService: analysis failed: {ex.Message}");
            throw;
        }
        finally
        {
            SubscriptionService.Shared.FinishMeteredAIRequest(metered);
        }
    }

    public const int VisionMaxOutputTokens = 2048;
    public const int SolutionMaxOutputTokens = 2048;

    /// <summary>The language the next solution is written in (shared-core rule).</summary>
    public static string ResolveLanguage(CodeAnalysisResult analysis) =>
        uniffi.meeting_flow_core.MeetingFlowCoreMethods.ResolveSolutionLanguage(
            analysis.Language, AppPreferences.Shared.CodingLanguage, ToCoreProblemType(analysis.ProblemType));

    /// <summary>
    /// Streams a solution; <paramref name="onPartial"/> receives it re-parsed as
    /// tokens arrive, so the approach shows first and the code grows line by line.
    /// </summary>
    public async Task<CodeSolution?> StreamSolutionAsync(
        CodeAnalysisResult analysis, string language, Action<CodeSolution> onPartial, CancellationToken ct = default)
    {
        if (!analysis.ContainsCode || string.IsNullOrWhiteSpace(analysis.ProblemStatement)) return null;
        var prompt = uniffi.meeting_flow_core.MeetingFlowCoreMethods.BuildCodeSolutionPromptWith(ToCoreResult(analysis), language);
        var system = uniffi.meeting_flow_core.MeetingFlowCoreMethods.BuildCodeSolutionSystemInstruction(
            ProfileManager.Shared.ActiveProfile.Role ?? string.Empty);
        var raw = await StreamTextAsync(prompt, system, SolutionMaxOutputTokens,
            partial => onPartial(ParseSolutionResponse(partial, language)), ct);
        return ParseSolutionResponse(raw, language);
    }

    /// <summary>The follow-ups offered for a reading, in key order (1–6).</summary>
    internal static IReadOnlyList<uniffi.meeting_flow_core.CaptureFollowUp> FollowUpActions(CodeAnalysisResult analysis, bool hasSolution) =>
        analysis.Core is { } core
            ? uniffi.meeting_flow_core.MeetingFlowCoreMethods.CaptureFollowUpActions(core, hasSolution)
            : Array.Empty<uniffi.meeting_flow_core.CaptureFollowUp>();

    internal static string FollowUpLabel(uniffi.meeting_flow_core.CaptureFollowUp action) =>
        uniffi.meeting_flow_core.MeetingFlowCoreMethods.CaptureFollowUpLabel(action);

    internal static bool FollowUpProducesCode(uniffi.meeting_flow_core.CaptureFollowUp action) =>
        uniffi.meeting_flow_core.MeetingFlowCoreMethods.CaptureFollowUpProducesCode(action);

    /// <summary>
    /// One follow-up as a text request built from the existing reading — no
    /// screenshot is uploaded again. Code-producing actions return a solution;
    /// the rest return a note.
    /// </summary>
    internal async Task<(CodeSolution? Solution, string? Note)> StreamFollowUpAsync(
        uniffi.meeting_flow_core.CaptureFollowUp action,
        CodeAnalysisResult analysis,
        CodeSolution? solution,
        string language,
        Action<CodeSolution> onSolution,
        Action<string> onNote,
        CancellationToken ct = default)
    {
        if (analysis.Core is not { } core) return (null, null);
        bool producesCode = FollowUpProducesCode(action);
        var prompt = uniffi.meeting_flow_core.MeetingFlowCoreMethods.BuildCaptureFollowUpPrompt(core, solution?.Core, action, language);
        var system = uniffi.meeting_flow_core.MeetingFlowCoreMethods.BuildCaptureFollowUpSystemInstruction(
            ProfileManager.Shared.ActiveProfile.Role ?? string.Empty, producesCode);
        int ceiling = (int)uniffi.meeting_flow_core.MeetingFlowCoreMethods.CaptureFollowUpMaxOutputTokens(action);
        if (producesCode)
        {
            var raw = await StreamTextAsync(prompt, system, ceiling, partial => onSolution(ParseSolutionResponse(partial, language)), ct);
            return (ParseSolutionResponse(raw, language), null);
        }
        var text = await StreamTextAsync(prompt, system, ceiling, onNote, ct);
        return (null, text.Trim());
    }

    /// <summary>Lines of a fix that differ from the code on screen (1-based).</summary>
    public static IReadOnlyList<int> ChangedLines(string original, string fixedCode) =>
        uniffi.meeting_flow_core.MeetingFlowCoreMethods.CodeSolutionChangedLines(original, fixedCode).Select(line => (int)line).ToArray();

    private static async Task<HttpResponseMessage> SendStreamRequestAsync(string model, string body, CancellationToken ct)
    {
        using var request = await BuildProxyRequestAsync("openrouter_stream", model, body, requestedModel: true);
        var response = await Http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, ct);
        try
        {
            response.EnsureSuccessStatusCode();
            return response;
        }
        catch
        {
            response.Dispose();
            throw;
        }
    }

    /// <summary>
    /// One gated, metered, streaming text request through the proxy's
    /// openrouter_stream route. SSE chunks are parsed by the shared core.
    /// Partial updates are throttled so the code view is not rebuilt per token.
    /// </summary>
    private static async Task<string> StreamTextAsync(
        string prompt, string system, int maxTokens, Action<string> onPartial, CancellationToken ct)
    {
        if (CaptureBilling.TryBegin(CaptureBilling.Kind.Text) is { } reason) throw new CaptureRequestBlockedException(reason);
        var metered = SubscriptionService.Shared.BeginMeteredAIRequest();
        try
        {
            string model = SubscriptionService.Shared.EffectiveModel(SolutionModel);
            var body = JsonSerializer.Serialize(new
            {
                prompt,
                system_instruction = system,
                temperature = 0.2,
                max_output_tokens = maxTokens
            });
            HttpResponseMessage response;
            try
            {
                response = await SendStreamRequestAsync(model, body, ct);
            }
            catch (HttpRequestException ex) when (WindowsResponseManager.ShouldFallbackToConfiguredModel(ex, model)
                                                  && WindowsResponseManager.AlternateModelFor(model) is not null)
            {
                // Same one retry on the other provider as the old non-streaming solve.
                string alternate = WindowsResponseManager.AlternateModelFor(model)!;
                AppLogger.AI.Warning($"Capture request failed for {model}; retrying with {alternate}");
                response = await SendStreamRequestAsync(alternate, body, ct);
            }
            using var owned = response;
            using var stream = await response.Content.ReadAsStreamAsync(ct);
            using var reader = new System.IO.StreamReader(stream);
            var text = new StringBuilder();
            var lastFlush = DateTime.MinValue;
            while (await reader.ReadLineAsync(ct) is { } line)
            {
                if (!line.StartsWith("data: ", StringComparison.Ordinal)) continue;
                var payload = line[6..];
                if (payload == "[DONE]") break;
                var chunk = uniffi.meeting_flow_core.MeetingFlowCoreMethods.ParseSseChunk(payload);
                if (chunk is null || string.IsNullOrEmpty(chunk.text)) continue;
                text.Append(chunk.text);
                if ((DateTime.UtcNow - lastFlush).TotalMilliseconds >= 80)
                {
                    lastFlush = DateTime.UtcNow;
                    onPartial(text.ToString());
                }
            }
            onPartial(text.ToString());
            return text.ToString();
        }
        finally
        {
            SubscriptionService.Shared.FinishMeteredAIRequest(metered);
        }
    }

    // ── HTTP Helpers ──────────────────────────────────────────

    /// <summary>
    /// A question about an area of the screen the user selected (macOS ResponseManager.askAboutImage):
    /// the same vision route as screen reading, with the meeting's system instruction.
    /// </summary>
    internal sealed record ImageQuestionRequest(string Prompt, string SystemInstruction, string ImageBase64,
        double Temperature = 0.3, int MaxOutputTokens = 900);

    internal static Task<string> AskAboutImageAsync(ImageQuestionRequest request, CancellationToken ct)
    {
        var body = new
        {
            prompt = request.Prompt,
            system_instruction = request.SystemInstruction,
            image_base64 = request.ImageBase64,
            image_mime_type = "image/jpeg",
            temperature = request.Temperature,
            max_output_tokens = request.MaxOutputTokens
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
        using var request = await BuildProxyRequestAsync(requestType, model, bodyJson, requestedModel, background);

        using var response = await Http.SendAsync(request, ct);
        response.EnsureSuccessStatusCode();

        var json = JsonSerializer.Deserialize<JsonElement>(await response.Content.ReadAsStringAsync(ct));
        return ExtractText(json);
    }

    private static async Task<HttpRequestMessage> BuildProxyRequestAsync(
        string requestType, string model, string bodyJson, bool requestedModel, bool background = false)
    {
        var token = await SupabaseService.Shared.GetAccessTokenAsync(forceRefresh: false);
        var request = new HttpRequestMessage(HttpMethod.Post, ProxyUrl);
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
        return request;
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
            Examples = code.examples,
            Say = core.@say,
            Core = core,
            ScreenContext = string.IsNullOrWhiteSpace(core.@screenContext)
                ? core.@headline
                : core.@screenContext
        };
    }

    private static CodeSolution ParseSolutionResponse(string raw, string language) =>
        FromCore(uniffi.meeting_flow_core.MeetingFlowCoreMethods.ParseCodeSolutionResponse(raw, language));

    /// <summary>
    /// Runs the solution's examples for real (shared-core plan, local interpreter)
    /// and returns the solution with the outcome on it. Returns the same solution
    /// when nothing could be run: the setting is off, the language has no
    /// interpreter here, or the code failed the safety scan.
    /// </summary>
    public static async Task<CodeSolution> VerifyAsync(CodeSolution solution, CancellationToken ct = default) =>
        (await CheckAsync(solution, force: false, ct)).Solution;

    /// <summary>
    /// <see cref="VerifyAsync"/> with the reason when the examples could not be run
    /// (no interpreter). <paramref name="force"/> is a deliberate request (the run-again key):
    /// it ignores the setting and runs again even if the solution was already run.
    /// </summary>
    public static async Task<(CodeSolution Solution, string? Note)> CheckAsync(
        CodeSolution solution, bool force, CancellationToken ct = default)
    {
        if ((!force && !AppPreferences.Shared.VerifySolutionsByRunning) || solution.Core is not { } core) return (solution, null);
        if (force) core = core with { verifiedBy = "" };
        var (verified, note) = await CodeVerifier.CheckAsync(core, message => AppLogger.AI.Info(message), ct);
        return string.IsNullOrEmpty(verified.verifiedBy) ? (solution, note) : (FromCore(verified), null);
    }

    private static CodeSolution FromCore(uniffi.meeting_flow_core.CodeSolution core)
    {
        return new CodeSolution
        {
            Code = core.code,
            Language = core.language,
            Approach = core.approach,
            TimeComplexity = core.timeComplexity,
            SpaceComplexity = core.spaceComplexity,
            Explanation = core.explanation,
            EdgeCases = core.edgeCases ?? new List<string>(),
            Checks = core.checks ?? new List<string>(),
            Changes = core.changes ?? string.Empty,
            VerifiedBy = core.verifiedBy ?? string.Empty,
            PassingChecks = (int)uniffi.meeting_flow_core.MeetingFlowCoreMethods.CodeSolutionPassingCheckCount(core),
            Core = core,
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
            constraints: analysis.Constraints,
            examples: analysis.Examples);

    // The core uses the macOS taxonomy (sql/debugging); the legacy WinUI enum
    // keeps Database/Frontend/Unknown for UI compatibility.
    private static CodeProblemType ToAppProblemType(uniffi.meeting_flow_core.CodeProblemType type) => type switch
    {
        uniffi.meeting_flow_core.CodeProblemType.Algorithm => CodeProblemType.Algorithm,
        uniffi.meeting_flow_core.CodeProblemType.DataStructure => CodeProblemType.DataStructure,
        uniffi.meeting_flow_core.CodeProblemType.SystemDesign => CodeProblemType.SystemDesign,
        uniffi.meeting_flow_core.CodeProblemType.Sql => CodeProblemType.Database,
        uniffi.meeting_flow_core.CodeProblemType.Debugging => CodeProblemType.Debugging,
        _ => CodeProblemType.General
    };

    private static uniffi.meeting_flow_core.CodeProblemType ToCoreProblemType(CodeProblemType type) => type switch
    {
        CodeProblemType.Algorithm => uniffi.meeting_flow_core.CodeProblemType.Algorithm,
        CodeProblemType.DataStructure => uniffi.meeting_flow_core.CodeProblemType.DataStructure,
        CodeProblemType.SystemDesign => uniffi.meeting_flow_core.CodeProblemType.SystemDesign,
        CodeProblemType.Database => uniffi.meeting_flow_core.CodeProblemType.Sql,
        CodeProblemType.Debugging => uniffi.meeting_flow_core.CodeProblemType.Debugging,
        _ => uniffi.meeting_flow_core.CodeProblemType.General
    };
}
