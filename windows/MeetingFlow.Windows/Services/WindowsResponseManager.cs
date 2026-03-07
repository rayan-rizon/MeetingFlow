using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Threading.Tasks;
using uniffi.interview_ai_core;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Cache/template/live-response manager for the Windows app.
/// Mirrors the responsibilities of macOS ResponseManager.
/// </summary>
internal sealed class WindowsResponseManager : IDisposable
{
    private readonly NetworkMonitor _networkMonitor;
    private readonly AppPreferences _preferences = AppPreferences.Shared;
    private readonly ContextManager _contextManager = new();
    private readonly List<ConversationTurn> _sessionTurns = new();
    private readonly HttpClient _httpClient = new() { Timeout = TimeSpan.FromSeconds(30) };

    private const string ProxyUrl = "https://rapewbvtyyscdjrmpqxc.supabase.co/functions/v1/ai-proxy";

    public WindowsResponseManager(CredentialService credentials, NetworkMonitor networkMonitor)
    {
        _networkMonitor = networkMonitor;
    }

    public int QuestionsAnswered { get; private set; }
    public double SessionCost { get; private set; }

    [Obsolete("API keys are now managed server-side. Use SupabaseService for auth.")]
    public void UpdateApiKey(string apiKey)
    {
        // No-op: API keys are now server-side via ai-proxy Edge Function.
        // Kept for binary compatibility.
    }

    public async Task HandleTurnAsync(TranscriptionEvent evt)
    {
        var category = evt.Speaker == SpeakerLabel.Interviewer
            ? _contextManager.Classify(evt.Text).ToDisplayCategory()
            : "General";

        _contextManager.AddTurn(CoreMappings.ToCoreTurn(
            evt.Text,
            evt.Speaker,
            evt.Confidence,
            evt.DetectedLanguage,
            category));

        _sessionTurns.Add(new ConversationTurn
        {
            Timestamp = DateTime.UtcNow,
            Speaker = evt.Speaker.ToSessionSpeaker(),
            Text = evt.Text,
            Category = category,
        });

        if (evt.Speaker != SpeakerLabel.Interviewer)
        {
            return;
        }

        await GenerateResponseAsync(evt.Text, category);
    }

    public void SaveAndReset(string profileName, string role, string industry)
    {
        if (_sessionTurns.Count > 0)
        {
            SessionStore.Shared.Save(new MeetingSession
            {
                ProfileName = profileName,
                Role = role,
                Industry = industry,
                Turns = _sessionTurns.ToList(),
                TotalResponses = _sessionTurns.Count(turn => !string.IsNullOrWhiteSpace(turn.AiResponse) || turn.Speaker == "ai"),
                EndedAt = DateTime.UtcNow,
            });
        }

        _contextManager.ClearHistory();
        _sessionTurns.Clear();
        QuestionsAnswered = 0;
        SessionCost = 0;
    }

    public void Clear()
    {
        _contextManager.ClearHistory();
        _sessionTurns.Clear();
        QuestionsAnswered = 0;
        SessionCost = 0;
    }

    private async Task GenerateResponseAsync(string question, string category)
    {
        var responseId = Guid.NewGuid();
        EventBus.Shared.PublishResponseStarted(responseId);
        var stopwatch = Stopwatch.StartNew();

        try
        {
            if (ResponseCache.Shared.Get(question) is { } cached)
            {
                await PublishCompletedResponseAsync(
                    responseId,
                    cached.Text,
                    category,
                    stopwatch.ElapsedMilliseconds,
                    cached.EstimatedTokens,
                    cached.EstimatedTokens,
                    cached.AlternativeTexts,
                    billable: false);
                return;
            }

            if (!_networkMonitor.IsConnected)
            {
                var offline = TemplateLibrary.FindBestMatch(question)?.Answer ?? TemplateLibrary.GetOfflineMessage();
                await PublishCompletedResponseAsync(
                    responseId,
                    offline,
                    category,
                    stopwatch.ElapsedMilliseconds,
                    EstimateTokens(question),
                    EstimateTokens(offline),
                    isTemplate: true,
                    billable: false);
                return;
            }

            if (!SupabaseService.Shared.IsAuthenticated)
            {
                throw new InvalidOperationException("Not authenticated. Please sign in.");
            }

            var profile = ProfileManager.Shared.ActiveProfile.ToCoreProfile();
            var prompt = _contextManager.BuildPrompt(question, profile);
            var selectedModelRaw = AdaptiveModelSelector.Shared.SelectModel(
                _preferences.SelectedModel,
                _networkMonitor,
                _preferences.AdaptiveModelSelection);

            // Route through ai-proxy Edge Function
            var responseText = await StreamViaProxyAsync(prompt, selectedModelRaw, _preferences.GenerationTemperature);

            if (string.IsNullOrWhiteSpace(responseText))
            {
                responseText = TemplateLibrary.FindBestMatch(question)?.Answer ?? TemplateLibrary.GetOfflineMessage();
            }

            var alternativeTexts = await GenerateAlternativesAsync(question, prompt, selectedModelRaw);
            ResponseCache.Shared.Put(question, new CachedResponse
            {
                Text = responseText,
                Category = category,
                LatencyMs = stopwatch.ElapsedMilliseconds,
                EstimatedTokens = EstimateTokens(responseText),
                AlternativeTexts = alternativeTexts,
            });

            await PublishCompletedResponseAsync(
                responseId,
                responseText,
                category,
                stopwatch.ElapsedMilliseconds,
                EstimateTokens(prompt),
                EstimateTokens(responseText),
                alternativeTexts);
        }
        catch (Exception ex)
        {
            EventBus.Shared.PublishError(new ErrorEvent("AI", ex.Message, ex));
        }
    }

    private async Task<List<string>> GenerateAlternativesAsync(string question, string prompt, string model)
    {
        if (!SupabaseService.Shared.IsAuthenticated || !_networkMonitor.IsConnected)
        {
            return [];
        }

        try
        {
            var alternate = await GenerateViaProxyAsync(
                prompt + "\n\nProvide one distinct alternative answer with the same persona and constraints.",
                model,
                0.75);

            return string.IsNullOrWhiteSpace(alternate) ? [] : [alternate.Trim()];
        }
        catch
        {
            return [];
        }
    }

    private async Task PublishCompletedResponseAsync(
        Guid responseId,
        string responseText,
        string category,
        long latencyMs,
        int inputTokens,
        int outputTokens,
        IReadOnlyList<string>? alternativeTexts = null,
        bool isTemplate = false,
        bool billable = true)
    {
        QuestionsAnswered += 1;
        if (billable)
        {
            SessionCost += EstimateCost(inputTokens, outputTokens, _preferences.SelectedModel);
        }

        _sessionTurns.Add(new ConversationTurn
        {
            Timestamp = DateTime.UtcNow,
            Speaker = "ai",
            Text = responseText,
            Category = category,
            AiResponse = responseText,
        });

        EventBus.Shared.PublishResponseComplete(new ResponseCompleteEvent(
            responseId,
            responseText,
            category,
            latencyMs,
            inputTokens,
            outputTokens,
            alternativeTexts ?? []));

        await Task.CompletedTask;
        AppLogger.AI.Info($"{(isTemplate ? "Template" : "Live")} response ready in {latencyMs}ms");
    }

    // ── Proxy Methods ─────────────────────────────────────

    /// <summary>
    /// Stream AI response via the ai-proxy Edge Function with SSE parsing.
    /// </summary>
    private async Task<string> StreamViaProxyAsync(string prompt, string model, double temperature)
    {
        var token = SupabaseService.Shared.GetAccessToken();
        var request = new HttpRequestMessage(HttpMethod.Post, ProxyUrl);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Headers.Add("x-request-type", "gemini_stream");
        request.Headers.Add("x-model", model);
        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("text/event-stream"));

        var body = new { prompt, temperature };
        request.Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json");

        var response = await _httpClient.SendAsync(request, HttpCompletionOption.ResponseHeadersRead);
        response.EnsureSuccessStatusCode();

        var streamBuilder = new StringBuilder();
        using var stream = await response.Content.ReadAsStreamAsync();
        using var reader = new StreamReader(stream);

        while (await reader.ReadLineAsync() is { } line)
        {
            if (!line.StartsWith("data: ")) continue;
            var jsonStr = line[6..];
            if (jsonStr == "[DONE]") break;

            try
            {
                var chunk = JsonSerializer.Deserialize<JsonElement>(jsonStr);
                if (chunk.TryGetProperty("candidates", out var candidates) &&
                    candidates.GetArrayLength() > 0)
                {
                    var first = candidates[0];
                    if (first.TryGetProperty("content", out var content) &&
                        content.TryGetProperty("parts", out var parts) &&
                        parts.GetArrayLength() > 0 &&
                        parts[0].TryGetProperty("text", out var text))
                    {
                        var tokenText = text.GetString() ?? "";
                        streamBuilder.Append(tokenText);
                        EventBus.Shared.PublishResponseToken(tokenText);
                    }
                }
            }
            catch { /* skip malformed chunk */ }
        }

        return streamBuilder.ToString().Trim();
    }

    /// <summary>
    /// Generate a full response (non-streaming) via the ai-proxy Edge Function.
    /// </summary>
    private async Task<string> GenerateViaProxyAsync(string prompt, string model, double temperature)
    {
        var token = SupabaseService.Shared.GetAccessToken();
        var request = new HttpRequestMessage(HttpMethod.Post, ProxyUrl);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Headers.Add("x-request-type", "gemini_generate");
        request.Headers.Add("x-model", model);

        var body = new { prompt, temperature };
        request.Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json");

        var response = await _httpClient.SendAsync(request);
        response.EnsureSuccessStatusCode();

        var responseBody = await response.Content.ReadAsStringAsync();
        var json = JsonSerializer.Deserialize<JsonElement>(responseBody);

        if (json.TryGetProperty("candidates", out var candidates) &&
            candidates.GetArrayLength() > 0)
        {
            var first = candidates[0];
            if (first.TryGetProperty("content", out var content) &&
                content.TryGetProperty("parts", out var parts) &&
                parts.GetArrayLength() > 0 &&
                parts[0].TryGetProperty("text", out var text))
            {
                return text.GetString() ?? "";
            }
        }

        return "";
    }

    public void Dispose()
    {
        _contextManager.Dispose();
        _httpClient.Dispose();
    }
}
