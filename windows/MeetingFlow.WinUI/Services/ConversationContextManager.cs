using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Manages multi-turn conversation context, history pruning, and prompt building.
/// Port of ConversationContextManager.swift (macOS).
/// </summary>
public sealed class ConversationContextManager
{
    public static readonly ConversationContextManager Shared = new();

    private readonly List<ConversationTurn> _history = new();
    private readonly List<string> _pinnedTurns = new();
    private string? _screenContext;
    private string? _cachedSystemPrompt;
    private string? _lastProfileHash;
    private readonly object _lock = new();

    private const int MaxHistoryTurns = 20;
    private const int MaxContextTokens = 12_000;
    private const int EstimatedTokensPerChar = 4;

    private ConversationContextManager() { }

    public IReadOnlyList<ConversationTurn> History
    {
        get { lock (_lock) { return _history.ToList().AsReadOnly(); } }
    }

    public int TurnCount
    {
        get { lock (_lock) { return _history.Count; } }
    }

    public void AddTurn(ConversationTurn turn)
    {
        lock (_lock)
        {
            // Cross-speaker deduplication (3s window, 0.80 similarity)
            if (_history.Count > 0)
            {
                var last = _history[^1];
                var timeDiff = (turn.Timestamp - last.Timestamp).TotalSeconds;
                if (timeDiff < 3 && TextSimilarity(turn.Text, last.Text) > 0.80)
                {
                    AppLogger.Core.Info("ConversationContext: duplicate turn suppressed");
                    return;
                }
            }

            _history.Add(turn);

            // Prune if over max turns
            while (_history.Count > MaxHistoryTurns)
                _history.RemoveAt(0);

            // Token budget pruning
            PruneToTokenBudget();
        }
    }

    public void PinTurn(string text)
    {
        lock (_lock)
        {
            if (!_pinnedTurns.Contains(text))
                _pinnedTurns.Add(text);
        }
    }

    public void SetScreenContext(string? context)
    {
        lock (_lock) { _screenContext = context; }
    }

    public void InvalidateSystemPromptCache()
    {
        lock (_lock)
        {
            _cachedSystemPrompt = null;
            _lastProfileHash = null;
        }
    }

    public string BuildSystemInstruction(UserProfileModel profile)
    {
        var profileHash = $"{profile.Id}_{profile.Role}_{profile.MeetingType}_{profile.Tone}_{profile.ResponseLength}";

        lock (_lock)
        {
            if (_cachedSystemPrompt != null && _lastProfileHash == profileHash)
                return _cachedSystemPrompt;
        }

        var sb = new StringBuilder();
        sb.AppendLine("You are an expert interview and meeting assistant.");
        sb.AppendLine($"The user's role is: {profile.Role}");
        sb.AppendLine($"Industry: {profile.Industry}");
        sb.AppendLine($"Experience level: {profile.ExperienceLevel}");
        sb.AppendLine($"Meeting type: {profile.MeetingType}");
        sb.AppendLine($"Preferred tone: {profile.Tone}");
        sb.AppendLine($"Response length: {profile.ResponseLength}");

        if (profile.UseBulletPoints)
            sb.AppendLine("Use bullet points for structured answers when appropriate.");
        if (profile.SimpleLanguage)
            sb.AppendLine("Use simple, clear language. Avoid jargon unless necessary.");
        if (!string.IsNullOrWhiteSpace(profile.ExtraContext))
            sb.AppendLine($"Additional context: {profile.ExtraContext}");
        if (!string.IsNullOrWhiteSpace(profile.CompanyName))
            sb.AppendLine($"Target company: {profile.CompanyName}");

        sb.AppendLine();
        sb.AppendLine("Guidelines:");
        sb.AppendLine("- Give practical, actionable answers");
        sb.AppendLine("- Be concise but comprehensive");
        sb.AppendLine("- Use the candidate's experience and context");
        sb.AppendLine("- Answer questions directly, don't repeat the question");
        sb.AppendLine("- Don't start with filler phrases like 'Great question!'");
        sb.AppendLine("- Don't use placeholders like [Company Name]");

        var prompt = sb.ToString();
        lock (_lock)
        {
            _cachedSystemPrompt = prompt;
            _lastProfileHash = profileHash;
        }
        return prompt;
    }

    public string BuildPrompt(string question)
    {
        var sb = new StringBuilder();

        lock (_lock)
        {
            // Add conversation history
            if (_history.Count > 0)
            {
                sb.AppendLine("Conversation so far:");
                foreach (var turn in _history)
                {
                    var role = turn.Speaker == "candidate" ? "Candidate" : "Interviewer";
                    sb.AppendLine($"{role}: {turn.Text}");
                    if (!string.IsNullOrEmpty(turn.AiResponse))
                        sb.AppendLine($"AI Response: {turn.AiResponse}");
                }
                sb.AppendLine();
            }

            // Add pinned context
            if (_pinnedTurns.Count > 0)
            {
                sb.AppendLine("Important context (pinned):");
                foreach (var pinned in _pinnedTurns)
                    sb.AppendLine($"- {pinned}");
                sb.AppendLine();
            }

            // Add screen context
            if (!string.IsNullOrEmpty(_screenContext))
            {
                sb.AppendLine($"Screen context: {_screenContext}");
                sb.AppendLine();
            }
        }

        sb.AppendLine($"Current question: {question}");
        sb.AppendLine("Provide a helpful, well-structured answer.");

        return sb.ToString();
    }

    public void Clear()
    {
        lock (_lock)
        {
            _history.Clear();
            _pinnedTurns.Clear();
            _screenContext = null;
        }
    }

    public List<ConversationTurn> GetRecentTurns(int count = 5)
    {
        lock (_lock)
        {
            return _history.TakeLast(count).ToList();
        }
    }

    private void PruneToTokenBudget()
    {
        var totalChars = _history.Sum(t => t.Text.Length + (t.AiResponse?.Length ?? 0));
        var estimatedTokens = totalChars / EstimatedTokensPerChar;

        while (estimatedTokens > MaxContextTokens && _history.Count > 2)
        {
            _history.RemoveAt(0);
            totalChars = _history.Sum(t => t.Text.Length + (t.AiResponse?.Length ?? 0));
            estimatedTokens = totalChars / EstimatedTokensPerChar;
        }
    }

    private static double TextSimilarity(string a, string b)
    {
        if (string.IsNullOrEmpty(a) || string.IsNullOrEmpty(b)) return 0;
        var wordsA = new HashSet<string>(a.ToLowerInvariant().Split(' ', StringSplitOptions.RemoveEmptyEntries));
        var wordsB = new HashSet<string>(b.ToLowerInvariant().Split(' ', StringSplitOptions.RemoveEmptyEntries));
        var intersection = wordsA.Intersect(wordsB).Count();
        var union = wordsA.Union(wordsB).Count();
        return union == 0 ? 0 : (double)intersection / union;
    }
}
