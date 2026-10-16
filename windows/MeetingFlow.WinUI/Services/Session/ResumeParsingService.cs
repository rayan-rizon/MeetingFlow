using System;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Windows companion to the macOS resume parsing flow.
/// Uses the same Supabase ai-proxy so profile autofill stays server-side.
/// </summary>
public sealed class ResumeParsingService
{
    private const string ProxyUrl = SupabaseService.ProxyUrl;
    private readonly HttpClient _httpClient = new() { Timeout = TimeSpan.FromSeconds(45) };

    public static readonly ResumeParsingService Shared = new();

    private ResumeParsingService()
    {
    }

    public async Task<ResumeParseResult> ParseTextAsync(string rawText)
    {
        if (string.IsNullOrWhiteSpace(rawText))
        {
            throw new UserFacingException("Enter resume text before using Smart Profile Fill.");
        }

        if (!SupabaseService.Shared.IsAuthenticated)
        {
            throw new UserFacingException("Sign in to use Smart Profile Fill.");
        }

        var token = SupabaseService.Shared.GetAccessToken();
        var prompt = BuildPrompt(rawText);

        var request = new HttpRequestMessage(HttpMethod.Post, ProxyUrl);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add(DeviceIdentity.HeaderName, DeviceIdentity.Identifier);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Headers.Add("x-request-type", "openrouter_generate");
        request.Headers.Add("x-model", AppConfig.PrimaryGeminiModel);
        request.Content = new StringContent(
            JsonSerializer.Serialize(new { prompt, temperature = 0.1 }),
            Encoding.UTF8,
            "application/json");

        var response = await _httpClient.SendAsync(request);
        response.EnsureSuccessStatusCode();

        var body = await response.Content.ReadAsStringAsync();
        var text = ExtractText(body);
        return ParseJson(text);
    }

    // Prompt construction and response parsing live in the shared Rust core
    // (resume_parsing.rs) — identical to macOS, including companyName support.
    private static string BuildPrompt(string rawText) =>
        uniffi.meeting_flow_core.MeetingFlowCoreMethods.BuildResumeParsingPrompt(rawText);

    private static string ExtractText(string responseBody)
    {
        var json = JsonSerializer.Deserialize<JsonElement>(responseBody);
        if (json.TryGetProperty("candidates", out var candidates) &&
            candidates.GetArrayLength() > 0)
        {
            var first = candidates[0];
            if (first.TryGetProperty("content", out var content) &&
                content.TryGetProperty("parts", out var parts) &&
                parts.GetArrayLength() > 0 &&
                parts[0].TryGetProperty("text", out var textElement))
            {
                return textElement.GetString() ?? string.Empty;
            }
        }

        return responseBody;
    }

    private static ResumeParseResult ParseJson(string text)
    {
        var parsed = uniffi.meeting_flow_core.MeetingFlowCoreMethods.ParseResumeProfile(text);
        return new ResumeParseResult
        {
            Industry = parsed.industry ?? string.Empty,
            Role = parsed.role ?? string.Empty,
            ExperienceLevel = parsed.experienceLevel ?? string.Empty,
            CompanyName = parsed.companyName ?? string.Empty,
            ExtraContext = parsed.extraContext ?? string.Empty
        };
    }
}

public sealed class ResumeParseResult
{
    public string Industry { get; set; } = string.Empty;
    public string Role { get; set; } = string.Empty;
    public string ExperienceLevel { get; set; } = string.Empty;
    public string CompanyName { get; set; } = string.Empty;
    public string ExtraContext { get; set; } = string.Empty;
}
