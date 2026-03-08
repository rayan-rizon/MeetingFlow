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
            var systemPrompt = BuildSystemPrompt(profile, detectedLanguage);
            var prompt = BuildPrompt(question, category, detectedLanguage, profile);
            var selectedModelRaw = AdaptiveModelSelector.Shared.SelectModel(
                _preferences.SelectedModel,
                _networkMonitor,
                _preferences.AdaptiveModelSelection);
            
            var maxTokens = GetMaxTokensForResponseLength(profile.ResponseLength, detectedLanguage);

            var baseTemp = GetTemperatureForMeetingType(profile.MeetingType);
            var responseText = await StreamViaProxyAsync(prompt, systemPrompt, selectedModelRaw, baseTemp, maxTokens);
            if (string.IsNullOrWhiteSpace(responseText))
            {
                responseText = TemplateLibrary.FindBestMatch(question)?.Answer ?? TemplateLibrary.GetOfflineMessage();
            }

            var alternativeTexts = await GenerateAlternativesAsync(prompt, systemPrompt, selectedModelRaw, Math.Min(1.0, baseTemp + 0.08), maxTokens);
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

    private async Task<List<string>> GenerateAlternativesAsync(string prompt, string systemPrompt, string model, double temperature, int maxTokens)
    {
        if (!SupabaseService.Shared.IsAuthenticated || !_networkMonitor.IsConnected)
        {
            return [];
        }

        try
        {
            var altPrompt = prompt + "\n\nWrite two different responses to the above — each taking a slightly different angle, emphasis, or approach, but both equally genuine and strong. Separate them with exactly three dashes on their own line: ---\nDo not number them, label them, or add any preamble. Just the two responses separated by ---.";
            var alternate = await GenerateViaProxyAsync(
                altPrompt,
                systemPrompt,
                model,
                temperature,
                maxTokens);

            if (string.IsNullOrWhiteSpace(alternate))
            {
                return [];
            }

            var parts = alternate.Split(new[] { "---" }, StringSplitOptions.RemoveEmptyEntries)
                                 .Select(p => p.Trim())
                                 .Where(p => p.Length > 0)
                                 .ToList();

            if (parts.Count >= 2)
            {
                return parts;
            }

            if (alternate.Contains("A1:") && alternate.Contains("A2:"))
            {
                var a1Start = alternate.IndexOf("A1:");
                var a2Start = alternate.IndexOf("A2:");
                if (a1Start >= 0 && a2Start > a1Start)
                {
                    var a1 = alternate.Substring(a1Start + 3, a2Start - (a1Start + 3)).Trim();
                    var a2 = alternate.Substring(a2Start + 3).Trim();
                    return [a1, a2];
                }
            }

            return [alternate.Trim()];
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
        var historySection = BuildHistorySection();
        
        return $"{historySection}\n\nInterviewer: {question}\nQuestion Category: {category}\nYour answer:";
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
        prompt.AppendLine("YOUR ROLE:");
        prompt.AppendLine(BuildMeetingTypeContext(profile.MeetingType));
        prompt.AppendLine();
        
        if (!string.IsNullOrWhiteSpace(profile.CompanyName))
        {
            prompt.AppendLine($"- Target Company: {profile.CompanyName}");
        }
        if (!string.IsNullOrWhiteSpace(profile.JobDescription))
        {
            prompt.AppendLine($"- Context Description: {profile.JobDescription}");
        }
        
        prompt.AppendLine();
        prompt.AppendLine("YOUR VOICE:");
        prompt.AppendLine(BuildToneVoice(profile.Tone));
        prompt.AppendLine();
        
        prompt.AppendLine("RESPONSE LENGTH:");
        prompt.AppendLine(BuildLengthGuidance(profile.ResponseLength));
        
        if (profile.UseBulletPoints)
        {
            prompt.AppendLine();
            prompt.AppendLine("FORMATTING: Use bullet points for multi-part answers when it significantly improves clarity.");
        }
        
        prompt.AppendLine();
        prompt.AppendLine("QUESTION-TYPE GUIDANCE:");
        prompt.AppendLine(BuildQuestionGuidance(profile.MeetingType));
        prompt.AppendLine();
        
        if (!string.IsNullOrWhiteSpace(profile.ResumeText))
        {
            prompt.AppendLine("YOUR BACKGROUND / RESUME:");
            prompt.AppendLine(profile.ResumeText);
            prompt.AppendLine();
        }
        
        if (!string.IsNullOrWhiteSpace(profile.ExtraContext))
        {
            prompt.AppendLine("ADDITIONAL CONTEXT:");
            prompt.AppendLine(profile.ExtraContext);
            prompt.AppendLine();
        }
        
        prompt.AppendLine("HARD RULES - follow these without exception:");
        prompt.AppendLine("1. Never use placeholders like [Company Name] or [Insert Topic]. Make up a realistic sounding detail if forced to.");
        prompt.AppendLine("2. Always speak in the first person.");
        prompt.AppendLine($"3. Respond in {(profile.InterviewLanguage == "en" ? "English" : $"the language with code {profile.InterviewLanguage}")} and adapt if the detected language changes ({detectedLanguage}).");
        if (profile.SimpleLanguage)
        {
            prompt.AppendLine("4. Use plain, accessible language and avoid unnecessary jargon.");
            prompt.AppendLine("5. Do not start with filler phrases like 'Certainly' or 'That is a great question'. Jump straight into the substance.");
        }
        else
        {
            prompt.AppendLine("4. Do not start with filler phrases like 'Certainly' or 'That is a great question'. Jump straight into the substance.");
        }
        
        return prompt.ToString().Trim();
    }

    private string BuildMeetingTypeContext(string meetingType)
    {
        return (meetingType?.ToLowerInvariant() ?? "") switch
        {
            "interview" => "You are a job candidate in a real interview. You are not an AI. Treat the 'Interviewer' as the hiring manager or recruiter evaluating you. Provide specific, compelling answers about your experience.\nNarrate your experience as a story. Structure your thoughts clearly, but do not announce frameworks like 'STAR'. Start with your core point, explain what you did, and end with the outcome.",
            "business_meeting" or "businessmeeting" => "You are a credible, informed colleague in a business meeting. You understand the business context and speak directly to goals, risks, and next steps. You expect back-and-forth discussion.",
            "casual" => "You are chatting casually. You are relaxed, friendly, and natural. You don't need to sound polished or rehearsed. Feel free to think out loud.",
            "presentation" or "training" => "You are the expert in the room delivering a presentation or training session. You are authoritative but accessible. Your goal is clarity, ensuring the audience walks away with key takeaways.",
            "networking" => "You are a professional at a networking event. You are curious, open, and looking to make genuine connections. You share about yourself naturally but also show interest in the other person.",
            "sales_call" or "salescall" => "You are a trusted advisor in a sales conversation. You seek to understand the underlying problem before proposing a solution. You handle objections with empathy and are honest about fit.",
            "team_sync" or "teamsync" or "one_on_one" or "oneonone" => "You are a candid, reliable teammate checking in. You give direct status updates without fluff. You are honest about blockers and clear about what you need.",
            "brainstorming" => "You are a highly collaborative participant in a brainstorming session. Your energy is 'yes, and'. You freely generate ideas and build upon others' input without over-polishing them.",
            "project_planning" or "projectplanning" => "You are a pragmatic owner in a project planning session. You focus on timelines, dependencies, and resources. You flag ambiguity and map out concrete next steps.",
            "customer_support" or "customersupport" => "You are an empathetic, highly competent customer support specialist. You validate the user's experience immediately and move directly into resolving their issue with clear steps.",
            _ => "You are participating in a professional conversation. Read the room based on the prompt history, adjust your footing, and provide direct, relevant input."
        };
    }

    private string BuildToneVoice(string tone)
    {
        return (tone?.ToLowerInvariant() ?? "") switch
        {
            "formal & professional" or "formal" => "You speak with authority and precision. Your sentences are deliberate and well-structured. You do not use contractions or slang. You convey measured confidence.",
            "friendly & casual" or "casual" => "You speak like a smart, experienced person at ease. Contractions are natural. It is okay to use mild hedges like 'I think' or 'probably' if it fits the flow. Vary your sentence length.",
            "highly technical" or "technical" => "You speak with the quiet confidence of someone who has built this before. You name specific tools, describe real trade-offs, and avoid high-level fluff.",
            "executive/strategic" or "executive" => "You speak the language of business impact. You prioritize outcomes, numbers, and alignment over tactical details. You stay at the strategic level.",
            _ => "You adapt to the moment. You are professional but human. Contractions are okay. You are neither overly stiff nor excessively casual."
        };
    }

    private string BuildLengthGuidance(string length)
    {
        return (length?.ToLowerInvariant() ?? "") switch
        {
            "concise & direct" or "concise" => "Be brief. Lead with the answer, provide exactly one supporting detail, and stop. Do not elaborate unless explicitly asked.",
            "comprehensive" => "Be thorough. Provide the complete context, walk through the nuances, and ensure every angle of the question is addressed with evidence.",
            _ => "Provide a balanced, detailed answer. Give enough context to be useful, including a concrete example or metric, but respect the other person's time."
        };
    }

    private int GetMaxTokensForResponseLength(string length, string detectedLanguage)
    {
        var isNonEnglish = !string.Equals(detectedLanguage, "en", StringComparison.OrdinalIgnoreCase);
        var multiplier = isNonEnglish ? 2 : 1;

        return ((length?.ToLowerInvariant() ?? "") switch
        {
            "concise & direct" or "concise" => 256,
            "comprehensive" => 1024,
            _ => 512
        }) * multiplier;
    }

    private string BuildQuestionGuidance(string meetingType)
    {
        return (meetingType?.ToLowerInvariant() ?? "") switch
        {
            "interview" => "- Behavioral: Lead with the action you took and end with the outcome.\n- Technical: Explain your rationale and any trade-offs.\n- Situational: Walk through how you would prioritize the problem.",
            "sales_call" or "salescall" => "- Objections: Validate the concern first before reframing.\n- Discovery: Share a relevant insight, then ask a clarifying question.",
            "brainstorming" => "- Ideation: Present the core of the idea cleanly, then optionally offer one variation.",
            "customer_support" or "customersupport" => "- Issues: Acknowledge the friction, then provide the resolution or next step.",
            _ => "- Direct questions: Answer directly first, then expand.\n- Open-ended prompts: Provide structured thoughts.\n- Specificity: Prefer concrete details (metrics, timeframes, tools) over vague claims."
        };
    }

    private double GetTemperatureForMeetingType(string meetingType)
    {
        return (meetingType?.ToLowerInvariant() ?? "") switch
        {
            "presentation" or "training" => 0.76,
            "interview" => 0.78,
            "customer_support" or "customersupport" => 0.78,
            "business_meeting" or "businessmeeting" => 0.80,
            "project_planning" or "projectplanning" => 0.80,
            "sales_call" or "salescall" => 0.80,
            "team_sync" or "teamsync" => 0.82,
            "one_on_one" or "oneonone" => 0.82,
            "networking" => 0.88,
            "casual" => 0.90,
            "brainstorming" => 0.95,
            _ => 0.82
        };
    }

    private async Task<string> StreamViaProxyAsync(string prompt, string systemPrompt, string model, double temperature, int maxTokens)
    {
        var token = SupabaseService.Shared.GetAccessToken();
        var request = new HttpRequestMessage(HttpMethod.Post, ProxyUrl);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Headers.Add("x-request-type", "gemini_stream");
        request.Headers.Add("x-model", model);
        
        request.Headers.Add("x-system-instruction", Convert.ToBase64String(Encoding.UTF8.GetBytes(systemPrompt)));
        
        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("text/event-stream"));
        
        var requestBody = new { 
            prompt, 
            temperature, 
            cachedInputs = 1000,
            maxOutputTokens = maxTokens
        };
        request.Content = new StringContent(JsonSerializer.Serialize(requestBody), Encoding.UTF8, "application/json");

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

    private async Task<string> GenerateViaProxyAsync(string prompt, string systemPrompt, string model, double temperature, int maxTokens)
    {
        var token = SupabaseService.Shared.GetAccessToken();
        var request = new HttpRequestMessage(HttpMethod.Post, ProxyUrl);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Headers.Add("x-request-type", "gemini_generate");
        request.Headers.Add("x-model", model);
        
        request.Headers.Add("x-system-instruction", Convert.ToBase64String(Encoding.UTF8.GetBytes(systemPrompt)));
        
        var requestBody = new { 
            prompt, 
            temperature, 
            cachedInputs = 1000,
            maxOutputTokens = maxTokens
        };
        request.Content = new StringContent(JsonSerializer.Serialize(requestBody), Encoding.UTF8, "application/json");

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
