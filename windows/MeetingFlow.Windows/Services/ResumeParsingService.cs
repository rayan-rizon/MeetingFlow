using System;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Threading.Tasks;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Windows companion to the macOS resume parsing flow.
/// Uses the same Supabase ai-proxy so profile autofill stays server-side.
/// </summary>
public sealed class ResumeParsingService
{
    private const string ProxyUrl = "https://rapewbvtyyscdjrmpqxc.supabase.co/functions/v1/ai-proxy";
    private readonly HttpClient _httpClient = new() { Timeout = TimeSpan.FromSeconds(45) };

    public static readonly ResumeParsingService Shared = new();

    private ResumeParsingService()
    {
    }

    public async Task<ResumeParseResult> ParseTextAsync(string rawText)
    {
        if (string.IsNullOrWhiteSpace(rawText))
        {
            throw new InvalidOperationException("Resume text is empty.");
        }

        if (!SupabaseService.Shared.IsAuthenticated)
        {
            throw new InvalidOperationException("Sign in to use Smart Profile Fill.");
        }

        var token = SupabaseService.Shared.GetAccessToken();
        var prompt = BuildPrompt(rawText);

        var request = new HttpRequestMessage(HttpMethod.Post, ProxyUrl);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Headers.Add("x-request-type", "gemini_generate");
        request.Headers.Add("x-model", "gemini-2.5-flash");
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

    private static string BuildPrompt(string rawText)
    {
        return $@"You are an expert HR assistant. Extract professional profile information from the text below.
Return ONLY valid JSON with these keys: industry, role, experienceLevel, extraContext.
- industry: short industry label like Technology, Finance, Healthcare
- role: the candidate's primary target or current role
- experienceLevel: concise level like Entry-Level, Mid-Level, Senior, Staff, Manager, Director
- extraContext: a compact 2-4 sentence professional summary that can be used as interview background context
If a field is unknown, return an empty string.
Do not wrap the JSON in markdown fences.

SOURCE TEXT:
{rawText}";
    }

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
        var cleaned = text.Trim();
        if (cleaned.StartsWith("```") && cleaned.Contains("{"))
        {
            cleaned = cleaned[(cleaned.IndexOf('{'))..];
            cleaned = cleaned[..(cleaned.LastIndexOf('}') + 1)];
        }

        return JsonSerializer.Deserialize<ResumeParseResult>(cleaned, new JsonSerializerOptions
        {
            PropertyNameCaseInsensitive = true
        }) ?? new ResumeParseResult();
    }
}

public sealed class ResumeParseResult
{
    public string Industry { get; set; } = string.Empty;
    public string Role { get; set; } = string.Empty;
    public string ExperienceLevel { get; set; } = string.Empty;
    public string ExtraContext { get; set; } = string.Empty;
}
