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
/// Mirrors the responsibilities of the macOS response manager.
/// </summary>
internal sealed class WindowsResponseManager : IDisposable
{
    private readonly NetworkMonitor _networkMonitor;
    private readonly AppPreferences _preferences = AppPreferences.Shared;
    private readonly ContextManager _contextManager = new();
    private readonly List<ConversationTurn> _sessionTurns = [];
    private readonly HttpClient _httpClient = new() { Timeout = TimeSpan.FromSeconds(30) };

    private const string ProxyUrl = "https://rapewbvtyyscdjrmpqxc.supabase.co/functions/v1/ai-proxy";

    public WindowsResponseManager(CredentialService credentials, NetworkMonitor networkMonitor)
    {
        _ = credentials;
        _networkMonitor = networkMonitor;
    }

    public int QuestionsAnswered { get; private set; }
    public double SessionCost { get; private set; }

    [Obsolete("API keys are now managed server-side. Use SupabaseService for auth.")]
    public void UpdateApiKey(string apiKey)
    {
        _ = apiKey;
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
            Category = category
        });

        if (evt.Speaker != SpeakerLabel.Interviewer)
        {
            return;
        }

        await GenerateResponseAsync(evt.Text, category, evt.DetectedLanguage);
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
                EndedAt = DateTime.UtcNow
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

    private async Task GenerateResponseAsync(string question, string category, string detectedLanguage)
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

            var profile = ProfileManager.Shared.ActiveProfile;
            var prompt = BuildPrompt(question, category, detectedLanguage, profile);
            var selectedModelRaw = AdaptiveModelSelector.Shared.SelectModel(
                _preferences.SelectedModel,
                _networkMonitor,
                _preferences.AdaptiveModelSelection);

            var responseText = await StreamViaProxyAsync(prompt, selectedModelRaw, 0.35);
            if (string.IsNullOrWhiteSpace(responseText))
            {
                responseText = TemplateLibrary.FindBestMatch(question)?.Answer ?? TemplateLibrary.GetOfflineMessage();
            }

            var alternativeTexts = await GenerateAlternativesAsync(prompt, selectedModelRaw);
            ResponseCache.Shared.Put(question, new CachedResponse
            {
                Text = responseText,
                Category = category,
                LatencyMs = stopwatch.ElapsedMilliseconds,
                EstimatedTokens = EstimateTokens(responseText),
                AlternativeTexts = alternativeTexts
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

    private async Task<List<string>> GenerateAlternativesAsync(string prompt, string model)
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
            AiResponse = responseText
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

    private string BuildPrompt(string question, string category, string detectedLanguage, UserProfileModel profile)
    {
        var systemPrompt = BuildSystemPrompt(profile, detectedLanguage);
        var historySection = BuildHistorySection();

        return $"{systemPrompt}\n\n{historySection}\n\nInterviewer: {question}\nQuestion Category: {category}\nYour answer:";
    }

    private string BuildHistorySection()
    {
        var priorTurns = _sessionTurns.Count > 1
            ? _sessionTurns.Take(_sessionTurns.Count - 1).TakeLast(18)
            : Enumerable.Empty<ConversationTurn>();

        if (!priorTurns.Any())
        {
            return "=== Start of Interview ===";
        }

        var lines = priorTurns.Select(turn => turn.Speaker switch
        {
            "interviewer" => $"Interviewer: {turn.Text}",
            "candidate" => $"You: {turn.Text}",
            "ai" => $"AI Assistant: {turn.Text}",
            _ => turn.Text
        });

        return "=== Conversation History ===\n" + string.Join("\n", lines);
    }

    private string BuildSystemPrompt(UserProfileModel profile, string detectedLanguage)
    {
        var prompt = new StringBuilder();
        prompt.AppendLine("SYSTEM INSTRUCTIONS:");
        prompt.AppendLine($"You are an AI acting as the candidate in a {profile.MeetingType}.");
        prompt.AppendLine();
        prompt.AppendLine("YOUR PERSONA:");
        prompt.AppendLine($"- Role: {profile.ExperienceLevel} {profile.Role} in the {profile.Industry} industry.");

        if (!string.IsNullOrWhiteSpace(profile.CompanyName))
        {
            prompt.AppendLine($"- Interviewing at: {profile.CompanyName}");
        }
        if (!string.IsNullOrWhiteSpace(profile.JobDescription))
        {
            prompt.AppendLine($"- Target Role Description: {profile.JobDescription}");
        }

        prompt.AppendLine();
        prompt.AppendLine("YOUR TASK:");
        prompt.AppendLine("Respond naturally, stay in character, and give direct, context-aware answers.");
        prompt.AppendLine("Do not repeat the question back. Do not mention AI or tools.");
        prompt.AppendLine();
        prompt.AppendLine("TONE RULES:");
        prompt.AppendLine(profile.Tone switch
        {
            "Formal & Professional" => "- Use formal, precise language without filler.",
            "Friendly & Casual" => "- Use a warm, conversational tone while staying professional.",
            "Highly Technical" => "- Use specific technical terminology and trade-off analysis.",
            "Executive/Strategic" => "- Focus on business impact, leadership, and strategic outcomes.",
            _ => "- Balance professionalism with approachability."
        });
        prompt.AppendLine();
        prompt.AppendLine("LENGTH RULES:");
        prompt.AppendLine(profile.ResponseLength switch
        {
            "Concise & Direct" => "- Keep answers to 2-3 sentences and lead with the answer.",
            "Comprehensive" => "- Give a comprehensive answer with evidence and outcomes.",
            _ => "- Provide a detailed answer with one concrete example or metric."
        });

        if (profile.UseBulletPoints)
        {
            prompt.AppendLine();
            prompt.AppendLine("FORMATTING: Use bullet points for multi-part answers when it improves clarity.");
        }

        if (profile.SimpleLanguage)
        {
            prompt.AppendLine();
            prompt.AppendLine("LANGUAGE: Use plain language and avoid jargon unless the interviewer uses it first.");
        }

        prompt.AppendLine();
        prompt.AppendLine("QUESTION-TYPE GUIDANCE:");
        prompt.AppendLine("- Behavioral: use the STAR method and include measurable outcomes.");
        prompt.AppendLine("- Technical: explain trade-offs, edge cases, and concrete implementation details.");
        prompt.AppendLine("- Situational: show structured reasoning and prioritization.");
        prompt.AppendLine("- Small Talk: be warm, concise, and relevant to the role.");
        prompt.AppendLine("SPECIFICITY RULE: Prefer concrete details such as metrics, timeframes, and tools over vague claims.");

        if (!string.IsNullOrWhiteSpace(profile.ResumeText))
        {
            prompt.AppendLine();
            prompt.AppendLine("CANDIDATE PROFESSIONAL BACKGROUND:");
            prompt.AppendLine(profile.ResumeText);
        }

        if (!string.IsNullOrWhiteSpace(profile.ExtraContext))
        {
            prompt.AppendLine();
            prompt.AppendLine("ADDITIONAL CONTEXT:");
            prompt.AppendLine(profile.ExtraContext);
        }

        prompt.AppendLine();
        prompt.AppendLine("STRICT RULES:");
        prompt.AppendLine("1. Never use placeholders like [Company Name] or [Your Name].");
        prompt.AppendLine("2. Always answer in the first person.");
        prompt.AppendLine($"3. Respond in {(profile.InterviewLanguage == "en" ? "English" : $"the language with code {profile.InterviewLanguage}")} and adapt if the detected language changes ({detectedLanguage}).");
        prompt.AppendLine("4. Do not start with filler like 'Certainly' or 'Great question'.");
        prompt.AppendLine("5. If the question is slightly unclear, answer the most likely interpretation confidently.");

        return prompt.ToString().Trim();
    }

    private async Task<string> StreamViaProxyAsync(string prompt, string model, double temperature)
    {
        var token = SupabaseService.Shared.GetAccessToken();
        var request = new HttpRequestMessage(HttpMethod.Post, ProxyUrl);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Headers.Add("x-request-type", "gemini_stream");
        request.Headers.Add("x-model", model);
        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("text/event-stream"));
        request.Content = new StringContent(JsonSerializer.Serialize(new { prompt, temperature }), Encoding.UTF8, "application/json");

        var response = await _httpClient.SendAsync(request, HttpCompletionOption.ResponseHeadersRead);
        response.EnsureSuccessStatusCode();

        var streamBuilder = new StringBuilder();
        using var stream = await response.Content.ReadAsStreamAsync();
        using var reader = new StreamReader(stream);

        while (await reader.ReadLineAsync() is { } line)
        {
            if (!line.StartsWith("data: ", StringComparison.Ordinal))
            {
                continue;
            }

            var jsonStr = line[6..];
            if (jsonStr == "[DONE]")
            {
                break;
            }

            try
            {
                var chunk = JsonSerializer.Deserialize<JsonElement>(jsonStr);
                if (chunk.TryGetProperty("candidates", out var candidates) && candidates.GetArrayLength() > 0)
                {
                    var first = candidates[0];
                    if (first.TryGetProperty("content", out var content) &&
                        content.TryGetProperty("parts", out var parts) &&
                        parts.GetArrayLength() > 0 &&
                        parts[0].TryGetProperty("text", out var text))
                    {
                        var tokenText = text.GetString() ?? string.Empty;
                        streamBuilder.Append(tokenText);
                        EventBus.Shared.PublishResponseToken(tokenText);
                    }
                }
            }
            catch
            {
            }
        }

        return streamBuilder.ToString().Trim();
    }

    private async Task<string> GenerateViaProxyAsync(string prompt, string model, double temperature)
    {
        var token = SupabaseService.Shared.GetAccessToken();
        var request = new HttpRequestMessage(HttpMethod.Post, ProxyUrl);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Headers.Add("x-request-type", "gemini_generate");
        request.Headers.Add("x-model", model);
        request.Content = new StringContent(JsonSerializer.Serialize(new { prompt, temperature }), Encoding.UTF8, "application/json");

        var response = await _httpClient.SendAsync(request);
        response.EnsureSuccessStatusCode();

        var responseBody = await response.Content.ReadAsStringAsync();
        var json = JsonSerializer.Deserialize<JsonElement>(responseBody);

        if (json.TryGetProperty("candidates", out var candidates) && candidates.GetArrayLength() > 0)
        {
            var first = candidates[0];
            if (first.TryGetProperty("content", out var content) &&
                content.TryGetProperty("parts", out var parts) &&
                parts.GetArrayLength() > 0 &&
                parts[0].TryGetProperty("text", out var text))
            {
                return text.GetString() ?? string.Empty;
            }
        }

        return string.Empty;
    }

    private int EstimateTokens(string text)
    {
        if (string.IsNullOrWhiteSpace(text))
        {
            return 0;
        }

        var words = text.Split(new[] { ' ', '\r', '\n', '\t' }, StringSplitOptions.RemoveEmptyEntries).Length;
        return (int)Math.Max(1, words * 1.33);
    }

    private double EstimateCost(int inputTokens, int outputTokens, string model)
    {
        double inputRate = 0.075 / 1_000_000;
        double outputRate = 0.30 / 1_000_000;

        if (model.Contains("pro", StringComparison.OrdinalIgnoreCase))
        {
            inputRate = 3.50 / 1_000_000;
            outputRate = 10.50 / 1_000_000;
        }

        return (inputTokens * inputRate) + (outputTokens * outputRate);
    }

    public void Dispose()
    {
        _contextManager.Dispose();
        _httpClient.Dispose();
    }
}
