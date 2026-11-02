using System;
using System.Collections.Generic;
using System.Linq;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Threading;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Models;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;

namespace MeetingFlow.WinUI.Services;

/// <summary>What a finished or in-progress interviewer turn should trigger.</summary>
public enum LiveTurnRoute
{
    Wait,
    Ignore,
    Brief,
    Answer,
}

public enum LiveTurnPhase
{
    Partial,
    Final,
}

/// <summary>
/// Port of <c>LiveTurnDecision</c> (Services/Response/LiveTurnDecision.swift).
/// </summary>
public sealed record LiveTurnDecision(
    LiveTurnRoute Route,
    double Confidence,
    QuestionCategory? Category,
    double? CategoryConfidence,
    string Model)
{
    public const string JevModel = "typesafe/jev-1.14";
}

/// <summary>
/// Port of <c>LiveTurnDecisionContext</c>: what the decided turn is a reply to.
/// Without it the model reads "that's still too high level" as one isolated sentence.
/// </summary>
/// <param name="UserName">The user's name, so a question put to a colleague by name
/// is not answered for them. Empty when unknown.</param>
/// <param name="LastAnswered">The other speaker's request the last on-screen answer
/// replied to, so a restatement of it is not answered twice.</param>
public sealed record LiveTurnDecisionContext(
    IReadOnlyList<LiveTurnDecisionContext.Turn> RecentTurns,
    string MeetingType,
    string UserName = "",
    string LastAnswered = "")
{
    public string SupportingContext { get; init; } = "";
    public bool HasPendingRequest { get; init; }
    /// <summary>"other", "user", or "assistant" (the suggestion shown on screen).</summary>
    public sealed record Turn(
        [property: JsonPropertyName("speaker")] string Speaker,
        [property: JsonPropertyName("text")] string Text);

    public const int MaxTurns = 4;
    /// <summary>The server rejects longer turns; the tail is what the reply refers to.</summary>
    public const int MaxTurnCharacters = 600;
    public const int MaxSuggestionCharacters = 400;
    public static readonly LiveTurnDecisionContext Empty = new(Array.Empty<Turn>(), "general");

    /// <summary>
    /// The turns before <paramref name="decidedText"/>, oldest first. The decided
    /// turn may or may not be in history yet, so a trailing copy of it is dropped.
    /// </summary>
    public static LiveTurnDecisionContext From(
        IReadOnlyList<ConversationTurn> history,
        string decidedText,
        string? meetingType,
        string? userName = null)
    {
        int end = history.Count;
        string decided = decidedText.Trim();
        while (end > 0 && history[end - 1].Speaker != "ai"
               && string.Equals(history[end - 1].Text.Trim(), decided, StringComparison.Ordinal))
            end--;

        var turns = new List<Turn>();
        for (int i = 0; i < end; i++)
        {
            var turn = history[i];
            string text = turn.Text.Trim();
            if (text.Length > 0)
                turns.Add(turn.Speaker switch
                {
                    "ai" => new Turn("assistant", Head(text, MaxSuggestionCharacters)),
                    "candidate" => new Turn("user", Tail(text, MaxTurnCharacters)),
                    _ => new Turn("other", Tail(text, MaxTurnCharacters)),
                });
            if (turn.Speaker != "ai" && !string.IsNullOrWhiteSpace(turn.AiResponse))
                turns.Add(new Turn("assistant", Head(turn.AiResponse.Trim(), MaxSuggestionCharacters)));
        }
        string name = (userName ?? string.Empty).Trim();
        return new LiveTurnDecisionContext(
            turns.Skip(Math.Max(0, turns.Count - MaxTurns)).ToList(),
            WireName(meetingType),
            name.Length <= 80 ? name : name[..80],
            LastAnsweredIn(history, end));
    }

    /// <summary>
    /// The other speaker's turn the latest answer replied to. Windows history keeps
    /// an answer either as its own "ai" turn or on the turn it answered.
    /// </summary>
    public static string LastAnsweredIn(IReadOnlyList<ConversationTurn> history, int end)
    {
        for (int i = Math.Min(end, history.Count) - 1; i >= 0; i--)
        {
            var turn = history[i];
            bool other = turn.Speaker != "ai" && turn.Speaker != "candidate";
            if (other && !string.IsNullOrWhiteSpace(turn.AiResponse))
                return Tail(turn.Text.Trim(), MaxTurnCharacters);
            if (turn.Speaker != "ai") continue;
            for (int j = i - 1; j >= 0; j--)
            {
                if (history[j].Speaker is "ai" or "candidate") continue;
                return Tail(history[j].Text.Trim(), MaxTurnCharacters);
            }
            return string.Empty;
        }
        return string.Empty;
    }

    /// <summary>macOS <c>MeetingType</c> display names (and their legacy values) to the wire name.</summary>
    public static string WireName(string? meetingType) => meetingType?.Trim() switch
    {
        _ when MeetingModePolicy.IsInterview(meetingType) => "interview",
        "Business Meeting" or "Team Sync / Standup" or "1:1 Meeting" or "Project Planning" => "meeting",
        _ when MeetingModePolicy.IsClient(meetingType) => "client_call",
        _ when MeetingModePolicy.IsPresentation(meetingType) => "presentation",
        "Casual Conversation" or "Networking Event" => "casual",
        "Brainstorming / Ideation" => "brainstorming",
        _ => "general",
    };

    private static string Head(string text, int max) => text.Length <= max ? text : text[..max];
    private static string Tail(string text, int max) => text.Length <= max ? text : text[^max..];
}

/// <summary>
/// Deterministic guardrails around the remote decision model (macOS
/// <c>LiveTurnRoutingPolicy</c>). Obvious questions and conversational
/// micro-turns are decided locally; the semantic model is only consulted for
/// incomplete speech and declarative-looking indirect requests. Without this
/// Windows answered every acknowledgement, filler and narration as if it were a
/// question, spending credits and replacing a useful answer on screen.
/// </summary>
public static class LiveTurnRoutingPolicy
{
    public const double MinimumConfidence = 0.72;
    /// <summary>The model's top choice among four routes; below this it is close to a guess.</summary>
    public const double MinimumFinalReplyConfidence = 0.3;
    public const double MinimumFinalBriefConfidence = 0.6;

    /// <summary>Returns null only when the semantic decision model should be consulted.</summary>
    public static LiveTurnDecision? LocalDecision(
        string text,
        LiveTurnPhase phase,
        TurnIntentAnalysis analysis,
        LiveTurnDecisionContext? context = null)
    {
        string trimmed = (text ?? string.Empty).Trim();
        if (trimmed.Length == 0) return Local(LiveTurnRoute.Ignore, analysis.Category);
        if (phase == LiveTurnPhase.Final && context?.HasPendingRequest == true) return null;

        switch (analysis.Intent)
        {
            case UtteranceIntent.Acknowledgement:
            case UtteranceIntent.Filler:
                return Local(LiveTurnRoute.Ignore, analysis.Category);

            case UtteranceIntent.CheckIn:
            case UtteranceIntent.Instruction:
            case UtteranceIntent.Scheduling:
                return phase == LiveTurnPhase.Final ? Local(LiveTurnRoute.Brief, analysis.Category) : null;

            case UtteranceIntent.Question:
                // A question put to someone else by name, or a restatement of the
                // one just answered, is the decision model's call: it is told the
                // user's name and the last answered request.
                return QuestionDecision(trimmed, phase, analysis, context);

            case UtteranceIntent.Statement:
                if (phase == LiveTurnPhase.Partial) return Local(LiveTurnRoute.Ignore, analysis.Category);
                // Whether a statement expects a reply is a question of meaning, not
                // length. Only a lone word is settled locally. Counted per script so
                // a whole Japanese or Chinese sentence is not one "word".
                return SpokenText.WordCount(trimmed) < 2
                    ? Local(LiveTurnRoute.Ignore, analysis.Category)
                    : null;

            default:
                return null;
        }
    }

    private static LiveTurnDecision? QuestionDecision(string text, LiveTurnPhase phase,
        TurnIntentAnalysis analysis, LiveTurnDecisionContext? context)
    {
        if (NeedsAddressingReview(text, context ?? LiveTurnDecisionContext.Empty)) return null;
        if (phase == LiveTurnPhase.Final || EndsWithQuestionMark(text))
            return Local(LiveTurnRoute.Answer, analysis.Category);
        return null;
    }

    /// <summary>Shared core <c>turn_addressing.rs</c>; mirrors macOS needsAddressingReview.</summary>
    public static bool NeedsAddressingReview(string text, LiveTurnDecisionContext context)
    {
        try
        {
            return CoreMethods.TurnNeedsAddressingReview(text, context.UserName, context.LastAnswered);
        }
        catch (Exception ex)
        {
            AppLogger.AI.Debug($"Turn addressing check unavailable: {ex.Message}");
            return false;
        }
    }

    /// <summary>"?", the fullwidth "？" used in Chinese and Japanese, and the Arabic "؟".</summary>
    public static bool EndsWithQuestionMark(string text)
    {
        if (string.IsNullOrEmpty(text)) return false;
        char last = text[^1];
        return last == '?' || last == '？' || last == '؟';
    }

    public static LiveTurnDecision Accepted(LiveTurnDecision decision, LiveTurnPhase phase, TurnIntentAnalysis originalAnalysis)
    {
        // A finished turn trusts the model's top choice when it says to reply: a
        // missed reply leaves the candidate with nothing at the moment they are
        // expected to speak, while an unneeded one is merely ignored. Speculative
        // (partial) decisions keep the strict bar.
        bool repliesOnFinal = phase == LiveTurnPhase.Final
            && ((decision.Route == LiveTurnRoute.Answer && decision.Confidence >= MinimumFinalReplyConfidence)
                || (decision.Route == LiveTurnRoute.Brief && decision.Confidence >= MinimumFinalBriefConfidence));
        if (decision.Confidence < MinimumConfidence && !repliesOnFinal)
            return Fallback(phase, originalAnalysis);

        if (phase == LiveTurnPhase.Partial && decision.Route == LiveTurnRoute.Brief)
        {
            // Never start a speculative answer for a conversational fragment.
            return Local(LiveTurnRoute.Wait, decision.Category ?? originalAnalysis.Category);
        }

        return decision;
    }

    /// <summary>
    /// <paramref name="text"/>: the turn, when the caller has it. The local classifier
    /// only knows English request phrasing, so with the router unreachable a question
    /// without "?" in another language ("Расскажите, пожалуйста, о проекте…",
    /// "教えてください") was ignored. Mirrors macOS <c>LiveTurnRoutingPolicy.fallback</c>.
    /// </summary>
    public static LiveTurnDecision Fallback(LiveTurnPhase phase, TurnIntentAnalysis analysis, string text = "")
    {
        if (phase == LiveTurnPhase.Partial) return Local(LiveTurnRoute.Wait, analysis.Category);

        return analysis.Intent switch
        {
            UtteranceIntent.Question => Local(LiveTurnRoute.Answer, analysis.Category),
            UtteranceIntent.CheckIn or UtteranceIntent.Instruction or UtteranceIntent.Scheduling
                => Local(LiveTurnRoute.Brief, analysis.Category),
            UtteranceIntent.Statement or UtteranceIntent.Unknown when OpensWithRequestLead(text)
                => Local(LiveTurnRoute.Answer, analysis.Category),
            _ => Local(LiveTurnRoute.Ignore, analysis.Category),
        };
    }

    // Same patterns as macOS LiveTurnRoutingPolicy.requestLeadPattern / requestTailPattern.
    private static readonly System.Text.RegularExpressions.Regex RequestLead = new(
        @"^(?:cuént[ae](?:me|nos)|cuénteme|háblame|hábleme|háblanos|descr[íi]b[ae]|expli[cq]u?[ae]|dime|dígame|puedes|podrías|podría|¿|parlez-moi|parle-moi|racontez|raconte|décrivez|décris|expliquez|explique|dites-moi|dis-moi|pouvez-vous|peux-tu|pourriez-vous|est-ce que|erzähl(?:en sie)?|beschreib(?:en sie)?|erklär(?:en sie)?|können sie|kannst du|könnten sie|warum|wieso|weshalb|conte-me|me conte|fale sobre|me fale|descreva|você pode|pode me|poderia|raccontami|mi racconti|parlami|mi parli|descrivi|descriva|spiegami|mi spieghi|puoi|potresti|potrebbe|perché|vertel|beschrijf|leg uit|kun je|kunt u|zou je|waarom|anlat|açıkla|neden|nasıl|opowiedz|opisz|wyjaśnij|czy|dlaczego|berätta|förklara|kan du|skulle du|varför|fortæl|forklar|hvorfor|fortell|hvorfor|vil du|beskriv|kerro|kuvaile|selitä|voitko|voisitko|miksi|miten|расскажите|расскажи|опишите|опиши|объясните|объясни|можете|можешь|могли бы|почему|зачем|هل|ماذا|لماذا|كيف|متى|حدثني|حدثنا|أخبرني|أخبرنا|اشرح|صف|क्या|कैसे|क्यों|बताइए|बताइये|बताओ|बताएं|समझाइए|কেন|কিভাবে|কীভাবে|বলুন|বলো|বলবেন|ব্যাখ্যা করুন|请|为什么|怎么|如何|能不能|你能|您能|なぜ|どうして|どのように|왜|어떻게|무엇)",
        System.Text.RegularExpressions.RegexOptions.IgnoreCase | System.Text.RegularExpressions.RegexOptions.CultureInvariant);

    private static readonly System.Text.RegularExpressions.Regex RequestTail = new(
        @"(?:教えて|説明して|話して|聞かせて)(?:ください|くれますか|もらえますか)[。．]?$|(?:ですか|ますか|でしょうか)[。．]?$|(?:말씀해|설명해|알려) ?주(?:세요|시겠어요|시겠습니까)[.。]?$|(?:까요|나요|습니까)[.。]?$",
        System.Text.RegularExpressions.RegexOptions.CultureInvariant);

    internal static bool OpensWithRequestLead(string text)
    {
        var trimmed = (text ?? string.Empty).Trim();
        return trimmed.Length > 0 && (RequestLead.IsMatch(trimmed) || RequestTail.IsMatch(trimmed));
    }

    private static LiveTurnDecision Local(LiveTurnRoute route, QuestionCategory category) =>
        new(route, 1, category, 1, "local");

    internal static string IntentRawValue(UtteranceIntent intent) => intent switch
    {
        UtteranceIntent.Question => "question",
        UtteranceIntent.CheckIn => "checkIn",
        UtteranceIntent.Acknowledgement => "acknowledgement",
        UtteranceIntent.Instruction => "instruction",
        UtteranceIntent.Scheduling => "scheduling",
        UtteranceIntent.Statement => "statement",
        UtteranceIntent.Filler => "filler",
        _ => "unknown",
    };

    internal static QuestionCategory? CategoryFromRaw(string? raw) => raw switch
    {
        "behavioral" => QuestionCategory.Behavioral,
        "technical" => QuestionCategory.Technical,
        "situational" => QuestionCategory.Situational,
        "competency" => QuestionCategory.Competency,
        "roleplay" => QuestionCategory.RolePlay,
        "small_talk" => QuestionCategory.SmallTalk,
        "case_study" => QuestionCategory.CaseStudy,
        "system_design" => QuestionCategory.SystemDesign,
        "culture_fit" => QuestionCategory.CultureFit,
        "unknown" => QuestionCategory.Unknown,
        _ => null,
    };
}

/// <summary>
/// Port of <c>LiveTurnDecisionClient</c>: asks the ai-proxy's
/// <c>openrouter_decision</c> route (Jev) whether a turn needs an answer.
/// </summary>
public sealed class LiveTurnDecisionClient
{
    private static string? OptionalText(string value) => string.IsNullOrEmpty(value) ? null : value;
    public static readonly LiveTurnDecisionClient Shared = new();

    private static readonly JsonSerializerOptions OmitNulls = new()
    {
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
    };

    private readonly HttpClient _http;
    // Ticks of the last returned verdict; a function that just answered is warm.
    private long _lastVerdictTicks;

    /// <summary>How long a finished turn waits for a verdict (macOS
    /// <c>LiveTurnDecisionClient.requestTimeout</c>). Cold: server deadline 5s
    /// after a measured 2.6s cold start; 4s dropped real replies on the first
    /// turn. Warm, there is no cold start to wait for, but a timeout falls back
    /// to the local router, which ignores the pushback only Jev answers, so the
    /// budget still covers the worst proxy admission stall (3.3s) plus Jev.</summary>
    internal static TimeSpan RequestTimeout(LiveTurnPhase phase, DateTime? lastVerdictAt, DateTime now)
    {
        if (phase == LiveTurnPhase.Partial) return TimeSpan.FromSeconds(2.5);
        if (lastVerdictAt is not { } last || now - last >= WarmWindow) return TimeSpan.FromSeconds(6.5);
        return TimeSpan.FromSeconds(4.5);
    }

    internal static readonly TimeSpan WarmWindow = TimeSpan.FromSeconds(120);

    private LiveTurnDecisionClient()
    {
        _http = new HttpClient { Timeout = TimeSpan.FromSeconds(7) };
    }

    public async Task<LiveTurnDecision> DecideAsync(
        string text,
        LiveTurnPhase phase,
        TurnIntentAnalysis analysis,
        CancellationToken cancellationToken = default,
        LiveTurnDecisionContext? context = null)
    {
        context ??= LiveTurnDecisionContext.Empty;
        string token = await SupabaseService.Shared.GetAccessTokenAsync(false);
        using var request = new HttpRequestMessage(HttpMethod.Post, SupabaseService.ProxyUrl);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Headers.Add("x-request-type", "openrouter_decision");
        request.Headers.Add("x-model", LiveTurnDecision.JevModel);
        request.Headers.Add(DeviceIdentity.HeaderName, DeviceIdentity.Identifier);
        request.Headers.Add("x-request-priority", phase == LiveTurnPhase.Partial ? "background" : "interactive");
        if (ProxyProfileIdentifier.Current() is { } profileId)
            request.Headers.Add("x-profile-id", profileId);

        string body = JsonSerializer.Serialize(new
        {
            text,
            phase = phase == LiveTurnPhase.Partial ? "partial" : "final",
            local_intent = LiveTurnRoutingPolicy.IntentRawValue(analysis.Intent),
            local_category = analysis.Category.ToFirestoreString(),
            recent_turns = context.RecentTurns,
            meeting_type = context.MeetingType,
            // Omitted when empty: the server validates what is sent.
            user_name = OptionalText(context.UserName),
            last_answered = OptionalText(context.LastAnswered),
            supporting_context = OptionalText(context.SupportingContext),
        }, OmitNulls);
        request.Content = new StringContent(body, Encoding.UTF8, "application/json");

        // A finished turn waits for the verdict rather than going silent; a
        // partial must not hold anything up.
        long lastTicks = Interlocked.Read(ref _lastVerdictTicks);
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(RequestTimeout(
            phase,
            lastTicks == 0 ? null : new DateTime(lastTicks, DateTimeKind.Utc),
            DateTime.UtcNow));

        using var response = await _http.SendAsync(request, timeout.Token);
        string payload = await response.Content.ReadAsStringAsync(timeout.Token);
        if (!response.IsSuccessStatusCode)
            throw new HttpRequestException($"Live turn decision failed ({(int)response.StatusCode}).", null, response.StatusCode);

        LiveTurnDecision decision = Decode(payload);
        Interlocked.Exchange(ref _lastVerdictTicks, DateTime.UtcNow.Ticks);
        return decision;
    }

    internal static LiveTurnDecision Decode(string json)
    {
        using var doc = JsonDocument.Parse(json);
        var root = doc.RootElement;
        if (root.ValueKind != JsonValueKind.Object) throw new JsonException("Malformed decision");

        LiveTurnRoute route = root.TryGetProperty("route", out var r) && r.ValueKind == JsonValueKind.String
            ? r.GetString() switch
            {
                "wait" => LiveTurnRoute.Wait,
                "ignore" => LiveTurnRoute.Ignore,
                "brief" => LiveTurnRoute.Brief,
                "answer" => LiveTurnRoute.Answer,
                _ => throw new JsonException("Unknown route"),
            }
            : throw new JsonException("Missing route");

        if (!root.TryGetProperty("confidence", out var c) || c.ValueKind != JsonValueKind.Number)
            throw new JsonException("Missing confidence");
        double confidence = c.GetDouble();
        if (double.IsNaN(confidence) || double.IsInfinity(confidence) || confidence < 0 || confidence > 1)
            throw new JsonException("Confidence out of range");

        string? category = root.TryGetProperty("category", out var cat) && cat.ValueKind == JsonValueKind.String
            ? cat.GetString() : null;
        double? categoryConfidence = root.TryGetProperty("category_confidence", out var cc) && cc.ValueKind == JsonValueKind.Number
            ? cc.GetDouble() : null;
        string model = root.TryGetProperty("model", out var m) && m.ValueKind == JsonValueKind.String
            ? m.GetString() ?? LiveTurnDecision.JevModel : LiveTurnDecision.JevModel;

        return new LiveTurnDecision(route, confidence, LiveTurnRoutingPolicy.CategoryFromRaw(category), categoryConfidence, model);
    }
}

/// <summary>
/// The edge proxy accepts RFC 9562 UUID versions 1-8 for <c>x-profile-id</c>.
/// Deterministic legacy ids (zero version nibble) are omitted so the proxy uses
/// its legacy profile slot instead of rejecting an otherwise valid request.
/// Mirrors <c>proxyCompatibleProfileIdentifier</c> on macOS. Without the header
/// every Windows request landed in the single legacy slot, so the saved-profile
/// limit of the plan was never enforced per profile.
/// </summary>
public static class ProxyProfileIdentifier
{
    public static string? Current()
    {
        try { return Format(ProfileManager.Shared.ActiveProfile.Id); }
        catch { return null; }
    }

    public static string? Format(Guid id)
    {
        string value = id.ToString("D").ToLowerInvariant();
        if (value.Length != 36) return null;
        if (value[8] != '-' || value[13] != '-' || value[18] != '-' || value[23] != '-') return null;
        if ("12345678".IndexOf(value[14]) < 0) return null;
        if ("89ab".IndexOf(value[19]) < 0) return null;
        foreach (char ch in value.Replace("-", string.Empty))
            if (!Uri.IsHexDigit(ch)) return null;
        return value;
    }
}
